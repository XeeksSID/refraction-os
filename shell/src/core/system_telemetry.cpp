#include "core/system_telemetry.hpp"
#include <QDBusConnection>
#include <QDBusConnectionInterface>
#include <QDBusInterface>
#include <QDBusObjectPath>
#include <QDBusReply>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QVariantMap>

SystemTelemetry::SystemTelemetry(QObject* parent) : QObject(parent) {
    connect(&clockTimer_, &QTimer::timeout, this, &SystemTelemetry::updateClock);
    connect(&pollTimer_, &QTimer::timeout, this, &SystemTelemetry::pollHardware);

    updateClock();
    pollHardware();
    pollTimer_.start(4000);
}

void SystemTelemetry::updateClock() {
    const QDateTime now = QDateTime::currentDateTime();
    clockText_ = now.toString(QStringLiteral("HH:mm"));
    dateText_ = now.toString(QStringLiteral("dddd, dd MMMM"));
    emit clockChanged();

    // Wake cleanly right at the next minute boundary (0% idle wakeups between minutes)
    const int msToNextMinute = (60 - now.time().second()) * 1000 - now.time().msec() + 50;
    clockTimer_.setSingleShot(true);
    clockTimer_.start(qMax(1000, msToNextMinute));
}

void SystemTelemetry::pollHardware() {
    pollBattery();
    pollWifiDBus();
    pollMprisDBus();
    emit telemetryChanged();
}

void SystemTelemetry::pollBattery() {
    QDir dir(QStringLiteral("/sys/class/power_supply"));
    const auto bats = dir.entryList(QStringList{"BAT*"}, QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name);
    if (bats.isEmpty()) {
        hasBattery_ = false;
        return;
    }

    const QString base = dir.absoluteFilePath(bats.first());
    QFile capFile(base + "/capacity");
    QFile stFile(base + "/status");
    if (!capFile.open(QIODevice::ReadOnly) || !stFile.open(QIODevice::ReadOnly)) return;

    hasBattery_ = true;
    batteryPercent_ = capFile.readAll().trimmed().toInt();
    const QString st = QString::fromUtf8(stFile.readAll().trimmed());
    batteryCharging_ = (st == "Charging" || st == "Full");

    if (batteryCharging_) {
        warned20_ = false;
        warned10_ = false;
        return;
    }

    if (batteryPercent_ <= 5) {
        sendNotification("Battery Critical (5%)", "Suspending to protect your work...", 2);
        QTimer::singleShot(3000, this, &SystemTelemetry::suspendSystem);
    } else if (batteryPercent_ <= 10 && !warned10_) {
        warned10_ = true;
        warned20_ = true;
        sendNotification(QString("Battery Very Low (%1%)").arg(batteryPercent_), "Plug in your charger soon.", 2);
    } else if (batteryPercent_ <= 20 && !warned20_) {
        warned20_ = true;
        if (caffeine_) toggleCaffeine();
        sendNotification(QString("Battery Low (%1%)").arg(batteryPercent_), "Consider connecting power.", 1);
    }
}

void SystemTelemetry::pollWifiDBus() {
    QDBusInterface nm(
        QStringLiteral("org.freedesktop.NetworkManager"),
        QStringLiteral("/org/freedesktop/NetworkManager"),
        QStringLiteral("org.freedesktop.NetworkManager"),
        QDBusConnection::systemBus());

    if (!nm.isValid()) {
        wifiConnected_ = false;
        wifiSsid_.clear();
        return;
    }

    const auto primaryVar = nm.property("PrimaryConnection");
    const auto primaryPath = primaryVar.value<QDBusObjectPath>().path();
    if (primaryPath.isEmpty() || primaryPath == "/") {
        wifiConnected_ = false;
        wifiSsid_.clear();
        return;
    }

    QDBusInterface activeConn(
        QStringLiteral("org.freedesktop.NetworkManager"),
        primaryPath,
        QStringLiteral("org.freedesktop.NetworkManager.Connection.Active"),
        QDBusConnection::systemBus());

    wifiConnected_ = activeConn.isValid();
    wifiSsid_ = activeConn.property("Id").toString().left(14);
}

void SystemTelemetry::pollMprisDBus() {
    auto bus = QDBusConnection::sessionBus();
    auto* iface = bus.interface();
    if (!iface) return;

    const auto services = iface->registeredServiceNames().value();
    QString foundSvc;
    QString foundTitle;
    bool foundPlaying = false;

    for (const QString& svc : services) {
        if (!svc.startsWith(QStringLiteral("org.mpris.MediaPlayer2."))) continue;
        QDBusInterface player(
            svc,
            QStringLiteral("/org/mpris/MediaPlayer2"),
            QStringLiteral("org.mpris.MediaPlayer2.Player"),
            bus);
        if (!player.isValid()) continue;

        const QString st = player.property("PlaybackStatus").toString();
        if (st != "Playing" && st != "Paused") continue;

        const QVariantMap meta = player.property("Metadata").toMap();
        QString title = meta.value(QStringLiteral("xesam:title")).toString().trimmed();
        if (title.size() > 22) title = title.left(21) + QStringLiteral("…");

        foundSvc = svc;
        foundTitle = title;
        foundPlaying = (st == "Playing");
        if (foundPlaying) break;
    }

    mprisService_ = foundSvc;
    mediaTitle_ = foundTitle;
    mediaPlaying_ = foundPlaying;
}

void SystemTelemetry::mediaPlayPause() {
    if (mprisService_.isEmpty()) return;
    QDBusInterface player(
        mprisService_,
        QStringLiteral("/org/mpris/MediaPlayer2"),
        QStringLiteral("org.mpris.MediaPlayer2.Player"),
        QDBusConnection::sessionBus());
    player.asyncCall(QStringLiteral("PlayPause"));
    QTimer::singleShot(160, this, &SystemTelemetry::pollHardware);
}

void SystemTelemetry::mediaNext() {
    if (mprisService_.isEmpty()) return;
    QDBusInterface player(
        mprisService_,
        QStringLiteral("/org/mpris/MediaPlayer2"),
        QStringLiteral("org.mpris.MediaPlayer2.Player"),
        QDBusConnection::sessionBus());
    player.asyncCall(QStringLiteral("Next"));
    QTimer::singleShot(160, this, &SystemTelemetry::pollHardware);
}

void SystemTelemetry::toggleCaffeine() {
    QDBusInterface screenSaver(
        QStringLiteral("org.freedesktop.ScreenSaver"),
        QStringLiteral("/org/freedesktop/ScreenSaver"),
        QStringLiteral("org.freedesktop.ScreenSaver"),
        QDBusConnection::sessionBus());

    if (caffeine_) {
        if (screenSaver.isValid() && caffeineCookie_ != 0) {
            screenSaver.asyncCall(QStringLiteral("UnInhibit"), caffeineCookie_);
        }
        caffeineCookie_ = 0;
        caffeine_ = false;
        sendNotification("Keep-Awake Off", "Auto-lock resumed.", 0);
    } else {
        if (screenSaver.isValid()) {
            QDBusReply<uint32_t> reply = screenSaver.call(
                QStringLiteral("Inhibit"), QStringLiteral("refraction-shell"), QStringLiteral("Study Keep-Awake"));
            if (reply.isValid()) caffeineCookie_ = reply.value();
        }
        caffeine_ = true;
        sendNotification("Keep-Awake On", "Screen will stay awake during study.", 0);
    }
    emit telemetryChanged();
}

void SystemTelemetry::suspendSystem() {
    QDBusInterface login1(
        QStringLiteral("org.freedesktop.login1"),
        QStringLiteral("/org/freedesktop/login1"),
        QStringLiteral("org.freedesktop.login1.Manager"),
        QDBusConnection::systemBus());
    login1.asyncCall(QStringLiteral("Suspend"), false);
}

void SystemTelemetry::sendNotification(const QString& title, const QString& body, int urgency) {
    QDBusInterface notif(
        QStringLiteral("org.freedesktop.Notifications"),
        QStringLiteral("/org/freedesktop/Notifications"),
        QStringLiteral("org.freedesktop.Notifications"),
        QDBusConnection::sessionBus());
    if (!notif.isValid()) return;

    QVariantMap hints;
    hints.insert(QStringLiteral("urgency"), static_cast<uchar>(urgency));
    notif.asyncCall(
        QStringLiteral("Notify"),
        QStringLiteral("Refraction OS"),
        static_cast<uint>(0),
        QString(),
        title,
        body,
        QStringList(),
        hints,
        3500);
}
