#include "bt_backend.hpp"
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCall>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDBusVariant>
#include <QDir>
#include <QProcess>
#include <QRegularExpression>
#include <algorithm>

namespace {
constexpr const char* kAgentPath = "/org/refraction/bt_agent";
}

BluetoothBackend::BluetoothBackend(QObject* parent) : QObject(parent) {
    qDBusRegisterMetaType<BtInterfaceMap>();
    qDBusRegisterMetaType<BtManagedObjectMap>();

    QDir btRoot(QStringLiteral("/sys/class/bluetooth"));
    const auto devs = btRoot.entryList(QStringList{"hci*"}, QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name);
    if (!devs.isEmpty()) {
        adapterPath_ = QStringLiteral("/org/bluez/") + devs.first();
    }

    refreshDebounce_.setSingleShot(true);
    refreshDebounce_.setInterval(120);
    connect(&refreshDebounce_, &QTimer::timeout, this, &BluetoothBackend::fetchManagedObjects);

    scanStopTimer_.setSingleShot(true);
    scanStopTimer_.setInterval(14000);
    connect(&scanStopTimer_, &QTimer::timeout, this, &BluetoothBackend::stopScan);

    auto bus = QDBusConnection::systemBus();
    bus.connect(QStringLiteral("org.bluez"), QString(),
                QStringLiteral("org.freedesktop.DBus.Properties"),
                QStringLiteral("PropertiesChanged"),
                this, SLOT(onBluezPropsChanged(QString,QVariantMap,QStringList)));
    bus.connect(QStringLiteral("org.bluez"), QStringLiteral("/"),
                QStringLiteral("org.freedesktop.DBus.ObjectManager"),
                QStringLiteral("InterfacesAdded"),
                this, SLOT(onInterfacesChanged()));
    bus.connect(QStringLiteral("org.bluez"), QStringLiteral("/"),
                QStringLiteral("org.freedesktop.DBus.ObjectManager"),
                QStringLiteral("InterfacesRemoved"),
                this, SLOT(onInterfacesChanged()));

    registerAgent();
    fetchManagedObjects();
}

BluetoothBackend::~BluetoothBackend() {
    if (scanning_) stopScan();
    unregisterAgent();
}

void BluetoothBackend::registerAgent() {
    auto bus = QDBusConnection::systemBus();
    if (!bus.registerObject(QString::fromLatin1(kAgentPath), &agent_, QDBusConnection::ExportAllSlots)) {
        return;
    }
    auto regMsg = QDBusMessage::createMethodCall(
        QStringLiteral("org.bluez"),
        QStringLiteral("/org/bluez"),
        QStringLiteral("org.bluez.AgentManager1"),
        QStringLiteral("RegisterAgent"));
    regMsg << QVariant::fromValue(QDBusObjectPath(QString::fromLatin1(kAgentPath)))
           << QStringLiteral("DisplayYesNo");
    bus.asyncCall(regMsg);

    auto defMsg = QDBusMessage::createMethodCall(
        QStringLiteral("org.bluez"),
        QStringLiteral("/org/bluez"),
        QStringLiteral("org.bluez.AgentManager1"),
        QStringLiteral("RequestDefaultAgent"));
    defMsg << QVariant::fromValue(QDBusObjectPath(QString::fromLatin1(kAgentPath)));
    bus.asyncCall(defMsg);
    agentRegistered_ = true;
}

void BluetoothBackend::unregisterAgent() {
    if (!agentRegistered_) return;
    auto bus = QDBusConnection::systemBus();
    auto msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.bluez"),
        QStringLiteral("/org/bluez"),
        QStringLiteral("org.bluez.AgentManager1"),
        QStringLiteral("UnregisterAgent"));
    msg << QVariant::fromValue(QDBusObjectPath(QString::fromLatin1(kAgentPath)));
    bus.asyncCall(msg);
    bus.unregisterObject(QString::fromLatin1(kAgentPath));
    agentRegistered_ = false;
}

void BluetoothBackend::onBluezPropsChanged(const QString& iface, const QVariantMap&, const QStringList&) {
    if (iface == QStringLiteral("org.bluez.Adapter1") ||
        iface == QStringLiteral("org.bluez.Device1") ||
        iface == QStringLiteral("org.bluez.Battery1")) {
        refreshDebounce_.start();
    }
}

void BluetoothBackend::onInterfacesChanged() {
    refreshDebounce_.start();
}

QString BluetoothBackend::iconForBluezDevice(const QString& bluezIcon, const QString& name) {
    const QString i = bluezIcon.toLower();
    const QString n = name.toLower();
    if (i.contains("headset") || i.contains("headphone") || n.contains("buds") || n.contains("airpod") || n.contains("pods") || n.contains("neckband")) {
        return QStringLiteral("headphones");
    }
    if (i.contains("audio") || i.contains("speaker") || n.contains("speaker") || n.contains("xtreme") || n.contains("jbl") || n.contains("boat")) {
        return QStringLiteral("speaker");
    }
    if (i.contains("mouse") || n.contains("mouse")) return QStringLiteral("mouse");
    if (i.contains("keyboard") || n.contains("keyboard")) return QStringLiteral("keyboard");
    if (i.contains("gaming") || i.contains("joypad") || n.contains("controller") || n.contains("xbox")) return QStringLiteral("gamepad");
    if (i.contains("phone") || n.contains("phone") || n.contains("iphone") || n.contains("pixel") || n.contains("galaxy")) return QStringLiteral("phone");
    return QStringLiteral("bluetooth");
}

QString BluetoothBackend::categoryLabel(const QString& iconType) {
    if (iconType == "headphones" || iconType == "speaker") return QStringLiteral("Audio");
    if (iconType == "mouse" || iconType == "keyboard" || iconType == "gamepad") return QStringLiteral("Input");
    if (iconType == "phone") return QStringLiteral("Phone");
    return QStringLiteral("Device");
}

bool BluetoothBackend::looksLikeRawMac(const QString& name) {
    static const QRegularExpression re(QStringLiteral("^([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}$"));
    return re.match(name.trimmed()).hasMatch();
}

void BluetoothBackend::refresh() {
    fetchManagedObjects();
}

void BluetoothBackend::fetchManagedObjects() {
    auto msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.bluez"),
        QStringLiteral("/"),
        QStringLiteral("org.freedesktop.DBus.ObjectManager"),
        QStringLiteral("GetManagedObjects"));

    auto* w = new QDBusPendingCallWatcher(QDBusConnection::systemBus().asyncCall(msg), this);
    connect(w, &QDBusPendingCallWatcher::finished, this, [this, w]() {
        QDBusPendingReply<BtManagedObjectMap> reply = *w;
        w->deleteLater();
        if (!reply.isValid()) {
            statusText_ = QStringLiteral("Bluetooth service unavailable");
            emit stateChanged();
            return;
        }

        const BtManagedObjectMap objs = reply.value();
        QString foundAdapter;
        bool isPowered = false;
        bool isDiscovering = false;

        for (auto it = objs.constBegin(); it != objs.constEnd(); ++it) {
            if (it.value().contains(QStringLiteral("org.bluez.Adapter1"))) {
                foundAdapter = it.key().path();
                const auto props = it.value().value(QStringLiteral("org.bluez.Adapter1"));
                isPowered = props.value(QStringLiteral("Powered")).toBool();
                isDiscovering = props.value(QStringLiteral("Discovering")).toBool();
                break;
            }
        }

        adapterPath_ = foundAdapter;
        powered_ = isPowered;
        scanning_ = isDiscovering;

        struct DevEntry {
            QString path;
            QString name;
            QString address;
            QString icon;
            QString category;
            bool paired = false;
            bool connected = false;
            bool trusted = false;
            int battery = -1;
            int rssi = -100;
        };

        QList<DevEntry> paired;
        QList<DevEntry> avail;

        for (auto it = objs.constBegin(); it != objs.constEnd(); ++it) {
            const auto& ifaces = it.value();
            if (!ifaces.contains(QStringLiteral("org.bluez.Device1"))) continue;
            const auto dev = ifaces.value(QStringLiteral("org.bluez.Device1"));

            DevEntry d;
            d.path = it.key().path();
            d.address = dev.value(QStringLiteral("Address")).toString();
            d.name = dev.value(QStringLiteral("Alias")).toString().trimmed();
            if (d.name.isEmpty()) d.name = dev.value(QStringLiteral("Name")).toString().trimmed();
            if (d.name.isEmpty()) d.name = d.address;
            d.paired = dev.value(QStringLiteral("Paired")).toBool();
            d.connected = dev.value(QStringLiteral("Connected")).toBool();
            d.trusted = dev.value(QStringLiteral("Trusted")).toBool();
            d.rssi = dev.value(QStringLiteral("RSSI"), -100).toInt();

            if (ifaces.contains(QStringLiteral("org.bluez.Battery1"))) {
                d.battery = ifaces.value(QStringLiteral("org.bluez.Battery1"))
                                .value(QStringLiteral("Percentage"), -1).toInt();
            }

            d.icon = iconForBluezDevice(dev.value(QStringLiteral("Icon")).toString(), d.name);
            d.category = categoryLabel(d.icon);

            if (d.paired || d.connected) {
                paired.push_back(d);
            } else if (isPowered && !looksLikeRawMac(d.name)) {
                avail.push_back(d);
            }
        }

        std::sort(paired.begin(), paired.end(), [](const DevEntry& a, const DevEntry& b) {
            if (a.connected != b.connected) return a.connected;
            return a.name.compare(b.name, Qt::CaseInsensitive) < 0;
        });
        std::sort(avail.begin(), avail.end(), [](const DevEntry& a, const DevEntry& b) {
            return a.rssi > b.rssi;
        });

        auto toList = [](const QList<DevEntry>& src) {
            QVariantList list;
            list.reserve(src.size());
            for (const auto& d : src) {
                list.push_back(QVariantMap{
                    {"path", d.path},
                    {"name", d.name},
                    {"address", d.address},
                    {"icon", d.icon},
                    {"category", d.category},
                    {"paired", d.paired},
                    {"connected", d.connected},
                    {"trusted", d.trusted},
                    {"battery", d.battery}
                });
            }
            return list;
        };

        pairedDevices_ = toList(paired);
        availableDevices_ = toList(avail);

        if (adapterPath_.isEmpty()) statusText_ = QStringLiteral("No Bluetooth adapter found");
        else if (!powered_) statusText_ = QStringLiteral("Bluetooth is turned off");
        else if (busyPath_.isEmpty() && statusText_.startsWith(QStringLiteral("Bluetooth is"))) statusText_.clear();

        emit devicesChanged();
        emit stateChanged();
    });
}

void BluetoothBackend::setPowered(bool on) {
    if (adapterPath_.isEmpty()) return;
    if (on) {
        QProcess::startDetached(QStringLiteral("rfkill"), {QStringLiteral("unblock"), QStringLiteral("bluetooth")});
    } else if (scanning_) {
        stopScan();
    }

    powered_ = on;
    statusText_ = on ? QStringLiteral("Turning Bluetooth on...") : QStringLiteral("Bluetooth is turned off");
    emit stateChanged();

    auto msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.bluez"),
        adapterPath_,
        QStringLiteral("org.freedesktop.DBus.Properties"),
        QStringLiteral("Set"));
    msg << QStringLiteral("org.bluez.Adapter1")
        << QStringLiteral("Powered")
        << QVariant::fromValue(QDBusVariant(on));
    QDBusConnection::systemBus().asyncCall(msg);

    QTimer::singleShot(500, this, &BluetoothBackend::fetchManagedObjects);
}

void BluetoothBackend::startScan() {
    if (adapterPath_.isEmpty() || !powered_) return;
    auto msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.bluez"),
        adapterPath_,
        QStringLiteral("org.bluez.Adapter1"),
        QStringLiteral("StartDiscovery"));
    QDBusConnection::systemBus().asyncCall(msg);
    scanning_ = true;
    statusText_ = QStringLiteral("Scanning for nearby devices...");
    scanStopTimer_.start();
    emit stateChanged();
}

void BluetoothBackend::stopScan() {
    scanStopTimer_.stop();
    if (adapterPath_.isEmpty()) return;
    auto msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.bluez"),
        adapterPath_,
        QStringLiteral("org.bluez.Adapter1"),
        QStringLiteral("StopDiscovery"));
    QDBusConnection::systemBus().asyncCall(msg);
    scanning_ = false;
    if (statusText_.startsWith(QStringLiteral("Scanning"))) statusText_.clear();
    emit stateChanged();
}

void BluetoothBackend::setTrusted(const QString& objectPath, bool trusted) {
    if (objectPath.isEmpty()) return;
    auto msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.bluez"),
        objectPath,
        QStringLiteral("org.freedesktop.DBus.Properties"),
        QStringLiteral("Set"));
    msg << QStringLiteral("org.bluez.Device1")
        << QStringLiteral("Trusted")
        << QVariant::fromValue(QDBusVariant(trusted));
    QDBusConnection::systemBus().asyncCall(msg);
    refreshDebounce_.start();
}

void BluetoothBackend::connectDevice(const QString& objectPath) {
    if (objectPath.isEmpty()) return;
    busyPath_ = objectPath;
    statusText_ = QStringLiteral("Connecting...");
    emit stateChanged();

    // Auto-trust so once connected, future power-ons auto-connect like Windows 11
    setTrusted(objectPath, true);

    auto msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.bluez"),
        objectPath,
        QStringLiteral("org.bluez.Device1"),
        QStringLiteral("Connect"));
    auto* w = new QDBusPendingCallWatcher(QDBusConnection::systemBus().asyncCall(msg, 12000), this);
    connect(w, &QDBusPendingCallWatcher::finished, this, [this, w](void) {
        QDBusPendingReply<> reply = *w;
        w->deleteLater();
        busyPath_.clear();
        statusText_ = reply.isError()
            ? QString("Connection failed: %1").arg(reply.error().message().left(48))
            : QString();
        emit stateChanged();
        fetchManagedObjects();
    });
}

void BluetoothBackend::disconnectDevice(const QString& objectPath) {
    if (objectPath.isEmpty()) return;
    busyPath_ = objectPath;
    statusText_ = QStringLiteral("Disconnecting...");
    emit stateChanged();

    auto msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.bluez"),
        objectPath,
        QStringLiteral("org.bluez.Device1"),
        QStringLiteral("Disconnect"));
    auto* w = new QDBusPendingCallWatcher(QDBusConnection::systemBus().asyncCall(msg, 8000), this);
    connect(w, &QDBusPendingCallWatcher::finished, this, [this, w]() {
        w->deleteLater();
        busyPath_.clear();
        statusText_.clear();
        emit stateChanged();
        fetchManagedObjects();
    });
}

void BluetoothBackend::pairAndConnect(const QString& objectPath) {
    if (objectPath.isEmpty()) return;
    if (scanning_) stopScan();
    busyPath_ = objectPath;
    statusText_ = QStringLiteral("Pairing...");
    emit stateChanged();

    auto msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.bluez"),
        objectPath,
        QStringLiteral("org.bluez.Device1"),
        QStringLiteral("Pair"));
    auto* w = new QDBusPendingCallWatcher(QDBusConnection::systemBus().asyncCall(msg, 15000), this);
    connect(w, &QDBusPendingCallWatcher::finished, this, [this, w, objectPath]() {
        QDBusPendingReply<> reply = *w;
        w->deleteLater();
        if (reply.isError() && !reply.error().message().contains(QStringLiteral("AlreadyExists"), Qt::CaseInsensitive)) {
            busyPath_.clear();
            statusText_ = QString("Pairing failed: %1").arg(reply.error().message().left(48));
            emit stateChanged();
            return;
        }
        // Mark Trusted immediately and connect
        setTrusted(objectPath, true);
        connectDevice(objectPath);
    });
}

void BluetoothBackend::removeDevice(const QString& objectPath) {
    if (adapterPath_.isEmpty() || objectPath.isEmpty()) return;
    busyPath_ = objectPath;
    statusText_ = QStringLiteral("Removing device...");
    emit stateChanged();

    auto msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.bluez"),
        adapterPath_,
        QStringLiteral("org.bluez.Adapter1"),
        QStringLiteral("RemoveDevice"));
    msg << QVariant::fromValue(QDBusObjectPath(objectPath));

    auto* w = new QDBusPendingCallWatcher(QDBusConnection::systemBus().asyncCall(msg, 6000), this);
    connect(w, &QDBusPendingCallWatcher::finished, this, [this, w]() {
        w->deleteLater();
        busyPath_.clear();
        statusText_.clear();
        emit stateChanged();
        fetchManagedObjects();
    });
}
