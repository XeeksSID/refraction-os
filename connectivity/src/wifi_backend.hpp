#pragma once
#include <QHash>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>

class WifiBackend : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool wifiEnabled READ wifiEnabled NOTIFY stateChanged)
    Q_PROPERTY(bool scanning READ scanning NOTIFY stateChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY stateChanged)
    Q_PROPERTY(QString statusText READ statusText NOTIFY stateChanged)
    Q_PROPERTY(QVariantList networks READ networks NOTIFY networksChanged)
    Q_PROPERTY(QVariantList savedNetworks READ savedNetworks NOTIFY networksChanged)
    Q_PROPERTY(QVariantMap activeProps READ activeProps NOTIFY propsChanged)
    Q_PROPERTY(QString revealedPassword READ revealedPassword NOTIFY passwordChanged)

public:
    explicit WifiBackend(QObject* parent = nullptr);

    bool wifiEnabled() const { return wifiEnabled_; }
    bool scanning() const { return scanning_; }
    bool busy() const { return busy_; }
    QString statusText() const { return statusText_; }
    QVariantList networks() const { return networks_; }
    QVariantList savedNetworks() const { return savedNetworks_; }
    QVariantMap activeProps() const { return activeProps_; }
    QString revealedPassword() const { return revealedPassword_; }

    Q_INVOKABLE void refresh(bool rescan = true);
    Q_INVOKABLE void setWifiEnabled(bool enabled);
    Q_INVOKABLE void connectNetwork(const QString& ssid, const QString& password,
                                    bool autoconnect, bool isSaved, const QString& conName);
    Q_INVOKABLE void connectHidden(const QString& ssid, const QString& password, bool autoconnect);
    Q_INVOKABLE void disconnectActive();
    Q_INVOKABLE void forgetNetwork(const QString& conName);
    Q_INVOKABLE void loadActiveProperties(const QString& conName);
    Q_INVOKABLE void setAutoconnect(const QString& conName, bool enabled);
    Q_INVOKABLE void setMetered(const QString& conName, bool enabled);
    Q_INVOKABLE void setRandomMac(const QString& conName, bool enabled);
    Q_INVOKABLE void revealPassword(const QString& conName);
    Q_INVOKABLE void clearRevealedPassword();
    Q_INVOKABLE void copyText(const QString& text);

signals:
    void stateChanged();
    void networksChanged();
    void propsChanged();
    void passwordChanged();

private slots:
    void onNmPropsChanged(const QString& iface, const QVariantMap& changed, const QStringList& invalidated);

private:
    struct SavedProfile {
        QString name;
        QString uuid;
        bool autoconnect = true;
    };

    static QStringList splitNmcli(const QString& line);
    static QString bandFromFreq(const QString& freqStr);
    void queryRadioStateAsync();
    void detectWifiDeviceAndScan(bool rescan);
    void fetchSavedAndScan(bool rescan);
    void runWifiList(bool rescan);
    void parseWifiList(const QString& raw);

    bool wifiEnabled_ = true;
    bool scanning_ = false;
    bool busy_ = false;
    QString statusText_;
    QString wifiDevice_;
    QString activeConName_;
    QHash<QString, SavedProfile> savedMap_;
    QVariantList networks_;
    QVariantList savedNetworks_;
    QVariantMap activeProps_;
    QString revealedPassword_;
};
