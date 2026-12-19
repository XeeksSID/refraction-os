#include "core/control_backend.hpp"
#include <QDBusConnection>
#include <QDBusInterface>
#include <QDBusReply>
#include <QDBusVariant>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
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

void ControlBackend::pollStates() {
    readBrightness();

    // Wi-Fi radio state via NetworkManager D-Bus
    QDBusInterface nm(
        QStringLiteral("org.freedesktop.NetworkManager"),
        QStringLiteral("/org/freedesktop/NetworkManager"),
        QStringLiteral("org.freedesktop.NetworkManager"),
        QDBusConnection::systemBus());
    if (nm.isValid()) {
        wifiEnabled_ = nm.property("WirelessEnabled").toBool();
    }

    // Bluetooth adapter power via BlueZ D-Bus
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
