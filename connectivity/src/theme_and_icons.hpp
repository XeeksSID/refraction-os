#pragma once
#include <LayerShellQt/Window>
#include <QColor>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QFileSystemWatcher>
#include <QHash>
#include <QImage>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMargins>
#include <QObject>
#include <QPainter>
#include <QQuickImageProvider>
#include <QQuickWindow>
#include <QRegion>
#include <QString>
#include <QSvgRenderer>
#include <QTimer>
#include <algorithm>

class ConnTheme : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool isLight READ isLight NOTIFY changed)
    Q_PROPERTY(double opacity READ opacity NOTIFY changed)
    Q_PROPERTY(int radius READ radius NOTIFY changed)
    Q_PROPERTY(QColor accent READ accent NOTIFY changed)
    Q_PROPERTY(QColor accentFg READ accentFg NOTIFY changed)
    Q_PROPERTY(QColor glassBg READ glassBg NOTIFY changed)
    Q_PROPERTY(QColor cardBg READ cardBg NOTIFY changed)
    Q_PROPERTY(QColor cardHover READ cardHover NOTIFY changed)
    Q_PROPERTY(QColor inputBg READ inputBg NOTIFY changed)
    Q_PROPERTY(QColor border READ border NOTIFY changed)
    Q_PROPERTY(QColor fg READ fg NOTIFY changed)
    Q_PROPERTY(QColor sub READ sub NOTIFY changed)

public:
    explicit ConnTheme(QObject* parent = nullptr) : QObject(parent) {
        themePath_ = QDir::homePath() + QStringLiteral("/.config/refraction/theme.json");
        connect(&watcher_, &QFileSystemWatcher::fileChanged, this, [this]() {
            QTimer::singleShot(40, this, [this]() { ensureWatch(); reload(); });
        });
        connect(&watcher_, &QFileSystemWatcher::directoryChanged, this, [this]() {
            ensureWatch();
            reload();
        });
        ensureWatch();
        reload();
    }

    bool isLight() const { return isLight_; }
    double opacity() const { return opacity_; }
    int radius() const { return radius_; }
    QColor accent() const { return accent_; }
    QColor accentFg() const { return accentFg_; }
    QColor glassBg() const { return glassBg_; }
    QColor cardBg() const { return cardBg_; }
    QColor cardHover() const { return cardHover_; }
    QColor inputBg() const { return inputBg_; }
    QColor border() const { return border_; }
    QColor fg() const { return fg_; }
    QColor sub() const { return sub_; }

    Q_INVOKABLE QString hex(const QColor& c) const { return c.name(QColor::HexRgb).mid(1); }

    void reload() {
        bool light = false;
        double op = 0.82;
        int rad = 16;
        QColor acc(QStringLiteral("#73a9c6"));

        QFile f(themePath_);
        if (f.open(QIODevice::ReadOnly)) {
            const auto doc = QJsonDocument::fromJson(f.readAll());
            if (doc.isObject()) {
                const auto obj = doc.object();
                light = (obj.value(QStringLiteral("mode")).toString(QStringLiteral("dark"))
                             .compare(QStringLiteral("light"), Qt::CaseInsensitive) == 0);
                op = std::clamp(obj.value(QStringLiteral("opacity")).toDouble(0.82), 0.58, 0.96);
                rad = std::clamp(obj.value(QStringLiteral("radius")).toInt(16), 10, 22);
                QColor parsed(obj.value(QStringLiteral("accent")).toString(QStringLiteral("#73a9c6")));
                if (parsed.isValid()) acc = parsed;
            }
        }

        isLight_ = light;
        opacity_ = op;
        radius_ = rad;
        accent_ = acc;

        // Exact macOS 27 Golden Gate Liquid Glass Clarity curve matching refraction-shell
        const double t = std::clamp((op - 0.60) / 0.36, 0.0, 1.0);
        if (isLight_) {
            const int glassAlpha = static_cast<int>((0.62 + t * 0.32) * 255.0);
            accentFg_ = QColor(QStringLiteral("#ffffff"));
            glassBg_ = QColor(246, 248, 252, glassAlpha);
            cardBg_ = QColor(255, 255, 255, static_cast<int>(125 + t * 45));
            cardHover_ = QColor(acc.red(), acc.green(), acc.blue(), 54);
            inputBg_ = QColor(15, 23, 42, 22);
            border_ = QColor(255, 255, 255, 212);
            fg_ = QColor(QStringLiteral("#0f172a"));
            sub_ = QColor(30, 41, 59, 184);
        } else {
            const int glassAlpha = static_cast<int>((0.58 + t * 0.34) * 255.0);
            accentFg_ = QColor(QStringLiteral("#0b1016"));
            glassBg_ = QColor(18, 22, 30, glassAlpha);
            cardBg_ = QColor(255, 255, 255, static_cast<int>(22 + t * 10));
            cardHover_ = QColor(acc.red(), acc.green(), acc.blue(), 62);
            inputBg_ = QColor(255, 255, 255, 26);
            border_ = QColor(255, 255, 255, static_cast<int>(64 + t * 16));
            fg_ = QColor(QStringLiteral("#f1f5f9"));
            sub_ = QColor(226, 232, 240, 192);
        }
        emit changed();
    }

signals:
    void changed();

private:
    void ensureWatch() {
        QFileInfo fi(themePath_);
        const QString dirPath = fi.absolutePath();
        if (QDir(dirPath).exists() && !watcher_.directories().contains(dirPath)) watcher_.addPath(dirPath);
        if (fi.exists() && !watcher_.files().contains(themePath_)) watcher_.addPath(themePath_);
    }

    QFileSystemWatcher watcher_;
    QString themePath_;
    bool isLight_ = false;
    double opacity_ = 0.82;
    int radius_ = 16;
    QColor accent_{"#73a9c6"};
    QColor accentFg_{"#0b1016"};
    QColor glassBg_{18, 22, 30, 200};
    QColor cardBg_{255, 255, 255, 28};
    QColor cardHover_{115, 169, 198, 62};
    QColor inputBg_{255, 255, 255, 26};
    QColor border_{255, 255, 255, 74};
    QColor fg_{"#f1f5f9"};
    QColor sub_{226, 232, 240, 192};
};

class ConnLayer : public QObject {
    Q_OBJECT
public:
    explicit ConnLayer(QObject* parent = nullptr) : QObject(parent) {}

    Q_INVOKABLE void configureOverlay(QQuickWindow* win, const QString& scope) {
        if (!win) return;
        auto* lw = LayerShellQt::Window::get(win);
        if (!lw) return;
        lw->setLayer(LayerShellQt::Window::LayerOverlay);

        LayerShellQt::Window::Anchors anchors;
        anchors |= LayerShellQt::Window::AnchorTop;
        anchors |= LayerShellQt::Window::AnchorBottom;
        anchors |= LayerShellQt::Window::AnchorLeft;
        anchors |= LayerShellQt::Window::AnchorRight;
        lw->setAnchors(anchors);

        lw->setExclusiveZone(-1);
        lw->setMargins(QMargins(0, 0, 0, 0));
        lw->setKeyboardInteractivity(LayerShellQt::Window::KeyboardInteractivityExclusive);
        if (!scope.isEmpty()) lw->setScope(scope);
    }
};

class ConnIconProvider : public QQuickImageProvider {
public:
    ConnIconProvider() : QQuickImageProvider(QQuickImageProvider::Image) {}

    QImage requestImage(const QString& id, QSize* size, const QSize& requestedSize) override {
        const int slash = id.indexOf('/');
        const QString name = (slash > 0) ? id.left(slash) : id;
        const QString colorHex = (slash > 0 && slash + 1 < id.size()) ? id.mid(slash + 1) : QStringLiteral("f1f5f9");

        const int w = (requestedSize.width() > 0) ? requestedSize.width() : 32;
        const int h = (requestedSize.height() > 0) ? requestedSize.height() : 32;
        QImage img(w, h, QImage::Format_ARGB32_Premultiplied);
        img.fill(Qt::transparent);

        const auto& map = iconMap();
        auto it = map.constFind(name);
        if (it != map.constEnd()) {
            QByteArray svg = it.value();
            svg.replace("currentColor", ("#" + colorHex).toUtf8());
            QSvgRenderer renderer(svg);
            QPainter p(&img);
            p.setRenderHint(QPainter::Antialiasing, true);
            renderer.render(&p);
        }
        if (size) *size = img.size();
        return img;
    }

private:
    static const QHash<QString, QByteArray>& iconMap() {
        static const QHash<QString, QByteArray> kIcons = {
            {"wifi",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M1.42 9a16 16 0 0 1 21.16 0"/><path d="M5 12.55a11 11 0 0 1 14.08 0"/><path d="M8.53 16.11a6 6 0 0 1 6.95 0"/><circle cx="12" cy="20" r="1.2" fill="currentColor" stroke="none"/></svg>)"},
            {"wifi-3",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M1.42 9a16 16 0 0 1 21.16 0" stroke-opacity="0.24"/><path d="M5 12.55a11 11 0 0 1 14.08 0"/><path d="M8.53 16.11a6 6 0 0 1 6.95 0"/><circle cx="12" cy="20" r="1.2" fill="currentColor" stroke="none"/></svg>)"},
            {"wifi-2",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M1.42 9a16 16 0 0 1 21.16 0" stroke-opacity="0.24"/><path d="M5 12.55a11 11 0 0 1 14.08 0" stroke-opacity="0.24"/><path d="M8.53 16.11a6 6 0 0 1 6.95 0"/><circle cx="12" cy="20" r="1.2" fill="currentColor" stroke="none"/></svg>)"},
            {"wifi-1",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M1.42 9a16 16 0 0 1 21.16 0" stroke-opacity="0.24"/><path d="M5 12.55a11 11 0 0 1 14.08 0" stroke-opacity="0.24"/><path d="M8.53 16.11a6 6 0 0 1 6.95 0" stroke-opacity="0.24"/><circle cx="12" cy="20" r="1.4" fill="currentColor" stroke="none"/></svg>)"},
            {"wifi-off",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><line x1="2" y1="2" x2="22" y2="22"/><path d="M8.5 16.43a5 5 0 0 1 7 0"/><path d="M3.27 6.96c4.29-2.88 10.17-2.88 14.46 0"/><circle cx="12" cy="20" r="1.2" fill="currentColor" stroke="none"/></svg>)"},
            {"bluetooth",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><polyline points="6.5 6.5 17.5 17.5 12 22 12 2 17.5 6.5 6.5 17.5"/></svg>)"},
            {"headphones",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M3 18v-6a9 9 0 0 1 18 0v6"/><path d="M21 19a2 2 0 0 1-2 2h-1a2 2 0 0 1-2-2v-3a2 2 0 0 1 2-2h3zM3 19a2 2 0 0 0 2 2h1a2 2 0 0 0 2-2v-3a2 2 0 0 0-2-2H3z"/></svg>)"},
            {"speaker",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="4" y="2" width="16" height="20" rx="2"/><circle cx="12" cy="14" r="4"/><circle cx="12" cy="6" r="1" fill="currentColor"/></svg>)"},
            {"mouse",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="6" y="3" width="12" height="18" rx="6"/><line x1="12" y1="7" x2="12" y2="11"/></svg>)"},
            {"keyboard",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="5" width="20" height="14" rx="2"/><line x1="6" y1="9" x2="6.01" y2="9"/><line x1="10" y1="9" x2="10.01" y2="9"/><line x1="14" y1="9" x2="14.01" y2="9"/><line x1="18" y1="9" x2="18.01" y2="9"/><line x1="7" y1="15" x2="17" y2="15"/></svg>)"},
            {"gamepad",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="6" width="20" height="12" rx="4"/><line x1="6" y1="12" x2="10" y2="12"/><line x1="8" y1="10" x2="8" y2="14"/><circle cx="15" cy="11" r="1" fill="currentColor"/><circle cx="17" cy="13" r="1" fill="currentColor"/></svg>)"},
            {"phone",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="5" y="2" width="14" height="20" rx="2"/><line x1="12" y1="18" x2="12.01" y2="18"/></svg>)"},
            {"battery",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="7" width="16" height="10" rx="2"/><line x1="22" y1="11" x2="22" y2="13"/></svg>)"},
            {"lock",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="4" y="11" width="16" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/></svg>)"},
            {"refresh",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M21 12a9 9 0 1 1-2.64-6.36"/><polyline points="21 3 21 9 15 9"/></svg>)"},
            {"plus",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><line x1="12" y1="5" x2="12" y2="19"/><line x1="5" y1="12" x2="19" y2="12"/></svg>)"},
            {"info",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="10"/><line x1="12" y1="16" x2="12" y2="12"/><line x1="12" y1="8" x2="12.01" y2="8"/></svg>)"},
            {"eye",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M1 12s4-7 11-7 11 7 11 7-4 7-11 7-11-7-11-7z"/><circle cx="12" cy="12" r="3"/></svg>)"},
            {"eye-off",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M17.94 17.94A10.94 10.94 0 0 1 12 19c-7 0-11-7-11-7a21.77 21.77 0 0 1 5.06-5.94"/><path d="M9.9 4.24A9.12 9.12 0 0 1 12 5c7 0 11 7 11 7a21.8 21.8 0 0 1-2.16 3.19"/><line x1="1" y1="1" x2="23" y2="23"/></svg>)"},
            {"trash",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><polyline points="3 6 5 6 21 6"/><path d="M19 6l-1 14a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2L5 6"/><path d="M10 11v6"/><path d="M14 11v6"/><path d="M9 6V4a1 1 0 0 1 1-1h4a1 1 0 0 1 1 1v2"/></svg>)"},
            {"check",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><polyline points="20 6 9 17 4 12"/></svg>)"},
            {"copy",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="9" y="9" width="13" height="13" rx="2"/><path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1"/></svg>)"},
            {"close",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><line x1="18" y1="6" x2="6" y2="18"/><line x1="6" y1="6" x2="18" y2="18"/></svg>)"},
            {"chevron-down",
             R"(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><polyline points="6 9 12 15 18 9"/></svg>)"}
        };
        return kIcons;
    }
};
