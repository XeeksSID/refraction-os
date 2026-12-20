#pragma once
#include <QObject>
#include <QString>
#include <QStringList>
#include <QTimer>
#include <QVariantMap>

class SystemTelemetry : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString clockText READ clockText NOTIFY clockChanged)
    Q_PROPERTY(QString dateText READ dateText NOTIFY clockChanged)
    Q_PROPERTY(int batteryPercent READ batteryPercent NOTIFY telemetryChanged)
    Q_PROPERTY(bool batteryCharging READ batteryCharging NOTIFY telemetryChanged)
    Q_PROPERTY(bool hasBattery READ hasBattery NOTIFY telemetryChanged)
    Q_PROPERTY(bool wifiConnected READ wifiConnected NOTIFY telemetryChanged)
    Q_PROPERTY(QString wifiSsid READ wifiSsid NOTIFY telemetryChanged)
    Q_PROPERTY(QString mediaTitle READ mediaTitle NOTIFY telemetryChanged)
    Q_PROPERTY(bool mediaPlaying READ mediaPlaying NOTIFY telemetryChanged)
    Q_PROPERTY(bool caffeine READ caffeine NOTIFY telemetryChanged)

public:
    explicit SystemTelemetry(QObject* parent = nullptr);

    QString clockText() const { return clockText_; }
    QString dateText() const { return dateText_; }
    int batteryPercent() const { return batteryPercent_; }
    bool batteryCharging() const { return batteryCharging_; }
    bool hasBattery() const { return hasBattery_; }
    bool wifiConnected() const { return wifiConnected_; }
    QString wifiSsid() const { return wifiSsid_; }
    QString mediaTitle() const { return mediaTitle_; }
    bool mediaPlaying() const { return mediaPlaying_; }
    bool caffeine() const { return caffeine_; }

    Q_INVOKABLE void toggleCaffeine();
    Q_INVOKABLE void mediaPlayPause();
    Q_INVOKABLE void mediaNext();
    Q_INVOKABLE void suspendSystem();
    Q_INVOKABLE void launchDetached(const QString& program, const QStringList& args = {});

signals:
    void clockChanged();
    void telemetryChanged();

private slots:
    void onNmPropsChanged(const QString& iface, const QVariantMap& changed, const QStringList& invalidated);
    void onMprisPropsChanged(const QString& iface, const QVariantMap& changed, const QStringList& invalidated);
    void onDbusNameOwnerChanged(const QString& name, const QString& oldOwner, const QString& newOwner);

private:
    void discoverBattery();
    void updateClock();
    void pollHardware();
    void pollBattery();
    void pollWifiAsync();
    void pollMprisAsync();
    void sendNotification(const QString& title, const QString& body, int urgency = 1);

    QTimer clockTimer_;
    QTimer pollTimer_;
    QTimer mprisDebounce_;

    QString batteryBasePath_;
    QString clockText_;
    QString dateText_;
    int batteryPercent_ = 100;
    bool batteryCharging_ = false;
    bool hasBattery_ = false;
    bool warned20_ = false;
    bool warned10_ = false;
    bool suspended5_ = false;

    bool wifiConnected_ = false;
    QString wifiSsid_;

    QString mprisService_;
    QString mediaTitle_;
    bool mediaPlaying_ = false;
    bool caffeine_ = false;

    quint64 mprisGen_ = 0;
    int mprisPending_ = 0;
    QString mprisCandSvc_;
    QString mprisCandTitle_;
    bool mprisCandPlaying_ = false;
};
