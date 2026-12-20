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
    double op = 0.82;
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
            op = std::clamp(obj.value("opacity").toDouble(0.82), 0.58, 0.96);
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

    // macOS 27 Golden Gate Liquid Glass Clarity Curve:
    // 60% = Clear (~0.58), 82% = Balanced (~0.78 dark / ~0.82 light), 96% = Tinted (~0.92)
    const double t = std::clamp((op - 0.60) / 0.36, 0.0, 1.0);
    if (isLight_) {
        const int glassAlpha = static_cast<int>((0.62 + t * 0.32) * 255.0);
        accentFg_ = QColor("#ffffff");
        winBg_ = QColor("#f3f5f8");
        glassBg_ = QColor(246, 248, 252, glassAlpha);
        cardBg_ = QColor(255, 255, 255, static_cast<int>(125 + t * 45));
        cardHover_ = QColor(acc.red(), acc.green(), acc.blue(), 54);
        inputBg_ = QColor(15, 23, 42, 22);
        border_ = QColor(255, 255, 255, 212);
        fg_ = QColor("#0f172a");
        sub_ = QColor(30, 41, 59, 184);
    } else {
        const int glassAlpha = static_cast<int>((0.58 + t * 0.34) * 255.0);
        accentFg_ = QColor("#0b1016");
        winBg_ = QColor("#11151c");
        glassBg_ = QColor(18, 22, 30, glassAlpha);
        cardBg_ = QColor(255, 255, 255, static_cast<int>(22 + t * 10));
        cardHover_ = QColor(acc.red(), acc.green(), acc.blue(), 62);
        inputBg_ = QColor(255, 255, 255, 26);
        border_ = QColor(255, 255, 255, static_cast<int>(64 - t * 16));
        fg_ = QColor("#f1f5f9");
        sub_ = QColor(226, 232, 240, 192);
    }

    emit changed();
}
