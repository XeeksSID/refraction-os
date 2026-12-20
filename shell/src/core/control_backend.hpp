#pragma once
#include <QObject>
#include <QString>
#include <QStringList>
#include <QTimer>
#include <QVariantMap>

class ControlBackend : public QObject {
    Q_OBJECT
    Q_PROPERTY(int brightness READ brightness NOTIFY changed)
    Q_PROPERTY(bool hasBrightness READ hasBrightness NOTIFY changed)
    Q_PROPERTY(bool wifiEnabled READ wifiEnabled NOTIFY changed)
    Q_PROPERTY(bool bluetoothEnabled READ bluetoothEnabled NOTIFY changed)
    Q_PROPERTY(bool hasBluetooth READ hasBluetooth NOTIFY changed)
    Q_PROPERTY(bool nightLight READ nightLight NOTIFY changed)
    Q_PROPERTY(bool dnd READ dnd NOTIFY changed)

public:
    explicit ControlBackend(QObject* parent = nullptr);

    int brightness() const { return brightness_; }
    bool hasBrightness() const { return !backlightDir_.isEmpty(); }
    bool wifiEnabled() const { return wifiEnabled_; }
    bool bluetoothEnabled() const { return bluetoothEnabled_; }
    bool hasBluetooth() const { return !btAdapterPath_.isEmpty(); }
    bool nightLight() const { return nightLight_; }
    bool dnd() const { return dnd_; }

    Q_INVOKABLE void refresh();
    Q_INVOKABLE void setBrightness(int percent);
    Q_INVOKABLE void adjustBrightness(int deltaPercent);
    Q_INVOKABLE void toggleWifi();
    Q_INVOKABLE void toggleBluetooth();
    Q_INVOKABLE void toggleNightLight();
    Q_INVOKABLE void toggleDnd();
    Q_INVOKABLE void toggleAppearance();

signals:
    void changed();
    void brightnessOsd(int percent);
    void appearanceChanged();

private slots:
    void onNmPropsChanged(const QString& iface, const QVariantMap& changed, const QStringList& invalidated);
    void onBtPropsChanged(const QString& iface, const QVariantMap& changed, const QStringList& invalidated);

private:
    void discoverHardware();
    void pollStates();
    bool readBrightness();
    void readThemeNightLight();
    void saveThemeNightLight(bool enabled);
    void syncGtkAndWayfireTheme(bool toLight);

    QTimer pollTimer_;
    QString backlightDir_;
    int maxBrightness_ = 100;
    int brightness_ = 75;

    QString btAdapterPath_;
    bool wifiEnabled_ = true;
    bool bluetoothEnabled_ = false;
    bool nightLight_ = false;
    int nightTemp_ = 4200;
    bool dnd_ = false;
};
