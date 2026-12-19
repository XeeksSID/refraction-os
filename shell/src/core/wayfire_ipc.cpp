#include "core/wayfire_ipc.hpp"
#include <QDir>
#include <QFileInfo>
#include <QGuiApplication>
#include <QJsonArray>
#include <QJsonDocument>
#include <QScreen>
#include <QtEndian>
#include <unistd.h>

WayfireIpcClient::WayfireIpcClient(QObject* parent) : QObject(parent) {
    coalesceTimer_.setSingleShot(true);
    coalesceTimer_.setInterval(28);
    connect(&coalesceTimer_, &QTimer::timeout, this, &WayfireIpcClient::requestViewsRefresh);

    reconnectTimer_.setSingleShot(true);
    reconnectTimer_.setInterval(800);
    connect(&reconnectTimer_, &QTimer::timeout, this, [this]() {
        if (eventSock_.state() == QLocalSocket::UnconnectedState) connectEventSocket();
        if (cmdSock_.state() == QLocalSocket::UnconnectedState) connectCmdSocket();
    });

    cmdWatchdog_.setSingleShot(true);
    cmdWatchdog_.setInterval(1500);
    connect(&cmdWatchdog_, &QTimer::timeout, this, [this]() {
        cmdInFlight_ = false;
        currentCmdIsListViews_ = false;
        listViewsQueued_ = false;
        cmdBuf_.clear();
        cmdSock_.abort();
        if (!reconnectTimer_.isActive()) reconnectTimer_.start();
    });

    fallbackSyncTimer_.setInterval(2500);
    connect(&fallbackSyncTimer_, &QTimer::timeout, this, &WayfireIpcClient::requestViewsRefresh);
    fallbackSyncTimer_.start();

    connect(&eventSock_, &QLocalSocket::connected, this, [this]() {
        eventBuf_.clear();
        sendFrame(&eventSock_, QJsonObject{{"method", "window-rules/events/watch"}});
        requestViewsRefresh();
    });

    connect(&eventSock_, &QLocalSocket::readyRead, this, [this]() {
        eventBuf_.append(eventSock_.readAll());
        bool sawEvent = false;
        while (eventBuf_.size() >= 4) {
            const quint32 len = qFromLittleEndian<quint32>(
                reinterpret_cast<const uchar*>(eventBuf_.constData()));
            if (static_cast<qsizetype>(len) > 4 * 1024 * 1024) {
                eventSock_.abort();
                return;
            }
            if (eventBuf_.size() < 4 + static_cast<qsizetype>(len)) break;
            eventBuf_.remove(0, 4 + static_cast<qsizetype>(len));
            sawEvent = true;
        }
        if (sawEvent && !coalesceTimer_.isActive()) {
            coalesceTimer_.start();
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
        cmdWatchdog_.stop();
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
            cmdWatchdog_.stop();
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
        cmdWatchdog_.stop();
        cmdInFlight_ = false;
        currentCmdIsListViews_ = false;
        listViewsQueued_ = false;
        if (!reconnectTimer_.isActive()) reconnectTimer_.start();
    });
    connect(&cmdSock_, &QLocalSocket::errorOccurred, this, [this](QLocalSocket::LocalSocketError) {
        cmdWatchdog_.stop();
        cmdInFlight_ = false;
        currentCmdIsListViews_ = false;
        listViewsQueued_ = false;
        if (!reconnectTimer_.isActive()) reconnectTimer_.start();
    });

    connectEventSocket();
    connectCmdSocket();
}

QString WayfireIpcClient::findSocketPath() const {
    const QString envSock = qEnvironmentVariable("WAYFIRE_SOCKET");
    if (!envSock.isEmpty() && QFileInfo::exists(envSock)) return envSock;

    const QString uid = QString::number(getuid());
    const QStringList dirs = {QString("/run/user/%1").arg(uid), QStringLiteral("/tmp")};
    for (const QString& d : dirs) {
        QDir dir(d);
        const auto files = dir.entryList(QStringList{"wayfire-wayland-*.socket"}, QDir::System | QDir::Files, QDir::Name);
        if (!files.isEmpty()) return dir.absoluteFilePath(files.last());
    }
    return {};
}

void WayfireIpcClient::connectEventSocket() {
    if (eventSock_.state() != QLocalSocket::UnconnectedState) return;
    const QString p = findSocketPath();
    if (p.isEmpty()) {
        if (!reconnectTimer_.isActive()) reconnectTimer_.start();
        return;
    }
    eventSock_.connectToServer(p);
}

void WayfireIpcClient::connectCmdSocket() {
    if (cmdSock_.state() != QLocalSocket::UnconnectedState) return;
    const QString p = findSocketPath();
    if (p.isEmpty()) {
        if (!reconnectTimer_.isActive()) reconnectTimer_.start();
        return;
    }
    cmdSock_.connectToServer(p);
}

void WayfireIpcClient::sendFrame(QLocalSocket* sock, const QJsonObject& obj) {
    if (sock->state() != QLocalSocket::ConnectedState) return;
    const QByteArray json = QJsonDocument(obj).toJson(QJsonDocument::Compact);
    QByteArray frame(4, '\0');
    qToLittleEndian<quint32>(static_cast<quint32>(json.size()), reinterpret_cast<uchar*>(frame.data()));
    frame.append(json);
    sock->write(frame);
    sock->flush();
}

void WayfireIpcClient::enqueueCommand(const QJsonObject& obj, bool expectListViews) {
    if (expectListViews) {
        if (listViewsQueued_) return;
        listViewsQueued_ = true;
    }
    cmdQueue_.enqueue(PendingCmd{obj, expectListViews});
    pumpNextCommand();
}

void WayfireIpcClient::pumpNextCommand() {
    if (cmdInFlight_ || cmdQueue_.isEmpty()) return;
    if (cmdSock_.state() != QLocalSocket::ConnectedState) {
        if (cmdSock_.state() == QLocalSocket::UnconnectedState) connectCmdSocket();
        return;
    }
    const PendingCmd next = cmdQueue_.dequeue();
    cmdInFlight_ = true;
    currentCmdIsListViews_ = next.isListViews;
    cmdWatchdog_.start();
    sendFrame(&cmdSock_, next.payload);
}

void WayfireIpcClient::requestViewsRefresh() {
    enqueueCommand(QJsonObject{{"method", "window-rules/list-views"}}, true);
}

void WayfireIpcClient::processViewsList(const QJsonArray& arr) {
    int sw = 1366, sh = 768;
    if (auto* scr = QGuiApplication::primaryScreen()) {
        const auto g = scr->geometry();
        sw = g.width();
        sh = g.height();
    }

    const int dockGuardY = sh - 72;
    const int topGuardY = 48;
    const int topLeft = sw / 2 - 220;
    const int topRight = sw / 2 + 220;

    bool newDockBlocked = false;
    bool newTopBlocked = false;
    QVariantList out;
    QVariantMap activeWin;
    out.reserve(arr.size());

    for (const auto& item : arr) {
        if (!item.isObject()) continue;
        const auto v = item.toObject();
        if (!v.value("mapped").toBool(false)) continue;

        const QString vtype = v.value("type").toString();
        const QString vlayer = v.value("layer").toString();
        if (vtype != QStringLiteral("toplevel")) continue;
        if (!vlayer.isEmpty() && vlayer != QStringLiteral("workspace")) continue;

        const bool minimized = v.value("minimized").toBool(false);
        const bool fullscreen = v.value("fullscreen").toBool(false);
        const int tiled = v.value("tiled-edges").toInt(0);
        const auto geom = v.contains("geometry") ? v.value("geometry").toObject() : v.value("bbox").toObject();
        const int vx = geom.value("x").toInt(0);
        const int vy = geom.value("y").toInt(0);
        const int vw = geom.value("width").toInt(0);
        const int vh = geom.value("height").toInt(0);

        const bool isBig = fullscreen || tiled == 15 || (vw >= static_cast<int>(sw * 0.90) && vh >= static_cast<int>(sh * 0.85));
        if (!minimized) {
            if (isBig) {
                newDockBlocked = true;
                newTopBlocked = true;
            } else if (vw > 0 && vh > 0) {
                if ((vy + vh) > dockGuardY && vy < sh) newDockBlocked = true;
                if (vy < topGuardY && (vy + vh) > 0 && (vx + vw) > topLeft && vx < topRight) newTopBlocked = true;
            }
        }

        QVariantMap vm;
        vm["id"] = v.value("id").toInt(-1);
        vm["appId"] = v.value("app-id").toString();
        vm["title"] = v.value("title").toString();
        vm["activated"] = v.value("activated").toBool(false);
        vm["minimized"] = minimized;
        vm["maximized"] = isBig;
        vm["x"] = vx;
        vm["y"] = vy;
        vm["width"] = vw;
        vm["height"] = vh;
        out.push_back(vm);

        if (vm["activated"].toBool() && !minimized) {
            activeWin = vm;
        }
    }

    views_ = std::move(out);
    activeWindow_ = std::move(activeWin);
    emit viewsChanged();

    if (newDockBlocked != dockBlocked_ || newTopBlocked != topBlocked_) {
        dockBlocked_ = newDockBlocked;
        topBlocked_ = newTopBlocked;
        emit stateChanged();
    }
}

void WayfireIpcClient::focusView(int viewId) {
    enqueueCommand(QJsonObject{{"method", "window-rules/focus-view"}, {"data", QJsonObject{{"id", viewId}}}});
}

void WayfireIpcClient::setMinimized(int viewId, bool minimized) {
    enqueueCommand(QJsonObject{
        {"method", "wm-actions/set-minimized"},
        {"data", QJsonObject{{"view_id", viewId}, {"state", minimized}}}
    });
}

void WayfireIpcClient::toggleMaximizeView(int viewId) {
    if (viewId < 0) return;
    bool isMax = false;
    for (const QVariant& item : views_) {
        const auto m = item.toMap();
        if (m.value(QStringLiteral("id"), -1).toInt() == viewId) {
            isMax = m.value(QStringLiteral("maximized")).toBool();
            break;
        }
    }
    enqueueCommand(QJsonObject{
        {"method", "grid/slot"},
        {"data", QJsonObject{{"view_id", viewId}, {"slot", isMax ? "restore" : "center"}}}
    });
}

void WayfireIpcClient::closeView(int viewId) {
    enqueueCommand(QJsonObject{{"method", "window-rules/close-view"}, {"data", QJsonObject{{"id", viewId}}}});
}

void WayfireIpcClient::beginAeroPeek(int viewId) {
    if (viewId < 0) return;
    if (aeroActive_ && aeroTargetVid_ == viewId) return;

    // If switching peek directly from one card to another, restore the previous peek target first
    if (aeroActive_) {
        endAeroPeek(false);
    }

    aeroPrevActiveVid_ = -1;
    aeroTargetWasMin_ = false;
    aeroHiddenVids_.clear();

    for (const QVariant& item : views_) {
        const auto m = item.toMap();
        const int id = m.value(QStringLiteral("id"), -1).toInt();
        const bool isMin = m.value(QStringLiteral("minimized")).toBool();
        if (m.value(QStringLiteral("activated")).toBool() && !isMin) {
            aeroPrevActiveVid_ = id;
        }
        if (id == viewId) {
            aeroTargetWasMin_ = isMin;
        } else if (!isMin && id >= 0) {
            aeroHiddenVids_.push_back(id);
        }
    }

    aeroActive_ = true;
    aeroTargetVid_ = viewId;

    // Isolate the hovered window just like Windows 10 Aero Peek
    for (int id : aeroHiddenVids_) setMinimized(id, true);
    if (aeroTargetWasMin_) setMinimized(viewId, false);
    focusView(viewId);
}

void WayfireIpcClient::endAeroPeek(bool commit) {
    if (!aeroActive_) return;
    const int target = aeroTargetVid_;
    const bool wasMin = aeroTargetWasMin_;
    const int prevActive = aeroPrevActiveVid_;
    auto hidden = std::move(aeroHiddenVids_);

    aeroActive_ = false;
    aeroTargetVid_ = -1;
    aeroTargetWasMin_ = false;
    aeroPrevActiveVid_ = -1;
    aeroHiddenVids_.clear();

    // Always bring back the other visible windows
    for (int id : hidden) {
        if (id != prevActive && id != target) setMinimized(id, false);
    }

    if (commit) {
        if (prevActive >= 0 && prevActive != target) setMinimized(prevActive, false);
        if (target >= 0) {
            setMinimized(target, false);
            focusView(target);
        }
    } else {
        if (wasMin && target >= 0) setMinimized(target, true);
        if (prevActive >= 0) {
            setMinimized(prevActive, false);
            focusView(prevActive);
        }
    }
}

void WayfireIpcClient::restoreWindowsZOrder(const std::vector<int>& ids, int activeId) {
    for (int id : ids) {
        if (id != activeId) setMinimized(id, false);
    }
    if (activeId >= 0) {
        setMinimized(activeId, false);
        focusView(activeId);
    }
}

void WayfireIpcClient::startDesktopPeek() {
    if (!peekVids_.empty() || !lockedVids_.empty()) return;
    peekActiveVid_ = -1;
    for (const auto& item : views_) {
        const auto m = item.toMap();
        if (!m.value("minimized").toBool()) {
            const int id = m.value("id", -1).toInt();
            if (id >= 0) {
                peekVids_.push_back(id);
                if (m.value("activated").toBool()) peekActiveVid_ = id;
                setMinimized(id, true);
            }
        }
    }
}

void WayfireIpcClient::endDesktopPeek() {
    if (peekVids_.empty()) return;
    auto vids = std::move(peekVids_);
    const int act = peekActiveVid_;
    peekVids_.clear();
    peekActiveVid_ = -1;
    restoreWindowsZOrder(vids, act);
}

void WayfireIpcClient::toggleShowDesktop() {
    if (!peekVids_.empty()) {
        lockedVids_ = std::move(peekVids_);
        lockedActiveVid_ = peekActiveVid_;
        peekVids_.clear();
        peekActiveVid_ = -1;
        return;
    }
    if (!lockedVids_.empty()) {
        auto vids = std::move(lockedVids_);
        const int act = lockedActiveVid_;
        lockedVids_.clear();
        lockedActiveVid_ = -1;
        restoreWindowsZOrder(vids, act);
        return;
    }
    lockedActiveVid_ = -1;
    for (const auto& item : views_) {
        const auto m = item.toMap();
        if (!m.value("minimized").toBool()) {
            const int id = m.value("id", -1).toInt();
            if (id >= 0) {
                lockedVids_.push_back(id);
                if (m.value("activated").toBool()) lockedActiveVid_ = id;
                setMinimized(id, true);
            }
        }
    }
}
