#include "core/theme_engine.hpp"
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QTimer>
#include <algorithm>

ThemeEngine::ThemeEngine(QObject* parent) : QObject(parent) {
    themePath_ = QDir::homePath() + "/.config/refraction/theme.json";
    connect(&watcher_, &QFileSystemWatcher::fileChanged, this, [this]() {
        QTimer::singleShot(40, this, [this]() {
            ensureWatch();
            reload();
        });
    });
    connect(&watcher_, &QFileSystemWatcher::directoryChanged, this, [this]() {
        ensureWatch();
        reload();
    });
    ensureWatch();
    reload();
}

void ThemeEngine::ensureWatch() {
    QFileInfo fi(themePath_);
    const QString dirPath = fi.absolutePath();
    if (QDir(dirPath).exists() && !watcher_.directories().contains(dirPath)) {
        watcher_.addPath(dirPath);
    }
    if (fi.exists() && !watcher_.files().contains(themePath_)) {
        watcher_.addPath(themePath_);
    }
}

void ThemeEngine::reload() {
    bool light = false;
    bool clockOn = true;
    bool focusOn = true;
    double op = 0.84;
    int rad = 16;
    QColor acc("#73a9c6");

    QFile f(themePath_);
    if (f.open(QIODevice::ReadOnly)) {
        const auto doc = QJsonDocument::fromJson(f.readAll());
        if (doc.isObject()) {
            const auto obj = doc.object();
            light = (obj.value("mode").toString("dark").compare("light", Qt::CaseInsensitive) == 0);
            if (obj.contains("show_clock")) clockOn = obj.value("show_clock").toBool(true);
            else if (obj.contains("clock_widget")) clockOn = obj.value("clock_widget").toBool(true);
            if (obj.contains("show_focus")) focusOn = obj.value("show_focus").toBool(true);
            else if (obj.contains("focus_widget")) focusOn = obj.value("focus_widget").toBool(true);
            op = std::clamp(obj.value("opacity").toDouble(0.84), 0.58, 0.96);
            rad = std::clamp(obj.value("radius").toInt(16), 10, 22);
            QColor parsed(obj.value("accent").toString("#73a9c6"));
            if (parsed.isValid()) acc = parsed;
        }
    }

    isLight_ = light;
    showClock_ = clockOn;
    showFocus_ = focusOn;
    opacity_ = op;
    radius_ = rad;
    accent_ = acc;

    const int glassAlpha = static_cast<int>(std::clamp(op + 0.14, 0.80, 0.96) * 255.0);
    if (isLight_) {
        accentFg_ = QColor("#ffffff");
        winBg_ = QColor("#f4efe8");
        glassBg_ = QColor(246, 241, 233, glassAlpha);
        cardBg_ = QColor(30, 41, 59, 16);
        cardHover_ = QColor(acc.red(), acc.green(), acc.blue(), 46);
        inputBg_ = QColor(30, 41, 59, 20);
        border_ = QColor(30, 41, 59, 40);
        fg_ = QColor("#1e293b");
        sub_ = QColor(30, 41, 59, 170);
    } else {
        accentFg_ = QColor("#0d131a");
        winBg_ = QColor("#131922");
        glassBg_ = QColor(15, 21, 30, glassAlpha);
        cardBg_ = QColor(240, 244, 248, 18);
        cardHover_ = QColor(acc.red(), acc.green(), acc.blue(), 52);
        inputBg_ = QColor(240, 244, 248, 24);
        border_ = QColor(240, 244, 248, 38);
        fg_ = QColor("#e2e8f0");
        sub_ = QColor(220, 227, 238, 180);
    }

    emit changed();
}
