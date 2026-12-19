#pragma once
#include <QDBusAbstractAdaptor>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>

class ControlBackend;
class NotificationServer;

class NotificationAdaptor : public QDBusAbstractAdaptor {
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.freedesktop.Notifications")

public:
    explicit NotificationAdaptor(NotificationServer* parent);

public slots:
    uint Notify(const QString& appName,
                uint replacesId,
                const QString& appIcon,
                const QString& summary,
                const QString& body,
                const QStringList& actions,
                const QVariantMap& hints,
                int expireTimeout);
    void CloseNotification(uint id);
    QStringList GetCapabilities();
    QString GetServerInformation(QString& vendor, QString& version, QString& specVersion);

signals:
    void NotificationClosed(uint id, uint reason);
    void ActionInvoked(uint id, const QString& actionKey);

private:
    NotificationServer* server_;
};

class NotificationServer : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList items READ items NOTIFY itemsChanged)
    Q_PROPERTY(int count READ count NOTIFY itemsChanged)
    Q_PROPERTY(bool toastVisible READ toastVisible NOTIFY toastChanged)
    Q_PROPERTY(QString toastApp READ toastApp NOTIFY toastChanged)
    Q_PROPERTY(QString toastSummary READ toastSummary NOTIFY toastChanged)
    Q_PROPERTY(QString toastBody READ toastBody NOTIFY toastChanged)

public:
    explicit NotificationServer(ControlBackend* control, QObject* parent = nullptr);

    QVariantList items() const { return items_; }
    int count() const { return static_cast<int>(items_.size()); }
    bool toastVisible() const { return toastVisible_; }
    QString toastApp() const { return toastApp_; }
    QString toastSummary() const { return toastSummary_; }
    QString toastBody() const { return toastBody_; }

    uint handleNotify(const QString& appName, uint replacesId, const QString& summary, const QString& body, int expireTimeout);
    void handleClose(uint id);

    Q_INVOKABLE void dismiss(int id);
    Q_INVOKABLE void clearAll();
    Q_INVOKABLE void hideToast();

signals:
    void itemsChanged();
    void toastChanged();

private:
    ControlBackend* control_;
    NotificationAdaptor* adaptor_;
    QVariantList items_;
    uint nextId_ = 1;

    QTimer toastTimer_;
    bool toastVisible_ = false;
    QString toastApp_;
    QString toastSummary_;
    QString toastBody_;
};
