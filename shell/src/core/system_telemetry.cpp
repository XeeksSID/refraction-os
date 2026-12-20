#include "core/system_telemetry.hpp"
#include <QDBusArgument>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusObjectPath>
#include <QDBusPendingCall>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDBusVariant>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QProcess>

namespace {

QVariantMap extractVariantMap(const QVariant& v) {
    if (v.canConvert<QDBusArgument>()) {
        QVariantMap m;
        v.value<QDBusArgument>() >> m;
        return m;
    }
    return v.toMap();
}

} // namespace

SystemTelemetry::SystemTelemetry(QObject* parent) : QObject(parent) {
    discoverBattery();

    connect(&clockTimer_, &QTimer::timeout, this, &SystemTelemetry::updateClock);
    connect(&pollTimer_, &QTimer::timeout, this, &SystemTelemetry::pollHardware);

    mprisDebounce_.setSingleShot(true);
    mprisDebounce_.setInterval(80);
    connect(&mprisDebounce_, &QTimer::timeout, this, &SystemTelemetry::pollMprisAsync);

    // Push-driven D-Bus updates (zero polling delay on Wi-Fi or Media changes)
    QDBusConnection::systemBus().connect(
        QStringLiteral("org.freedesktop.NetworkManager"),
        QStringLiteral("/org/freedesktop/NetworkManager"),
        QStringLiteral("org.freedesktop.DBus.Properties"),
        QStringLiteral("PropertiesChanged"),
        this,
        SLOT(onNmPropsChanged(QString,QVariantMap,QStringList)));

    QDBusConnection::sessionBus().connect(
        QString(),
        QStringLiteral("/org/mpris/MediaPlayer2"),
        QStringLiteral("org.freedesktop.DBus.Properties"),
        QStringLiteral("PropertiesChanged"),
        this,
        SLOT(onMprisPropsChanged(QString,QVariantMap,QStringList)));

    QDBusConnection::sessionBus().connect(
        QStringLiteral("org.freedesktop.DBus"),
        QStringLiteral("/org/freedesktop/DBus"),
        QStringLiteral("org.freedesktop.DBus"),
        QStringLiteral("NameOwnerChanged"),
        this,
        SLOT(onDbusNameOwnerChanged(QString,QString,QString)));

    updateClock();
    pollHardware();
    pollTimer_.start(15000);
}

void SystemTelemetry::discoverBattery() {
    QDir dir(QStringLiteral("/sys/class/power_supply"));
    const auto bats = dir.entryList(QStringList{"BAT*"}, QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name);
    if (!bats.isEmpty()) {
        batteryBasePath_ = dir.absoluteFilePath(bats.first());
        hasBattery_ = true;
    } else {
        batteryBasePath_.clear();
        hasBattery_ = false;
    }
}

void SystemTelemetry::onNmPropsChanged(const QString& iface, const QVariantMap& changed, const QStringList&) {
    if (iface != QStringLiteral("org.freedesktop.NetworkManager")) return;
    if (changed.contains(QStringLiteral("PrimaryConnection")) ||
        changed.contains(QStringLiteral("State")) ||
        changed.contains(QStringLiteral("WirelessEnabled"))) {
        pollWifiAsync();
    }
}

void SystemTelemetry::onMprisPropsChanged(const QString& iface, const QVariantMap&, const QStringList&) {
    if (iface == QStringLiteral("org.mpris.MediaPlayer2.Player")) {
        mprisDebounce_.start();
    }
}

void SystemTelemetry::onDbusNameOwnerChanged(const QString& name, const QString&, const QString&) {
    if (name.startsWith(QStringLiteral("org.mpris.MediaPlayer2."))) {
        mprisDebounce_.start();
    }
}

void SystemTelemetry::updateClock() {
    const QDateTime now = QDateTime::currentDateTime();
    const QString nextClock = now.toString(QStringLiteral("HH:mm"));
    const QString nextDate = now.toString(QStringLiteral("dddd, dd MMMM"));
    if (nextClock != clockText_ || nextDate != dateText_) {
        clockText_ = nextClock;
        dateText_ = nextDate;
        emit clockChanged();
    }

    const int msToNextMinute = (60 - now.time().second()) * 1000 - now.time().msec() + 50;
    clockTimer_.setSingleShot(true);
    clockTimer_.start(qMax(1000, msToNextMinute));
}

void SystemTelemetry::pollHardware() {
    pollBattery();
    pollWifiAsync();
    pollMprisAsync();
}

void SystemTelemetry::pollBattery() {
    if (batteryBasePath_.isEmpty()) return;

    QFile capFile(batteryBasePath_ + QStringLiteral("/capacity"));
    QFile stFile(batteryBasePath_ + QStringLiteral("/status"));
    if (!capFile.open(QIODevice::ReadOnly) || !stFile.open(QIODevice::ReadOnly)) return;

    const int nextPct = capFile.readAll().trimmed().toInt();
    const QString st = QString::fromUtf8(stFile.readAll().trimmed());
    const bool nextCharging = (st == QStringLiteral("Charging") || st == QStringLiteral("Full"));

    const bool changed = (!hasBattery_ || nextPct != batteryPercent_ || nextCharging != batteryCharging_);
    hasBattery_ = true;
    batteryPercent_ = nextPct;
    batteryCharging_ = nextCharging;
    if (changed) emit telemetryChanged();

    if (batteryCharging_) {
        warned20_ = false;
        warned10_ = false;
        suspended5_ = false;
        return;
    }

    if (batteryPercent_ <= 5 && !suspended5_) {
        suspended5_ = true;
        sendNotification(QStringLiteral("Battery Critical (5%)"),
                         QStringLiteral("Suspending to protect your work..."), 2);
        QTimer::singleShot(3000, this, &SystemTelemetry::suspendSystem);
    } else if (batteryPercent_ <= 10 && !warned10_) {
        warned10_ = true;
        warned20_ = true;
        sendNotification(QString("Battery Very Low (%1%)").arg(batteryPercent_),
                         QStringLiteral("Plug in your charger soon."), 2);
    } else if (batteryPercent_ <= 20 && !warned20_) {
        warned20_ = true;
        if (caffeine_) toggleCaffeine();
        sendNotification(QString("Battery Low (%1%)").arg(batteryPercent_),
                         QStringLiteral("Consider connecting power."), 1);
    }
}

void SystemTelemetry::pollWifiAsync() {
    auto msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.freedesktop.NetworkManager"),
        QStringLiteral("/org/freedesktop/NetworkManager"),
        QStringLiteral("org.freedesktop.DBus.Properties"),
        QStringLiteral("Get"));
    msg << QStringLiteral("org.freedesktop.NetworkManager")
        << QStringLiteral("PrimaryConnection");

    auto* w = new QDBusPendingCallWatcher(QDBusConnection::systemBus().asyncCall(msg), this);
    connect(w, &QDBusPendingCallWatcher::finished, this, [this, w]() {
        QDBusPendingReply<QDBusVariant> reply = *w;
        w->deleteLater();
        if (!reply.isValid()) {
            if (wifiConnected_ || !wifiSsid_.isEmpty()) {
                wifiConnected_ = false;
                wifiSsid_.clear();
                emit telemetryChanged();
            }
            return;
        }

        const QString primaryPath = reply.value().variant().value<QDBusObjectPath>().path();
        if (primaryPath.isEmpty() || primaryPath == QStringLiteral("/")) {
            if (wifiConnected_ || !wifiSsid_.isEmpty()) {
                wifiConnected_ = false;
                wifiSsid_.clear();
                emit telemetryChanged();
            }
            return;
        }

        auto idMsg = QDBusMessage::createMethodCall(
            QStringLiteral("org.freedesktop.NetworkManager"),
            primaryPath,
            QStringLiteral("org.freedesktop.DBus.Properties"),
            QStringLiteral("Get"));
        idMsg << QStringLiteral("org.freedesktop.NetworkManager.Connection.Active")
              << QStringLiteral("Id");

        auto* iw = new QDBusPendingCallWatcher(QDBusConnection::systemBus().asyncCall(idMsg), this);
        connect(iw, &QDBusPendingCallWatcher::finished, this, [this, iw]() {
            QDBusPendingReply<QDBusVariant> idReply = *iw;
            iw->deleteLater();
            const bool nextConn = idReply.isValid();
            const QString nextSsid = nextConn ? idReply.value().variant().toString().left(12) : QString();
            if (nextConn != wifiConnected_ || nextSsid != wifiSsid_) {
                wifiConnected_ = nextConn;
                wifiSsid_ = nextSsid;
                emit telemetryChanged();
            }
        });
    });
}

void SystemTelemetry::pollMprisAsync() {
    auto msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.freedesktop.DBus"),
        QStringLiteral("/org/freedesktop/DBus"),
        QStringLiteral("org.freedesktop.DBus"),
        QStringLiteral("ListNames"));

    const quint64 gen = ++mprisGen_;
    auto* w = new QDBusPendingCallWatcher(QDBusConnection::sessionBus().asyncCall(msg), this);
    connect(w, &QDBusPendingCallWatcher::finished, this, [this, w, gen]() {
        QDBusPendingReply<QStringList> reply = *w;
        w->deleteLater();
        if (gen != mprisGen_ || !reply.isValid()) return;

        QStringList players;
        for (const QString& svc : reply.value()) {
            if (svc.startsWith(QStringLiteral("org.mpris.MediaPlayer2."))) {
                players.push_back(svc);
            }
        }

        if (players.isEmpty()) {
            if (!mprisService_.isEmpty() || !mediaTitle_.isEmpty() || mediaPlaying_) {
                mprisService_.clear();
                mediaTitle_.clear();
                mediaPlaying_ = false;
                emit telemetryChanged();
            }
            return;
        }

        mprisCandSvc_.clear();
        mprisCandTitle_.clear();
        mprisCandPlaying_ = false;
        mprisPending_ = players.size();

        for (const QString& svc : players) {
            auto pmsg = QDBusMessage::createMethodCall(
                svc,
                QStringLiteral("/org/mpris/MediaPlayer2"),
                QStringLiteral("org.freedesktop.DBus.Properties"),
                QStringLiteral("GetAll"));
            pmsg << QStringLiteral("org.mpris.MediaPlayer2.Player");

            auto* pw = new QDBusPendingCallWatcher(QDBusConnection::sessionBus().asyncCall(pmsg), this);
            connect(pw, &QDBusPendingCallWatcher::finished, this, [this, pw, svc, gen]() {
                QDBusPendingReply<QVariantMap> preply = *pw;
                pw->deleteLater();
                if (gen != mprisGen_) return;

                if (preply.isValid()) {
                    const QVariantMap props = preply.value();
                    const QString st = props.value(QStringLiteral("PlaybackStatus")).toString();
                    if (st == QStringLiteral("Playing") || st == QStringLiteral("Paused")) {
                        const bool isPlaying = (st == QStringLiteral("Playing"));
                        const QVariantMap meta = extractVariantMap(props.value(QStringLiteral("Metadata")));
                        QString title = meta.value(QStringLiteral("xesam:title")).toString().trimmed();
                        if (title.size() > 22) title = title.left(21) + QStringLiteral("…");

                        if (isPlaying || mprisCandSvc_.isEmpty()) {
                            if (!mprisCandPlaying_ || isPlaying) {
                                mprisCandSvc_ = svc;
                                mprisCandTitle_ = title;
                                mprisCandPlaying_ = isPlaying;
                            }
                        }
                    }
                }

                if (--mprisPending_ <= 0) {
                    if (mprisCandSvc_ != mprisService_ ||
                        mprisCandTitle_ != mediaTitle_ ||
                        mprisCandPlaying_ != mediaPlaying_) {
                        mprisService_ = mprisCandSvc_;
                        mediaTitle_ = mprisCandTitle_;
                        mediaPlaying_ = mprisCandPlaying_;
                        emit telemetryChanged();
                    }
                }
            });
        }
    });
}

void SystemTelemetry::mediaPlayPause() {
    if (mprisService_.isEmpty()) return;
    auto msg = QDBusMessage::createMethodCall(
        mprisService_,
        QStringLiteral("/org/mpris/MediaPlayer2"),
        QStringLiteral("org.mpris.MediaPlayer2.Player"),
        QStringLiteral("PlayPause"));
    QDBusConnection::sessionBus().asyncCall(msg);
    mprisDebounce_.start();
}

void SystemTelemetry::mediaNext() {
    if (mprisService_.isEmpty()) return;
    auto msg = QDBusMessage::createMethodCall(
        mprisService_,
        QStringLiteral("/org/mpris/MediaPlayer2"),
        QStringLiteral("org.mpris.MediaPlayer2.Player"),
        QStringLiteral("Next"));
    QDBusConnection::sessionBus().asyncCall(msg);
    mprisDebounce_.start();
}

void SystemTelemetry::toggleCaffeine() {
    auto msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.freedesktop.systemd1"),
        QStringLiteral("/org/freedesktop/systemd1"),
        QStringLiteral("org.freedesktop.systemd1.Manager"),
        caffeine_ ? QStringLiteral("StartUnit") : QStringLiteral("StopUnit"));
    msg << QStringLiteral("refraction-idle.service") << QStringLiteral("replace");
    QDBusConnection::sessionBus().asyncCall(msg);

    caffeine_ = !caffeine_;
    if (caffeine_) {
        sendNotification(QStringLiteral("Keep-Awake On"),
                         QStringLiteral("Screen will stay awake during study."), 0);
    } else {
        sendNotification(QStringLiteral("Keep-Awake Off"),
                         QStringLiteral("Auto-lock resumed."), 0);
    }
    emit telemetryChanged();
}

void SystemTelemetry::suspendSystem() {
    auto msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.freedesktop.login1"),
        QStringLiteral("/org/freedesktop/login1"),
        QStringLiteral("org.freedesktop.login1.Manager"),
        QStringLiteral("Suspend"));
    msg << false;
    QDBusConnection::systemBus().asyncCall(msg);
}

void SystemTelemetry::launchDetached(const QString& program, const QStringList& args) {
    QProcess::startDetached(program, args);
}

void SystemTelemetry::sendNotification(const QString& title, const QString& body, int urgency) {
    QVariantMap hints;
    hints.insert(QStringLiteral("urgency"), static_cast<uchar>(urgency));
    auto msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.freedesktop.Notifications"),
        QStringLiteral("/org/freedesktop/Notifications"),
        QStringLiteral("org.freedesktop.Notifications"),
        QStringLiteral("Notify"));
    msg << QStringLiteral("Refraction OS")
        << static_cast<uint>(0)
        << QString()
        << title
        << body
        << QStringList()
        << hints
        << 3500;
    QDBusConnection::sessionBus().asyncCall(msg);
}
