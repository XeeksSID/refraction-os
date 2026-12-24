#include "wm_backend.hpp"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QJsonDocument>
#include <QMargins>
#include <QRegion>
#include <QScreen>
#include <QSet>
#include <QtEndian>
#include <algorithm>
#include <cmath>
#include <unistd.h>

namespace {
constexpr int kOuterGap = 3;
constexpr int kSnapSeam = 6;
constexpr int kHalfSeam = kSnapSeam / 2;
constexpr int kMinPaneW = 340;
} // namespace

void WmLayer::configureFullscreen(QQuickWindow* win, const QString& layer,
                                  const QString& keyboardMode, const QString& scope) {
    if (!win) return;
    auto* lw = LayerShellQt::Window::get(win);
    if (!lw) return;

    if (layer == QStringLiteral("overlay")) lw->setLayer(LayerShellQt::Window::LayerOverlay);
    else if (layer == QStringLiteral("bottom")) lw->setLayer(LayerShellQt::Window::LayerBottom);
    else lw->setLayer(LayerShellQt::Window::LayerTop);

    LayerShellQt::Window::Anchors anchors;
    anchors |= LayerShellQt::Window::AnchorTop;
    anchors |= LayerShellQt::Window::AnchorBottom;
    anchors |= LayerShellQt::Window::AnchorLeft;
    anchors |= LayerShellQt::Window::AnchorRight;
    lw->setAnchors(anchors);
    lw->setExclusiveZone(-1);
    lw->setMargins(QMargins(0, 0, 0, 0));

    if (keyboardMode == QStringLiteral("exclusive")) {
        lw->setKeyboardInteractivity(LayerShellQt::Window::KeyboardInteractivityExclusive);
    } else if (keyboardMode == QStringLiteral("ondemand")) {
        lw->setKeyboardInteractivity(LayerShellQt::Window::KeyboardInteractivityOnDemand);
    } else {
        lw->setKeyboardInteractivity(LayerShellQt::Window::KeyboardInteractivityNone);
    }
    if (!scope.isEmpty()) lw->setScope(scope);
}

void WmLayer::configureStrip(QQuickWindow* win, int marginLeft, int marginTop,
                             int width, int height, const QString& scope) {
    if (!win) return;
    auto* lw = LayerShellQt::Window::get(win);
    if (!lw) return;

    lw->setLayer(LayerShellQt::Window::LayerTop);
    LayerShellQt::Window::Anchors anchors;
    anchors |= LayerShellQt::Window::AnchorTop;
    anchors |= LayerShellQt::Window::AnchorLeft;
    lw->setAnchors(anchors);
    lw->setExclusiveZone(-1);
    lw->setKeyboardInteractivity(LayerShellQt::Window::KeyboardInteractivityNone);
    if (!scope.isEmpty()) lw->setScope(scope);

    const int w = std::max(8, width);
    const int h = std::max(40, height);
    win->setMinimumWidth(w);
    win->setMaximumWidth(w);
    win->setMinimumHeight(h);
    win->setMaximumHeight(h);
    win->resize(w, h);
    lw->setMargins(QMargins(std::max(0, marginLeft), std::max(0, marginTop), 0, 0));
    win->requestUpdate();
}

void WmLayer::moveStrip(QQuickWindow* win, int marginLeft, int marginTop,
                        int width, int height) {
    if (!win) return;
    auto* lw = LayerShellQt::Window::get(win);
    if (!lw) return;

    const int w = std::max(8, width);
    const int h = std::max(40, height);
    win->setMinimumWidth(w);
    win->setMaximumWidth(w);
    win->setMinimumHeight(h);
    win->setMaximumHeight(h);
    win->resize(w, h);
    lw->setMargins(QMargins(std::max(0, marginLeft), std::max(0, marginTop), 0, 0));
    win->requestUpdate();
}

void WmLayer::setClickThrough(QQuickWindow* win, bool clickThrough) {
    if (!win) return;
    win->setFlag(Qt::WindowTransparentForInput, clickThrough);
    if (clickThrough) {
        win->setMask(QRegion(0, 0, 1, 1));
    } else {
        win->setMask(QRegion());
    }
}

WmBackend::WmBackend(QObject* parent) : QObject(parent) {
    themePath_ = QDir::homePath() + QStringLiteral("/.config/refraction/theme.json");
    connect(&themeWatcher_, &QFileSystemWatcher::fileChanged, this, [this]() {
        QTimer::singleShot(40, this, [this]() {
            ensureThemeWatch();
            reloadTheme();
        });
    });
    connect(&themeWatcher_, &QFileSystemWatcher::directoryChanged, this, [this]() {
        ensureThemeWatch();
        reloadTheme();
    });
    ensureThemeWatch();
    reloadTheme();

    if (auto* scr = QGuiApplication::primaryScreen()) {
        const auto g = scr->geometry();
        screenW_ = std::max(800, g.width());
        screenH_ = std::max(600, g.height());
        splitX_ = screenW_ / 2;
    }

    coalesceTimer_.setSingleShot(true);
    coalesceTimer_.setInterval(24);
    connect(&coalesceTimer_, &QTimer::timeout, this, &WmBackend::requestViewsRefresh);

    reconnectTimer_.setSingleShot(true);
    reconnectTimer_.setInterval(800);
    connect(&reconnectTimer_, &QTimer::timeout, this, [this]() {
        if (eventSock_.state() == QLocalSocket::UnconnectedState) connectEventSocket();
        if (cmdSock_.state() == QLocalSocket::UnconnectedState) connectCmdSocket();
    });

    connect(&eventSock_, &QLocalSocket::connected, this, [this]() {
        eventBuf_.clear();
        sendFrame(&eventSock_, QJsonObject{{"method", "window-rules/events/watch"}});
        requestViewsRefresh();
    });

    connect(&eventSock_, &QLocalSocket::readyRead, this, [this]() {
        eventBuf_.append(eventSock_.readAll());
        int nextDelayMs = -1;
        while (eventBuf_.size() >= 4) {
            const quint32 len = qFromLittleEndian<quint32>(
                reinterpret_cast<const uchar*>(eventBuf_.constData()));
            if (static_cast<qsizetype>(len) > 4 * 1024 * 1024) {
                eventSock_.abort();
                return;
            }
            if (eventBuf_.size() < 4 + static_cast<qsizetype>(len)) break;
            const QByteArray payload = eventBuf_.mid(4, static_cast<qsizetype>(len));
            eventBuf_.remove(0, 4 + static_cast<qsizetype>(len));

            const auto doc = QJsonDocument::fromJson(payload);
            const QString ev = doc.isObject() ? doc.object().value(QStringLiteral("event")).toString() : QString();
            if (ev == QStringLiteral("view-geometry-changed")) {
                if (nextDelayMs < 0) nextDelayMs = 60;
            } else if (ev == QStringLiteral("view-mapped") ||
                       ev == QStringLiteral("view-unmapped") ||
                       ev == QStringLiteral("view-focused") ||
                       ev == QStringLiteral("view-minimized") ||
                       ev == QStringLiteral("view-tiled") ||
                       ev == QStringLiteral("view-fullscreen") ||
                       ev == QStringLiteral("view-title-changed") ||
                       ev == QStringLiteral("view-set-output")) {
                nextDelayMs = 24;
            }
        }
        if (nextDelayMs >= 0 && !dragging_) {
            if (!coalesceTimer_.isActive() || nextDelayMs < coalesceTimer_.remainingTime()) {
                coalesceTimer_.start(nextDelayMs);
            }
        }
    });

    connect(&eventSock_, &QLocalSocket::disconnected, this, [this]() {
        if (!reconnectTimer_.isActive()) reconnectTimer_.start();
    });
    connect(&eventSock_, &QLocalSocket::errorOccurred, this, [this](QLocalSocket::LocalSocketError) {
        if (!reconnectTimer_.isActive()) reconnectTimer_.start();
    });

    connect(&cmdSock_, &QLocalSocket::connected, this, [this]() {
        cmdBuf_.clear();
        cmdInFlight_ = false;
        pumpNextCommand();
    });

    connect(&cmdSock_, &QLocalSocket::readyRead, this, [this]() {
        cmdBuf_.append(cmdSock_.readAll());
        while (cmdBuf_.size() >= 4) {
            const quint32 len = qFromLittleEndian<quint32>(
                reinterpret_cast<const uchar*>(cmdBuf_.constData()));
            if (static_cast<qsizetype>(len) > 8 * 1024 * 1024) {
                cmdSock_.abort();
                return;
            }
            if (cmdBuf_.size() < 4 + static_cast<qsizetype>(len)) break;
            const QByteArray payload = cmdBuf_.mid(4, static_cast<qsizetype>(len));
            cmdBuf_.remove(0, 4 + static_cast<qsizetype>(len));

            const bool wasList = currentCmdIsListViews_;
            cmdInFlight_ = false;
            currentCmdIsListViews_ = false;
            if (wasList) {
                listViewsQueued_ = false;
                const auto doc = QJsonDocument::fromJson(payload);
                if (doc.isArray()) processViewsList(doc.array());
            }
            pumpNextCommand();
        }
    });

    connect(&cmdSock_, &QLocalSocket::disconnected, this, [this]() {
        cmdInFlight_ = false;
        listViewsQueued_ = false;
        if (!reconnectTimer_.isActive()) reconnectTimer_.start();
    });
    connect(&cmdSock_, &QLocalSocket::errorOccurred, this, [this](QLocalSocket::LocalSocketError) {
        cmdInFlight_ = false;
        listViewsQueued_ = false;
        if (!reconnectTimer_.isActive()) reconnectTimer_.start();
    });

    startCtlServer();
    connectEventSocket();
    connectCmdSocket();
}

void WmBackend::ensureThemeWatch() {
    QFileInfo fi(themePath_);
    const QString dir = fi.absolutePath();
    if (QDir(dir).exists() && !themeWatcher_.directories().contains(dir)) themeWatcher_.addPath(dir);
    if (fi.exists() && !themeWatcher_.files().contains(themePath_)) themeWatcher_.addPath(themePath_);
}

void WmBackend::reloadTheme() {
    bool light = false;
    double op = 0.82;
    QColor acc(QStringLiteral("#73a9c6"));

    QFile f(themePath_);
    if (f.open(QIODevice::ReadOnly)) {
        const auto doc = QJsonDocument::fromJson(f.readAll());
        if (doc.isObject()) {
            const auto obj = doc.object();
            light = (obj.value(QStringLiteral("mode")).toString(QStringLiteral("dark"))
                         .compare(QStringLiteral("light"), Qt::CaseInsensitive) == 0);
            op = std::clamp(obj.value(QStringLiteral("opacity")).toDouble(0.82), 0.58, 0.96);
            QColor parsed(obj.value(QStringLiteral("accent")).toString(QStringLiteral("#73a9c6")));
            if (parsed.isValid()) acc = parsed;
        }
    }

    isLight_ = light;
    accent_ = acc;
    const double t = std::clamp((op - 0.60) / 0.36, 0.0, 1.0);
    if (isLight_) {
        glassBg_ = QColor(246, 248, 252, static_cast<int>((0.62 + t * 0.32) * 255.0));
        border_ = QColor(255, 255, 255, 212);
        fg_ = QColor(QStringLiteral("#0f172a"));
        sub_ = QColor(30, 41, 59, 184);
        cardBg_ = QColor(255, 255, 255, static_cast<int>(125 + t * 45));
        cardHover_ = QColor(acc.red(), acc.green(), acc.blue(), 54);
    } else {
        glassBg_ = QColor(18, 22, 30, static_cast<int>((0.58 + t * 0.34) * 255.0));
        border_ = QColor(255, 255, 255, static_cast<int>(64 + t * 16));
        fg_ = QColor(QStringLiteral("#f1f5f9"));
        sub_ = QColor(226, 232, 240, 192);
        cardBg_ = QColor(255, 255, 255, static_cast<int>(22 + t * 10));
        cardHover_ = QColor(acc.red(), acc.green(), acc.blue(), 66);
    }
    emit themeChanged();
}

void WmBackend::startCtlServer() {
    const QString runDir = qEnvironmentVariable("XDG_RUNTIME_DIR", QStringLiteral("/tmp"));
    const QString sockPath = QDir(runDir).filePath(QStringLiteral("refraction-wm.sock"));
    QLocalServer::removeServer(sockPath);

    connect(&ctlServer_, &QLocalServer::newConnection, this, [this]() {
        while (auto* sock = ctlServer_.nextPendingConnection()) {
            connect(sock, &QLocalSocket::readyRead, this, [this, sock]() {
                const auto lines = QString::fromUtf8(sock->readAll()).split('\n', Qt::SkipEmptyParts);
                for (const auto& ln : lines) handleAction(ln.trimmed());
            });
            connect(sock, &QLocalSocket::disconnected, sock, &QObject::deleteLater);
        }
    });
    ctlServer_.listen(sockPath);
}

QString WmBackend::findWayfireSocket() const {
    const QString envSock = qEnvironmentVariable("WAYFIRE_SOCKET");
    if (!envSock.isEmpty() && QFileInfo::exists(envSock)) return envSock;
    const QString uid = QString::number(getuid());
    for (const QString& d : {QString("/run/user/%1").arg(uid), QStringLiteral("/tmp")}) {
        QDir dir(d);
        const auto files = dir.entryList(QStringList{"wayfire-wayland-*.socket"},
                                         QDir::System | QDir::Files, QDir::Name);
        if (!files.isEmpty()) return dir.absoluteFilePath(files.last());
    }
    return {};
}

void WmBackend::connectEventSocket() {
    if (eventSock_.state() != QLocalSocket::UnconnectedState) return;
    const QString p = findWayfireSocket();
    if (p.isEmpty()) {
        if (!reconnectTimer_.isActive()) reconnectTimer_.start();
        return;
    }
    eventSock_.connectToServer(p);
}

void WmBackend::connectCmdSocket() {
    if (cmdSock_.state() != QLocalSocket::UnconnectedState) return;
    const QString p = findWayfireSocket();
    if (p.isEmpty()) {
        if (!reconnectTimer_.isActive()) reconnectTimer_.start();
        return;
    }
    cmdSock_.connectToServer(p);
}

void WmBackend::sendFrame(QLocalSocket* sock, const QJsonObject& obj) {
    if (sock->state() != QLocalSocket::ConnectedState) return;
    const QByteArray json = QJsonDocument(obj).toJson(QJsonDocument::Compact);
    QByteArray frame(4, '\0');
    qToLittleEndian<quint32>(static_cast<quint32>(json.size()),
                             reinterpret_cast<uchar*>(frame.data()));
    frame.append(json);
    sock->write(frame);
    sock->flush();
}

void WmBackend::enqueueCommand(const QJsonObject& obj, bool expectListViews) {
    if (expectListViews) {
        if (listViewsQueued_) return;
        listViewsQueued_ = true;
    }
    cmdQueue_.enqueue(PendingCmd{obj, expectListViews});
    pumpNextCommand();
}

void WmBackend::pumpNextCommand() {
    if (cmdInFlight_ || cmdQueue_.isEmpty()) return;
    if (cmdSock_.state() != QLocalSocket::ConnectedState) {
        if (cmdSock_.state() == QLocalSocket::UnconnectedState) connectCmdSocket();
        return;
    }
    const PendingCmd next = cmdQueue_.dequeue();
    cmdInFlight_ = true;
    currentCmdIsListViews_ = next.isListViews;
    sendFrame(&cmdSock_, next.payload);
}

void WmBackend::requestViewsRefresh() {
    enqueueCommand(QJsonObject{{"method", "window-rules/list-views"}}, true);
}

QRect WmBackend::defaultFloatingRect() const {
    const int w = std::clamp(static_cast<int>(screenW_ * 0.72), 640, screenW_ - 80);
    const int h = std::clamp(static_cast<int>(screenH_ * 0.76), 460, screenH_ - 80);
    return QRect((screenW_ - w) / 2, (screenH_ - h) / 2, w, h);
}

QRect WmBackend::rectForSlot(const QString& slot, int split) const {
    const int sx = std::clamp(split, kMinPaneW, screenW_ - kMinPaneW);
    const int leftW = sx - kOuterGap - kHalfSeam;
    const int rightX = sx + kHalfSeam;
    const int rightW = screenW_ - rightX - kOuterGap;
    const int fullH = screenH_ - 2 * kOuterGap;
    const int halfH = (screenH_ - 2 * kOuterGap - kSnapSeam) / 2;
    const int bottomY = kOuterGap + halfH + kSnapSeam;
    const int bottomH = screenH_ - kOuterGap - bottomY;

    const int colW = (screenW_ - 2 * kOuterGap - 2 * kSnapSeam) / 3;

    if (slot == QStringLiteral("max")) return QRect(0, 0, screenW_, screenH_);
    if (slot == QStringLiteral("left")) return QRect(kOuterGap, kOuterGap, leftW, fullH);
    if (slot == QStringLiteral("right")) return QRect(rightX, kOuterGap, rightW, fullH);
    if (slot == QStringLiteral("tl")) return QRect(kOuterGap, kOuterGap, leftW, halfH);
    if (slot == QStringLiteral("bl")) return QRect(kOuterGap, bottomY, leftW, bottomH);
    if (slot == QStringLiteral("tr")) return QRect(rightX, kOuterGap, rightW, halfH);
    if (slot == QStringLiteral("br")) return QRect(rightX, bottomY, rightW, bottomH);
    if (slot == QStringLiteral("col-1")) return QRect(kOuterGap, kOuterGap, colW, fullH);
    if (slot == QStringLiteral("col-2")) return QRect(kOuterGap + colW + kSnapSeam, kOuterGap, colW, fullH);
    if (slot == QStringLiteral("col-3")) {
        const int x = kOuterGap + 2 * (colW + kSnapSeam);
        return QRect(x, kOuterGap, screenW_ - x - kOuterGap, fullH);
    }
    return defaultFloatingRect();
}

QString WmBackend::detectSlot(const ViewInfo& v) const {
    if (v.fullscreen) return QStringLiteral("max");
    // Wayfire 0.9.0 / wlroots edge masks: TOP=1, BOTTOM=2, LEFT=4, RIGHT=8
    if (v.tiledEdges == 15 || (v.geom.width() >= screenW_ - 12 && v.geom.height() >= screenH_ - 12)) {
        return QStringLiteral("max");
    }

    const QString tracked = viewSlot_.value(v.id);
    if (!tracked.isEmpty() && tracked != QStringLiteral("float")) {
        const QRect expected = rectForSlot(tracked, splitX_);
        if (std::abs(v.geom.x() - expected.x()) <= 32 &&
            std::abs(v.geom.y() - expected.y()) <= 32 &&
            std::abs(v.geom.width() - expected.width()) <= 48 &&
            std::abs(v.geom.height() - expected.height()) <= 48) {
            return tracked;
        }
    }

    // Native Wayfire [grid] left/right half detection (7 = TOP|BOTTOM|LEFT, 11 = TOP|BOTTOM|RIGHT)
    if (v.tiledEdges == 7) return QStringLiteral("left");
    if (v.tiledEdges == 11) return QStringLiteral("right");

    // Geometry fallback for dragged/configured half and quarter slots
    if (v.geom.x() <= 16 && v.geom.width() >= kMinPaneW - 40 && v.geom.width() <= screenW_ - kMinPaneW + 40) {
        if (v.geom.height() >= screenH_ - 28) return QStringLiteral("left");
        if (v.geom.y() <= 16) return QStringLiteral("tl");
        if (v.geom.y() + v.geom.height() >= screenH_ - 18) return QStringLiteral("bl");
    }
    if (v.geom.x() + v.geom.width() >= screenW_ - 16 && v.geom.width() >= kMinPaneW - 40 &&
        v.geom.width() <= screenW_ - kMinPaneW + 40) {
        if (v.geom.height() >= screenH_ - 28) return QStringLiteral("right");
        if (v.geom.y() <= 16) return QStringLiteral("tr");
        if (v.geom.y() + v.geom.height() >= screenH_ - 18) return QStringLiteral("br");
    }
    return QStringLiteral("float");
}

void WmBackend::configureView(int viewId, const QRect& r) {
    enqueueCommand(QJsonObject{
        {"method", "window-rules/configure-view"},
        {"data", QJsonObject{
            {"id", viewId},
            {"geometry", QJsonObject{
                {"x", r.x()},
                {"y", r.y()},
                {"width", std::max(260, r.width())},
                {"height", std::max(200, r.height())}
            }}
        }}
    });
}

void WmBackend::setMinimized(int viewId, bool state) {
    enqueueCommand(QJsonObject{
        {"method", "wm-actions/set-minimized"},
        {"data", QJsonObject{{"view_id", viewId}, {"state", state}}}
    });
}

void WmBackend::focusView(int viewId) {
    enqueueCommand(QJsonObject{
        {"method", "window-rules/focus-view"},
        {"data", QJsonObject{{"id", viewId}}}
    });
}

void WmBackend::processViewsList(const QJsonArray& arr) {
    if (auto* scr = QGuiApplication::primaryScreen()) {
        const auto g = scr->geometry();
        if (g.width() > 0 && g.height() > 0) {
            screenW_ = g.width();
            screenH_ = g.height();
        }
    }

    const qint64 nowMs = QDateTime::currentMSecsSinceEpoch();
    QList<ViewInfo> next;
    QList<int> newlySnappedLeft;
    QList<int> newlySnappedRight;
    next.reserve(arr.size());
    QSet<int> alive;

    for (const auto& item : arr) {
        if (!item.isObject()) continue;
        const auto o = item.toObject();
        if (!o.value(QStringLiteral("mapped")).toBool(false)) continue;
        const QString vtype = o.value(QStringLiteral("type")).toString();
        const QString vlayer = o.value(QStringLiteral("layer")).toString();
        if (!vtype.isEmpty() && vtype != QStringLiteral("toplevel")) continue;
        if (!vlayer.isEmpty() && vlayer != QStringLiteral("workspace")) continue;

        ViewInfo v;
        v.id = o.value(QStringLiteral("id")).toInt(-1);
        v.appId = o.value(QStringLiteral("app-id")).toString();
        v.title = o.value(QStringLiteral("title")).toString();
        v.activated = o.value(QStringLiteral("activated")).toBool(false);
        v.minimized = o.value(QStringLiteral("minimized")).toBool(false);
        v.fullscreen = o.value(QStringLiteral("fullscreen")).toBool(false);
        v.tiledEdges = o.value(QStringLiteral("tiled-edges")).toInt(0);

        const auto g = o.contains(QStringLiteral("geometry"))
            ? o.value(QStringLiteral("geometry")).toObject()
            : o.value(QStringLiteral("bbox")).toObject();
        v.geom = QRect(g.value(QStringLiteral("x")).toInt(0),
                       g.value(QStringLiteral("y")).toInt(0),
                       g.value(QStringLiteral("width")).toInt(0),
                       g.value(QStringLiteral("height")).toInt(0));
        if (v.id < 0 || v.geom.width() <= 0 || v.geom.height() <= 0) continue;
        alive.insert(v.id);

        const int prevT = prevTiled_.value(v.id, 0);
        prevTiled_[v.id] = v.tiledEdges;

        // Track transitions into Left (7) or Right (11) for Windows 11 Snap Assist
        if (!v.minimized && !v.fullscreen && prevT != v.tiledEdges &&
            nowMs > suppressAssistUntil_) {
            if (v.tiledEdges == 7 && (prevT == 0 || prevT == 15)) newlySnappedLeft.push_back(v.id);
            else if (v.tiledEdges == 11 && (prevT == 0 || prevT == 15)) newlySnappedRight.push_back(v.id);
        }

        // Restore last floating size if unmaximize (15 -> 0) left the view stuck near fullscreen
        if (prevT == 15 && v.tiledEdges == 0 && !v.minimized && !v.fullscreen &&
            nowMs > suppressRestoreUntil_.value(v.id, 0)) {
            const QRect saved = savedFloating_.value(v.id, defaultFloatingRect());
            if (v.geom.width() >= static_cast<int>(screenW_ * 0.88) &&
                v.geom.height() >= static_cast<int>(screenH_ * 0.85)) {
                suppressRestoreUntil_[v.id] = nowMs + 600;
                viewSlot_[v.id] = QStringLiteral("float");
                QTimer::singleShot(35, this, [this, id = v.id, saved]() {
                    configureView(id, saved);
                });
            }
        }

        // Continuously remember normal floating size/position
        const QString slot = detectSlot(v);
        if (!v.minimized && !v.fullscreen && v.tiledEdges == 0 && slot == QStringLiteral("float")) {
            const bool tooBig = (v.geom.width() >= static_cast<int>(screenW_ * 0.92) &&
                                 v.geom.height() >= static_cast<int>(screenH_ * 0.90));
            if (!tooBig && v.geom.width() >= 280 && v.geom.height() >= 200) {
                savedFloating_[v.id] = v.geom;
            }
            viewSlot_[v.id] = QStringLiteral("float");
        }

        next.push_back(v);
    }

    for (auto it = savedFloating_.begin(); it != savedFloating_.end();) {
        if (!alive.contains(it.key())) it = savedFloating_.erase(it);
        else ++it;
    }
    for (auto it = viewSlot_.begin(); it != viewSlot_.end();) {
        if (!alive.contains(it.key())) it = viewSlot_.erase(it);
        else ++it;
    }
    for (auto it = prevTiled_.begin(); it != prevTiled_.end();) {
        if (!alive.contains(it.key())) it = prevTiled_.erase(it);
        else ++it;
    }

    views_ = std::move(next);
    updateSnapPairAndFocus();

    // Re-collect left/right snapped windows for Snap Assist trigger
    QList<ViewInfo> lw, rw;
    for (const auto& v : views_) {
        if (v.minimized || v.fullscreen) continue;
        const QString s = detectSlot(v);
        if (s == QStringLiteral("left") || s == QStringLiteral("tl") || s == QStringLiteral("bl")) lw.push_back(v);
        else if (s == QStringLiteral("right") || s == QStringLiteral("tr") || s == QStringLiteral("br")) rw.push_back(v);
    }
    maybeOpenSnapAssist(lw, rw, newlySnappedLeft, newlySnappedRight);
}

void WmBackend::maybeOpenSnapAssist(const QList<ViewInfo>& leftWins, const QList<ViewInfo>& rightWins,
                                    const QList<int>& newlySnappedLeft, const QList<int>& newlySnappedRight) {
    if (QDateTime::currentMSecsSinceEpoch() < suppressAssistUntil_) return;

    if (hasSnapPair_ && assistOpen_) {
        closeAssist();
        return;
    }

    QString wantSide;
    int anchorId = -1;
    if (!newlySnappedLeft.isEmpty() && rightWins.isEmpty()) {
        wantSide = QStringLiteral("right");
        anchorId = newlySnappedLeft.first();
    } else if (!newlySnappedRight.isEmpty() && leftWins.isEmpty()) {
        wantSide = QStringLiteral("left");
        anchorId = newlySnappedRight.first();
    }
    if (wantSide.isEmpty()) return;

    QVariantList cands;
    for (const auto& v : views_) {
        if (v.id == anchorId) continue;
        if (cands.size() >= 6) break;
        const QString label = v.title.trimmed().isEmpty() ? v.appId : v.title.trimmed();
        cands.push_back(QVariantMap{
            {"id", v.id},
            {"title", label.left(34)},
            {"appId", v.appId},
            {"minimized", v.minimized}
        });
    }
    if (cands.isEmpty()) return;

    assistSide_ = wantSide;
    assistCandidates_ = std::move(cands);
    assistOpen_ = true;
    emit assistChanged();
}

void WmBackend::applySnapAssist(int viewId) {
    const QString side = assistSide_;
    closeAssist();
    if (side.isEmpty()) return;

    for (const auto& v : views_) {
        if (v.id != viewId) continue;
        suppressAssistUntil_ = QDateTime::currentMSecsSinceEpoch() + 900;
        if (v.minimized) setMinimized(v.id, false);
        applySlotToView(v, side, screenW_ / 2);
        return;
    }
}

void WmBackend::closeAssist() {
    if (!assistOpen_) return;
    assistOpen_ = false;
    assistCandidates_.clear();
    emit assistChanged();
}

void WmBackend::updateSnapPairAndFocus() {
    QList<ViewInfo> leftWins;
    QList<ViewInfo> rightWins;
    bool anyFull = false;

    for (const auto& v : views_) {
        if (v.minimized) continue;
        if (v.fullscreen) { anyFull = true; continue; }
        const QString slot = detectSlot(v);
        if (slot == QStringLiteral("max")) {
            if (v.activated) anyFull = true;
            continue;
        }
        if (slot == QStringLiteral("left") || slot == QStringLiteral("tl") || slot == QStringLiteral("bl")) {
            leftWins.push_back(v);
        } else if (slot == QStringLiteral("right") || slot == QStringLiteral("tr") || slot == QStringLiteral("br")) {
            rightWins.push_back(v);
        }
    }

    bool pairFound = false;
    int detectedSplit = splitX_;
    leftCount_ = 0;
    rightCount_ = 0;
    QVariantMap activeRect;
    QVariantList inactiveRects;

    if (!anyFull && !leftWins.isEmpty() && !rightWins.isEmpty()) {
        const int leftEdge = leftWins.first().geom.x() + leftWins.first().geom.width();
        const int rightEdge = rightWins.first().geom.x();
        const int seam = rightEdge - leftEdge;
        if (seam >= -6 && seam <= 28) {
            pairFound = true;
            if (!dragging_) {
                detectedSplit = std::clamp((leftEdge + rightEdge) / 2, kMinPaneW, screenW_ - kMinPaneW);
            }
            for (const auto& lv : leftWins) {
                if (leftCount_ < 2) leftGroupIds_[leftCount_++] = lv.id;
            }
            for (const auto& rv : rightWins) {
                if (rightCount_ < 2) rightGroupIds_[rightCount_++] = rv.id;
            }
            const QList<ViewInfo> snapped = leftWins + rightWins;
            for (const auto& sv : snapped) {
                QVariantMap rm;
                rm["x"] = sv.geom.x();
                rm["y"] = sv.geom.y();
                rm["w"] = sv.geom.width();
                rm["h"] = sv.geom.height();
                if (sv.activated) activeRect = rm;
                else inactiveRects.push_back(rm);
            }
        }
    }

    const bool changed = (pairFound != hasSnapPair_) ||
                         (detectedSplit != splitX_) ||
                         (activeRect != activeSnapRect_) ||
                         (inactiveRects != inactiveSnapRects_);
    hasSnapPair_ = pairFound;
    if (!dragging_) splitX_ = detectedSplit;
    activeSnapRect_ = activeRect;
    inactiveSnapRects_ = inactiveRects;
    if (changed) emit snapChanged();
}

void WmBackend::updateLiveDragOverlayRects() {
    QVariantMap activeRect;
    QVariantList inactiveRects;
    for (const auto& v : views_) {
        if (v.minimized || v.fullscreen) continue;
        bool inPair = false;
        for (int i = 0; i < leftCount_; ++i) if (leftGroupIds_[i] == v.id) inPair = true;
        for (int i = 0; i < rightCount_; ++i) if (rightGroupIds_[i] == v.id) inPair = true;
        if (!inPair) continue;
        const QRect nr = rectForSlot(detectSlot(v), splitX_);
        QVariantMap rm;
        rm["x"] = nr.x();
        rm["y"] = nr.y();
        rm["w"] = nr.width();
        rm["h"] = nr.height();
        if (v.activated) activeRect = rm;
        else inactiveRects.push_back(rm);
    }
    activeSnapRect_ = activeRect;
    inactiveSnapRects_ = inactiveRects;
}

const WmBackend::ViewInfo* WmBackend::findActiveView() const {
    for (const auto& v : views_) {
        if (v.activated && !v.minimized) return &v;
    }
    for (const auto& v : views_) {
        if (!v.minimized) return &v;
    }
    return nullptr;
}

void WmBackend::applySlotToView(const ViewInfo& v, const QString& slot, int customSplit) {
    const QString curSlot = detectSlot(v);
    if (curSlot == QStringLiteral("float") && !v.fullscreen && v.tiledEdges == 0) {
        savedFloating_[v.id] = v.geom;
    }
    if (customSplit >= kMinPaneW && customSplit <= screenW_ - kMinPaneW) {
        splitX_ = customSplit;
    }
    const QRect target = rectForSlot(slot, splitX_);
    viewSlot_[v.id] = slot;
    suppressRestoreUntil_[v.id] = QDateTime::currentMSecsSinceEpoch() + 600;
    configureView(v.id, target);
    focusView(v.id);
    QTimer::singleShot(60, this, &WmBackend::requestViewsRefresh);
}

void WmBackend::restoreFloatingView(const ViewInfo& v) {
    QRect target = savedFloating_.value(v.id, defaultFloatingRect());
    if (target.width() >= static_cast<int>(screenW_ * 0.92) &&
        target.height() >= static_cast<int>(screenH_ * 0.90)) {
        target = defaultFloatingRect();
    }
    viewSlot_[v.id] = QStringLiteral("float");
    suppressRestoreUntil_[v.id] = QDateTime::currentMSecsSinceEpoch() + 600;
    configureView(v.id, target);
    focusView(v.id);
    QTimer::singleShot(60, this, &WmBackend::requestViewsRefresh);
}

void WmBackend::setDividerHovered(bool h) {
    if (h == dividerHovered_) return;
    dividerHovered_ = h;
    emit dividerUiChanged();
}

void WmBackend::setLayoutsOpen(bool open) {
    if (open == layoutsOpen_) return;
    if (open) closeAssist();
    layoutsOpen_ = open;
    emit layoutsOpenChanged();
}

void WmBackend::handleAction(const QString& action) {
    if (action == QStringLiteral("layouts")) {
        setLayoutsOpen(!layoutsOpen_);
        return;
    }
    if (action == QStringLiteral("close")) {
        setLayoutsOpen(false);
        closeAssist();
        return;
    }
    if (layoutsOpen_) setLayoutsOpen(false);

    const ViewInfo* av = findActiveView();
    if (!av) return;
    applyLayoutPreset(action);
}

void WmBackend::applyLayoutPreset(const QString& preset) {
    setLayoutsOpen(false);
    closeAssist();
    const ViewInfo* av = findActiveView();
    if (!av) return;
    const ViewInfo v = *av;
    suppressAssistUntil_ = QDateTime::currentMSecsSinceEpoch() + 600;

    if (preset == QStringLiteral("50-left") || preset == QStringLiteral("left")) {
        applySlotToView(v, QStringLiteral("left"), screenW_ / 2);
        // Trigger Snap Assist on empty right half if another open window exists
        suppressAssistUntil_ = 0;
        QList<ViewInfo> lw, rw;
        for (const auto& ov : views_) {
            if (ov.minimized || ov.fullscreen || ov.id == v.id) continue;
            const QString s = detectSlot(ov);
            if (s == QStringLiteral("right") || s == QStringLiteral("tr") || s == QStringLiteral("br")) rw.push_back(ov);
        }
        if (rw.isEmpty()) maybeOpenSnapAssist(lw, rw, {v.id}, {});
    } else if (preset == QStringLiteral("50-right") || preset == QStringLiteral("right")) {
        applySlotToView(v, QStringLiteral("right"), screenW_ / 2);
        suppressAssistUntil_ = 0;
        QList<ViewInfo> lw, rw;
        for (const auto& ov : views_) {
            if (ov.minimized || ov.fullscreen || ov.id == v.id) continue;
            const QString s = detectSlot(ov);
            if (s == QStringLiteral("left") || s == QStringLiteral("tl") || s == QStringLiteral("bl")) lw.push_back(ov);
        }
        if (lw.isEmpty()) maybeOpenSnapAssist(lw, rw, {}, {v.id});
    } else if (preset == QStringLiteral("65-left")) applySlotToView(v, QStringLiteral("left"), static_cast<int>(screenW_ * 0.65));
    else if (preset == QStringLiteral("65-right")) applySlotToView(v, QStringLiteral("right"), static_cast<int>(screenW_ * 0.65));
    else if (preset == QStringLiteral("35-left")) applySlotToView(v, QStringLiteral("left"), static_cast<int>(screenW_ * 0.35));
    else if (preset == QStringLiteral("35-right")) applySlotToView(v, QStringLiteral("right"), static_cast<int>(screenW_ * 0.35));
    else if (preset == QStringLiteral("col-1")) applySlotToView(v, QStringLiteral("col-1"));
    else if (preset == QStringLiteral("col-2")) applySlotToView(v, QStringLiteral("col-2"));
    else if (preset == QStringLiteral("col-3")) applySlotToView(v, QStringLiteral("col-3"));
    else if (preset == QStringLiteral("tl")) applySlotToView(v, QStringLiteral("tl"), screenW_ / 2);
    else if (preset == QStringLiteral("tr")) applySlotToView(v, QStringLiteral("tr"), screenW_ / 2);
    else if (preset == QStringLiteral("bl")) applySlotToView(v, QStringLiteral("bl"), screenW_ / 2);
    else if (preset == QStringLiteral("br")) applySlotToView(v, QStringLiteral("br"), screenW_ / 2);
    else if (preset == QStringLiteral("max")) applySlotToView(v, QStringLiteral("max"));
    else if (preset == QStringLiteral("restore")) restoreFloatingView(v);
}

void WmBackend::beginDividerDrag() {
    dragging_ = true;
    dragStartSplitX_ = splitX_;
    dragThrottle_.restart();
    emit dividerUiChanged();
}

void WmBackend::dragDividerBy(int deltaX) {
    if (!dragging_ || !hasSnapPair_) return;
    const int clamped = std::clamp(dragStartSplitX_ + deltaX, kMinPaneW, screenW_ - kMinPaneW);
    if (clamped == splitX_) return;
    splitX_ = clamped;
    updateLiveDragOverlayRects();

    if (dragThrottle_.isValid() && dragThrottle_.elapsed() < 16) {
        emit snapChanged();
        return;
    }
    dragThrottle_.restart();

    for (const auto& v : views_) {
        if (v.minimized || v.fullscreen) continue;
        bool inPair = false;
        for (int i = 0; i < leftCount_; ++i) if (leftGroupIds_[i] == v.id) inPair = true;
        for (int i = 0; i < rightCount_; ++i) if (rightGroupIds_[i] == v.id) inPair = true;
        if (!inPair) continue;
        const QString slot = detectSlot(v);
        const QRect nr = rectForSlot(slot, splitX_);
        viewSlot_[v.id] = slot;
        configureView(v.id, nr);
    }
    emit snapChanged();
}

void WmBackend::endDividerDrag() {
    if (!dragging_) return;
    dragging_ = false;
    suppressAssistUntil_ = QDateTime::currentMSecsSinceEpoch() + 800;
    for (const auto& v : views_) {
        if (v.minimized || v.fullscreen) continue;
        bool inPair = false;
        for (int i = 0; i < leftCount_; ++i) if (leftGroupIds_[i] == v.id) inPair = true;
        for (int i = 0; i < rightCount_; ++i) if (rightGroupIds_[i] == v.id) inPair = true;
        if (!inPair) continue;
        const QString slot = detectSlot(v);
        const QRect nr = rectForSlot(slot, splitX_);
        viewSlot_[v.id] = slot;
        configureView(v.id, nr);
    }
    emit dividerUiChanged();
    emit snapChanged();
    QTimer::singleShot(60, this, &WmBackend::requestViewsRefresh);
}
