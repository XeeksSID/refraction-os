#pragma once
#include <QObject>
#include <QString>
#include <QStringList>
#include <QTimer>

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

private:
    void updateClock();
    void pollHardware();
    void pollBattery();
    void pollWifiDBus();
    void pollMprisDBus();
    void sendNotification(const QString& title, const QString& body, int urgency = 1);

    QTimer clockTimer_;
    QTimer pollTimer_;

    QString clockText_;
    QString dateText_;
    int batteryPercent_ = 100;
    bool batteryCharging_ = false;
    bool hasBattery_ = false;
    bool warned20_ = false;
    bool warned10_ = false;

    bool wifiConnected_ = false;
    QString wifiSsid_;

    QString mprisService_;
    QString mediaTitle_;
    bool mediaPlaying_ = false;
    bool caffeine_ = false;
};
