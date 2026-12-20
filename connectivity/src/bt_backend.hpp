#pragma once
#include <QDBusMetaType>
#include <QDBusObjectPath>
#include <QMap>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>

using BtInterfaceMap = QMap<QString, QVariantMap>;
using BtManagedObjectMap = QMap<QDBusObjectPath, BtInterfaceMap>;
Q_DECLARE_METATYPE(BtInterfaceMap)
Q_DECLARE_METATYPE(BtManagedObjectMap)

class BtPairingAgent : public QObject {
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.bluez.Agent1")

public:
    explicit BtPairingAgent(QObject* parent = nullptr) : QObject(parent) {}

public slots:
    void Release() {}
    QString RequestPinCode(const QDBusObjectPath&) { return QStringLiteral("0000"); }
    void DisplayPinCode(const QDBusObjectPath&, const QString&) {}
    quint32 RequestPasskey(const QDBusObjectPath&) { return 0; }
    void DisplayPasskey(const QDBusObjectPath&, quint32, quint16) {}
    void RequestConfirmation(const QDBusObjectPath&, quint32) {}
    void RequestAuthorization(const QDBusObjectPath&) {}
    void AuthorizeService(const QDBusObjectPath&, const QString&) {}
    void Cancel() {}
};

class BluetoothBackend : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool hasAdapter READ hasAdapter NOTIFY stateChanged)
    Q_PROPERTY(bool powered READ powered NOTIFY stateChanged)
    Q_PROPERTY(bool scanning READ scanning NOTIFY stateChanged)
    Q_PROPERTY(QString busyPath READ busyPath NOTIFY stateChanged)
    Q_PROPERTY(QString statusText READ statusText NOTIFY stateChanged)
    Q_PROPERTY(QVariantList pairedDevices READ pairedDevices NOTIFY devicesChanged)
    Q_PROPERTY(QVariantList availableDevices READ availableDevices NOTIFY devicesChanged)

public:
    explicit BluetoothBackend(QObject* parent = nullptr);
    ~BluetoothBackend() override;

    bool hasAdapter() const { return !adapterPath_.isEmpty(); }
    bool powered() const { return powered_; }
    bool scanning() const { return scanning_; }
    QString busyPath() const { return busyPath_; }
    QString statusText() const { return statusText_; }
    QVariantList pairedDevices() const { return pairedDevices_; }
    QVariantList availableDevices() const { return availableDevices_; }

    Q_INVOKABLE void refresh();
    Q_INVOKABLE void setPowered(bool on);
    Q_INVOKABLE void startScan();
    Q_INVOKABLE void stopScan();
    Q_INVOKABLE void connectDevice(const QString& objectPath);
    Q_INVOKABLE void disconnectDevice(const QString& objectPath);
    Q_INVOKABLE void pairAndConnect(const QString& objectPath);
    Q_INVOKABLE void removeDevice(const QString& objectPath);
    Q_INVOKABLE void setTrusted(const QString& objectPath, bool trusted);

signals:
    void stateChanged();
    void devicesChanged();

private slots:
    void onBluezPropsChanged(const QString& iface, const QVariantMap& changed, const QStringList& invalidated);
    void onInterfacesChanged();

private:
    static QString iconForBluezDevice(const QString& bluezIcon, const QString& name);
    static QString categoryLabel(const QString& iconType);
    static bool looksLikeRawMac(const QString& name);
    void registerAgent();
    void unregisterAgent();
    void fetchManagedObjects();

    BtPairingAgent agent_;
    bool agentRegistered_ = false;
    QTimer refreshDebounce_;
    QTimer scanStopTimer_;

    QString adapterPath_;
    bool powered_ = false;
    bool scanning_ = false;
    QString busyPath_;
    QString statusText_;
    QVariantList pairedDevices_;
    QVariantList availableDevices_;
};
