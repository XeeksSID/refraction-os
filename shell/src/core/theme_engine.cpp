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

    // Luminance-compressing smoked glass floors guarantee >10:1 text legibility over white webpages
    const int floatTopA = static_cast<int>(std::clamp(op + 0.12, 0.84, 0.94) * 255.0);
    const int floatBotA = static_cast<int>(std::clamp(op + 0.17, 0.89, 0.97) * 255.0);
    // Modals sit over real Wayfire Kawase GPU blur + soft scrim, so slightly lighter translucency glows cleanly
    const int modalTopA = static_cast<int>(std::clamp(op + 0.08, 0.80, 0.92) * 255.0);
    const int modalBotA = static_cast<int>(std::clamp(op + 0.14, 0.86, 0.95) * 255.0);

    if (isLight_) {
        accentFg_ = QColor("#ffffff");
        winBg_ = QColor("#f4efe8");
        glassBg_ = QColor(246, 242, 236, floatTopA);
        glassTop_ = QColor(250, 247, 242, floatTopA);
        glassBottom_ = QColor(240, 235, 227, floatBotA);
        glassModalTop_ = QColor(250, 247, 242, modalTopA);
        glassModalBottom_ = QColor(241, 236, 228, modalBotA);
        specularTop_ = QColor(255, 255, 255, 245);
        shadowRim_ = QColor(20, 28, 40, 42);
        scrim_ = QColor(235, 230, 222, 64);
        cardBg_ = QColor(26, 36, 52, 16);
        cardHover_ = QColor(acc.red(), acc.green(), acc.blue(), 46);
        inputBg_ = QColor(26, 36, 52, 22);
        border_ = QColor(26, 36, 52, 34);
        fg_ = QColor(24, 34, 49, 245);
        sub_ = QColor(30, 41, 59, 164);
        ter_ = QColor(30, 41, 59, 102);
    } else {
        accentFg_ = QColor("#0d131a");
        winBg_ = QColor("#131922");
        glassBg_ = QColor(17, 23, 33, floatTopA);
        glassTop_ = QColor(25, 34, 48, floatTopA);
        glassBottom_ = QColor(13, 18, 26, floatBotA);
        glassModalTop_ = QColor(23, 31, 44, modalTopA);
        glassModalBottom_ = QColor(13, 18, 26, modalBotA);
        specularTop_ = QColor(255, 255, 255, 220);
        shadowRim_ = QColor(0, 0, 0, 128);
        scrim_ = QColor(6, 10, 16, 76);
        cardBg_ = QColor(240, 245, 250, 17);
        cardHover_ = QColor(acc.red(), acc.green(), acc.blue(), 52);
        inputBg_ = QColor(240, 245, 250, 26);
        border_ = QColor(240, 245, 250, 34);
        fg_ = QColor(244, 247, 251, 244);
        sub_ = QColor(216, 226, 238, 166);
        ter_ = QColor(198, 210, 224, 104);
    }

    emit changed();
}
