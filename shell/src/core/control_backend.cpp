#include "core/control_backend.hpp"
#include <QDBusConnection>
#include <QDBusInterface>
#include <QDBusVariant>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QRegularExpression>
#include <QSaveFile>
#include <algorithm>
#include <cmath>

ControlBackend::ControlBackend(QObject* parent) : QObject(parent) {
    discoverHardware();
    readThemeNightLight();
    pollStates();

    pollTimer_.setInterval(4000);
    connect(&pollTimer_, &QTimer::timeout, this, &ControlBackend::pollStates);
    pollTimer_.start();
}

void ControlBackend::discoverHardware() {
    QDir blRoot(QStringLiteral("/sys/class/backlight"));
    const auto blDevs = blRoot.entryList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name);
    if (!blDevs.isEmpty()) {
        backlightDir_ = blRoot.absoluteFilePath(blDevs.first());
        QFile mf(backlightDir_ + QStringLiteral("/max_brightness"));
        if (mf.open(QIODevice::ReadOnly)) {
            maxBrightness_ = std::max(1, mf.readAll().trimmed().toInt());
        }
    }

    QDir btRoot(QStringLiteral("/sys/class/bluetooth"));
    const auto btDevs = btRoot.entryList(QStringList{"hci*"}, QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name);
    if (!btDevs.isEmpty()) {
        btAdapterPath_ = QStringLiteral("/org/bluez/") + btDevs.first();
    }
}

void ControlBackend::refresh() {
    pollStates();
}

void ControlBackend::readBrightness() {
    if (backlightDir_.isEmpty()) return;
    QFile bf(backlightDir_ + QStringLiteral("/brightness"));
    if (bf.open(QIODevice::ReadOnly)) {
        const int cur = bf.readAll().trimmed().toInt();
        brightness_ = std::clamp(static_cast<int>(std::lround(100.0 * cur / maxBrightness_)), 5, 100);
    }
}

void ControlBackend::readThemeNightLight() {
    const QString path = QDir::homePath() + QStringLiteral("/.config/refraction/theme.json");
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly)) return;
    const auto doc = QJsonDocument::fromJson(f.readAll());
    if (!doc.isObject()) return;
    const auto obj = doc.object();
    nightLight_ = obj.value(QStringLiteral("night_light")).toBool(false);
    nightTemp_ = std::clamp(obj.value(QStringLiteral("night_temp")).toInt(4200), 2500, 6000);
}

void ControlBackend::saveThemeNightLight(bool enabled) {
    const QString path = QDir::homePath() + QStringLiteral("/.config/refraction/theme.json");
    QJsonObject obj;
    QFile f(path);
    if (f.open(QIODevice::ReadOnly)) {
        const auto doc = QJsonDocument::fromJson(f.readAll());
        if (doc.isObject()) obj = doc.object();
        f.close();
    }
    obj.insert(QStringLiteral("night_light"), enabled);
    QDir().mkpath(QFileInfo(path).absolutePath());
    QSaveFile out(path);
    if (out.open(QIODevice::WriteOnly)) {
        out.write(QJsonDocument(obj).toJson(QJsonDocument::Indented));
        out.commit();
    }
}

void ControlBackend::syncGtkAndWayfireTheme(bool toLight) {
    const QString cfg = QDir::homePath() + QStringLiteral("/.config");
    const QString tbBg = toLight ? QStringLiteral("#ebe4da") : QStringLiteral("#151b24");
    const QString tbInact = toLight ? QStringLiteral("#dfd8ce") : QStringLiteral("#10151d");
    const QString tbFg = toLight ? QStringLiteral("#1e293b") : QStringLiteral("#e2e8f0");
    const QString tbBorder = toLight ? QStringLiteral("rgba(30, 41, 59, 0.14)") : QStringLiteral("rgba(240, 244, 248, 0.10)");
    const QString gtkTheme = toLight ? QStringLiteral("Adwaita") : QStringLiteral("Adwaita-dark");
    const QString darkFlag = toLight ? QStringLiteral("0") : QStringLiteral("1");

    const QString css = QString(R"(headerbar, .titlebar {
    background-color: %1;
    background-image: none;
    color: %3;
    border-bottom: 1px solid %4;
    box-shadow: none;
    min-height: 34px;
    padding: 0 10px;
    font-family: "Inter", sans-serif;
    font-weight: 500;
}
headerbar:backdrop, .titlebar:backdrop {
    background-color: %2;
    color: alpha(%3, 0.65);
}
headerbar button.titlebutton, .titlebar button.titlebutton {
    min-width: 13px;
    min-height: 13px;
    padding: 0;
    margin: 0 3px;
    border-radius: 999px;
    border: 1px solid rgba(0, 0, 0, 0.22);
    box-shadow: none;
    background-image: none;
    color: transparent;
    -gtk-icon-shadow: none;
}
headerbar button.titlebutton.minimize, .titlebar button.titlebutton.minimize { background-color: #febc2e; }
headerbar button.titlebutton.maximize, .titlebar button.titlebutton.maximize { background-color: #28c840; }
headerbar button.titlebutton.close, .titlebar button.titlebutton.close { background-color: #ff5f57; }
headerbar:backdrop button.titlebutton, .titlebar:backdrop button.titlebutton {
    background-color: alpha(%3, 0.22);
    border-color: transparent;
    color: transparent;
}
headerbar:hover button.titlebutton, .titlebar:hover button.titlebutton {
    color: rgba(0, 0, 0, 0.65);
}
headerbar button.titlebutton:hover, .titlebar button.titlebutton:hover {
    color: rgba(0, 0, 0, 0.85);
    opacity: 0.94;
}
)").arg(tbBg, tbInact, tbFg, tbBorder);

    for (const QString& ver : {QStringLiteral("gtk-3.0"), QStringLiteral("gtk-4.0")}) {
        const QString dir = cfg + "/" + ver;
        QDir().mkpath(dir);

        QSaveFile cssOut(dir + "/gtk.css");
        if (cssOut.open(QIODevice::WriteOnly)) {
            cssOut.write(css.toUtf8());
            cssOut.commit();
        }

        const QString sPath = dir + "/settings.ini";
        QString sTxt;
        QFile sf(sPath);
        if (sf.open(QIODevice::ReadOnly)) {
            sTxt = QString::fromUtf8(sf.readAll());
            sf.close();
        }
        if (!sTxt.contains(QStringLiteral("[Settings]"))) sTxt = QStringLiteral("[Settings]\n") + sTxt;
        sTxt.remove(QRegularExpression(QStringLiteral("(?m)^gtk-theme-name=.*\\n?")));
        sTxt.remove(QRegularExpression(QStringLiteral("(?m)^gtk-application-prefer-dark-theme=.*\\n?")));
        if (!sTxt.endsWith('\n')) sTxt += '\n';
        sTxt += QString("gtk-theme-name=%1\ngtk-application-prefer-dark-theme=%2\n").arg(gtkTheme, darkFlag);

        QSaveFile sOut(sPath);
        if (sOut.open(QIODevice::WriteOnly)) {
            sOut.write(sTxt.toUtf8());
            sOut.commit();
        }
    }

    const QString wfPath = cfg + QStringLiteral("/wayfire.ini");
    QFile wf(wfPath);
    if (wf.open(QIODevice::ReadOnly)) {
        QString txt = QString::fromUtf8(wf.readAll());
        wf.close();
        const QString act = toLight ? QStringLiteral("0.922 0.894 0.855 1.0") : QStringLiteral("0.082 0.106 0.141 1.0");
        const QString inact = toLight ? QStringLiteral("0.875 0.847 0.808 1.0") : QStringLiteral("0.063 0.082 0.114 1.0");
        txt.replace(QRegularExpression(QStringLiteral("(?m)^active_color\\s*=.*$")), QString("active_color = %1").arg(act));
        txt.replace(QRegularExpression(QStringLiteral("(?m)^inactive_color\\s*=.*$")), QString("inactive_color = %1").arg(inact));
        QSaveFile wfOut(wfPath);
        if (wfOut.open(QIODevice::WriteOnly)) {
            wfOut.write(txt.toUtf8());
            wfOut.commit();
        }
    }

    QProcess::startDetached(QStringLiteral("gsettings"),
                            {QStringLiteral("set"), QStringLiteral("org.gnome.desktop.interface"),
                             QStringLiteral("color-scheme"),
                             toLight ? QStringLiteral("prefer-light") : QStringLiteral("prefer-dark")});
}

void ControlBackend::toggleAppearance() {
    const QString path = QDir::homePath() + QStringLiteral("/.config/refraction/theme.json");
    QJsonObject obj;
    QFile f(path);
    if (f.open(QIODevice::ReadOnly)) {
        const auto doc = QJsonDocument::fromJson(f.readAll());
        if (doc.isObject()) obj = doc.object();
        f.close();
    }
    const bool currentlyLight = (obj.value(QStringLiteral("mode")).toString("dark").compare("light", Qt::CaseInsensitive) == 0);
    const bool nextLight = !currentlyLight;
    obj.insert(QStringLiteral("mode"), nextLight ? QStringLiteral("light") : QStringLiteral("dark"));

    QDir().mkpath(QFileInfo(path).absolutePath());
    QSaveFile out(path);
    if (out.open(QIODevice::WriteOnly)) {
        out.write(QJsonDocument(obj).toJson(QJsonDocument::Indented));
        out.commit();
    }
    syncGtkAndWayfireTheme(nextLight);
    emit appearanceChanged();
}

void ControlBackend::pollStates() {
    readBrightness();

    QDBusInterface nm(
        QStringLiteral("org.freedesktop.NetworkManager"),
        QStringLiteral("/org/freedesktop/NetworkManager"),
        QStringLiteral("org.freedesktop.NetworkManager"),
        QDBusConnection::systemBus());
    if (nm.isValid()) {
        wifiEnabled_ = nm.property("WirelessEnabled").toBool();
    }

    if (!btAdapterPath_.isEmpty()) {
        QDBusInterface bt(
            QStringLiteral("org.bluez"),
            btAdapterPath_,
            QStringLiteral("org.bluez.Adapter1"),
            QDBusConnection::systemBus());
        if (bt.isValid()) {
            bluetoothEnabled_ = bt.property("Powered").toBool();
        }
    }

    emit changed();
}

void ControlBackend::setBrightness(int percent) {
    const int clamped = std::clamp(percent, 5, 100);
    brightness_ = clamped;

    bool wroteDirect = false;
    if (!backlightDir_.isEmpty()) {
        const int target = std::max(1, static_cast<int>(std::lround(maxBrightness_ * (clamped / 100.0))));
        QFile bf(backlightDir_ + QStringLiteral("/brightness"));
        if (bf.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
            bf.write(QByteArray::number(target));
            bf.close();
            wroteDirect = true;
        }
    }
    if (!wroteDirect) {
        QProcess::startDetached(QStringLiteral("brightnessctl"), {QStringLiteral("set"), QString("%1%").arg(clamped)});
    }
    emit changed();
}

void ControlBackend::adjustBrightness(int deltaPercent) {
    readBrightness();
    setBrightness(brightness_ + deltaPercent);
    emit brightnessOsd(brightness_);
}

void ControlBackend::toggleWifi() {
    const bool next = !wifiEnabled_;
    QDBusInterface props(
        QStringLiteral("org.freedesktop.NetworkManager"),
        QStringLiteral("/org/freedesktop/NetworkManager"),
        QStringLiteral("org.freedesktop.DBus.Properties"),
        QDBusConnection::systemBus());
    if (props.isValid()) {
        props.asyncCall(QStringLiteral("Set"),
                        QStringLiteral("org.freedesktop.NetworkManager"),
                        QStringLiteral("WirelessEnabled"),
                        QVariant::fromValue(QDBusVariant(next)));
    }
    wifiEnabled_ = next;
    emit changed();
    QTimer::singleShot(500, this, &ControlBackend::pollStates);
}

void ControlBackend::toggleBluetooth() {
    if (btAdapterPath_.isEmpty()) return;
    const bool next = !bluetoothEnabled_;
    QDBusInterface props(
        QStringLiteral("org.bluez"),
        btAdapterPath_,
        QStringLiteral("org.freedesktop.DBus.Properties"),
        QDBusConnection::systemBus());
    if (props.isValid()) {
        props.asyncCall(QStringLiteral("Set"),
                        QStringLiteral("org.bluez.Adapter1"),
                        QStringLiteral("Powered"),
                        QVariant::fromValue(QDBusVariant(next)));
    }
    bluetoothEnabled_ = next;
    emit changed();
    QTimer::singleShot(450, this, &ControlBackend::pollStates);
}

void ControlBackend::toggleNightLight() {
    nightLight_ = !nightLight_;
    saveThemeNightLight(nightLight_);
    QProcess::startDetached(QStringLiteral("pkill"), {QStringLiteral("-x"), QStringLiteral("wlsunset")});
    if (nightLight_) {
        QTimer::singleShot(140, this, [this]() {
            QProcess::startDetached(QStringLiteral("wlsunset"),
                                    {QStringLiteral("-T"), QStringLiteral("6500"),
                                     QStringLiteral("-t"), QString::number(nightTemp_)});
        });
    }
    emit changed();
}

void ControlBackend::toggleDnd() {
    dnd_ = !dnd_;
    emit changed();
}
