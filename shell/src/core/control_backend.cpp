#include "core/control_backend.hpp"
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCall>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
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

    QDBusConnection::systemBus().connect(
        QStringLiteral("org.freedesktop.NetworkManager"),
        QStringLiteral("/org/freedesktop/NetworkManager"),
        QStringLiteral("org.freedesktop.DBus.Properties"),
        QStringLiteral("PropertiesChanged"),
        this,
        SLOT(onNmPropsChanged(QString, QVariantMap, QStringList)));

    if (!btAdapterPath_.isEmpty()) {
        QDBusConnection::systemBus().connect(
            QStringLiteral("org.bluez"),
            btAdapterPath_,
            QStringLiteral("org.freedesktop.DBus.Properties"),
            QStringLiteral("PropertiesChanged"),
            this,
            SLOT(onBtPropsChanged(QString, QVariantMap, QStringList)));
    }

    pollStates();
    pollTimer_.setInterval(15000);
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

void ControlBackend::onNmPropsChanged(const QString& iface, const QVariantMap& props, const QStringList&) {
    if (iface != QStringLiteral("org.freedesktop.NetworkManager")) return;
    if (props.contains(QStringLiteral("WirelessEnabled"))) {
        const bool next = props.value(QStringLiteral("WirelessEnabled")).toBool();
        if (next != wifiEnabled_) {
            wifiEnabled_ = next;
            emit changed();
        }
    }
}

void ControlBackend::onBtPropsChanged(const QString& iface, const QVariantMap& props, const QStringList&) {
    if (iface != QStringLiteral("org.bluez.Adapter1")) return;
    if (props.contains(QStringLiteral("Powered"))) {
        const bool next = props.value(QStringLiteral("Powered")).toBool();
        if (next != bluetoothEnabled_) {
            bluetoothEnabled_ = next;
            emit changed();
        }
    }
}

void ControlBackend::refresh() {
    pollStates();
}

bool ControlBackend::readBrightness() {
    if (backlightDir_.isEmpty()) return false;
    QFile bf(backlightDir_ + QStringLiteral("/brightness"));
    if (bf.open(QIODevice::ReadOnly)) {
        const int cur = bf.readAll().trimmed().toInt();
        const int next = std::clamp(static_cast<int>(std::lround(100.0 * cur / maxBrightness_)), 5, 100);
        if (next != brightness_) {
            brightness_ = next;
            return true;
        }
    }
    return false;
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
    // Delegate to the single OS-wide chrome sync script (reads /etc/refraction/window-buttons.conf)
    QProcess::startDetached(
        QStringLiteral("/usr/local/bin/refraction-sync-buttons"),
        {toLight ? QStringLiteral("light") : QStringLiteral("dark")});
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
        syncGtkAndWayfireTheme(nextLight);
    }
    emit appearanceChanged();
}

void ControlBackend::pollStates() {
    if (readBrightness()) {
        emit changed();
    }

    auto nmMsg = QDBusMessage::createMethodCall(
        QStringLiteral("org.freedesktop.NetworkManager"),
        QStringLiteral("/org/freedesktop/NetworkManager"),
        QStringLiteral("org.freedesktop.DBus.Properties"),
        QStringLiteral("Get"));
    nmMsg << QStringLiteral("org.freedesktop.NetworkManager")
          << QStringLiteral("WirelessEnabled");
    auto* nw = new QDBusPendingCallWatcher(QDBusConnection::systemBus().asyncCall(nmMsg), this);
    connect(nw, &QDBusPendingCallWatcher::finished, this, [this, nw]() {
        QDBusPendingReply<QDBusVariant> reply = *nw;
        nw->deleteLater();
        if (!reply.isValid()) return;
        const bool next = reply.value().variant().toBool();
        if (next != wifiEnabled_) {
            wifiEnabled_ = next;
            emit changed();
        }
    });

    if (!btAdapterPath_.isEmpty()) {
        auto btMsg = QDBusMessage::createMethodCall(
            QStringLiteral("org.bluez"),
            btAdapterPath_,
            QStringLiteral("org.freedesktop.DBus.Properties"),
            QStringLiteral("Get"));
        btMsg << QStringLiteral("org.bluez.Adapter1")
              << QStringLiteral("Powered");
        auto* bw = new QDBusPendingCallWatcher(QDBusConnection::systemBus().asyncCall(btMsg), this);
        connect(bw, &QDBusPendingCallWatcher::finished, this, [this, bw]() {
            QDBusPendingReply<QDBusVariant> reply = *bw;
            bw->deleteLater();
            if (!reply.isValid()) return;
            const bool next = reply.value().variant().toBool();
            if (next != bluetoothEnabled_) {
                bluetoothEnabled_ = next;
                emit changed();
            }
        });
    }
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
        QProcess::startDetached(QStringLiteral("brightnessctl"),
                                {QStringLiteral("set"), QString("%1%").arg(clamped)});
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
    auto msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.freedesktop.NetworkManager"),
        QStringLiteral("/org/freedesktop/NetworkManager"),
        QStringLiteral("org.freedesktop.DBus.Properties"),
        QStringLiteral("Set"));
    msg << QStringLiteral("org.freedesktop.NetworkManager")
        << QStringLiteral("WirelessEnabled")
        << QVariant::fromValue(QDBusVariant(next));
    QDBusConnection::systemBus().asyncCall(msg);
    wifiEnabled_ = next;
    emit changed();
}

void ControlBackend::toggleBluetooth() {
    if (btAdapterPath_.isEmpty()) return;
    const bool next = !bluetoothEnabled_;
    auto msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.bluez"),
        btAdapterPath_,
        QStringLiteral("org.freedesktop.DBus.Properties"),
        QStringLiteral("Set"));
    msg << QStringLiteral("org.bluez.Adapter1")
        << QStringLiteral("Powered")
        << QVariant::fromValue(QDBusVariant(next));
    QDBusConnection::systemBus().asyncCall(msg);
    bluetoothEnabled_ = next;
    emit changed();
}

void ControlBackend::toggleNightLight() {
    readThemeNightLight();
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
