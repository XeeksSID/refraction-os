#include "core/notification_server.hpp"
#include "core/control_backend.hpp"
#include <QDBusConnection>
#include <QDateTime>
#include <algorithm>

NotificationAdaptor::NotificationAdaptor(NotificationServer* parent)
    : QDBusAbstractAdaptor(parent), server_(parent) {}

uint NotificationAdaptor::Notify(const QString& appName,
                                 uint replacesId,
                                 const QString&,
                                 const QString& summary,
                                 const QString& body,
                                 const QStringList&,
                                 const QVariantMap&,
                                 int expireTimeout) {
    return server_->handleNotify(appName, replacesId, summary, body, expireTimeout);
}

void NotificationAdaptor::CloseNotification(uint id) {
    server_->handleClose(id);
    emit NotificationClosed(id, 3);
}

QStringList NotificationAdaptor::GetCapabilities() {
    return {QStringLiteral("body"), QStringLiteral("persistence")};
}

QString NotificationAdaptor::GetServerInformation(QString& vendor, QString& version, QString& specVersion) {
    vendor = QStringLiteral("Refraction OS");
    version = QStringLiteral("2.9.5");
    specVersion = QStringLiteral("1.2");
    return QStringLiteral("refraction-shell");
}

NotificationServer::NotificationServer(ControlBackend* control, QObject* parent)
    : QObject(parent), control_(control) {
    adaptor_ = new NotificationAdaptor(this);

    toastTimer_.setSingleShot(true);
    connect(&toastTimer_, &QTimer::timeout, this, &NotificationServer::hideToast);

    auto bus = QDBusConnection::sessionBus();
    bus.registerObject(QStringLiteral("/org/freedesktop/Notifications"), this);
    bus.registerService(QStringLiteral("org.freedesktop.Notifications"));
}

uint NotificationServer::handleNotify(const QString& appName,
                                      uint replacesId,
                                      const QString& summary,
                                      const QString& body,
                                      int expireTimeout) {
    const uint id = (replacesId > 0) ? replacesId : nextId_++;
    const QString cleanApp = appName.trimmed().isEmpty() ? QStringLiteral("System") : appName.trimmed();
    const QString cleanSummary = summary.trimmed();
    const QString cleanBody = body.trimmed();

    for (int i = 0; i < items_.size(); ++i) {
        if (static_cast<uint>(items_[i].toMap().value(QStringLiteral("id"), 0).toInt()) == id) {
            items_.removeAt(i);
            break;
        }
    }

    items_.prepend(QVariantMap{
        {"id", static_cast<int>(id)},
        {"app", cleanApp},
        {"summary", cleanSummary.isEmpty() ? cleanApp : cleanSummary},
        {"body", cleanBody},
        {"time", QDateTime::currentDateTime().toString(QStringLiteral("HH:mm"))}
    });
    while (items_.size() > 25) items_.removeLast();
    emit itemsChanged();

    if (!control_ || !control_->dnd()) {
        toastApp_ = cleanApp;
        toastSummary_ = cleanSummary.isEmpty() ? cleanApp : cleanSummary;
        toastBody_ = cleanBody;
        toastVisible_ = true;
        emit toastChanged();

        const int dur = (expireTimeout > 800 && expireTimeout <= 10000) ? expireTimeout : 3800;
        toastTimer_.start(dur);
    }
    return id;
}

void NotificationServer::handleClose(uint id) {
    dismiss(static_cast<int>(id));
}

void NotificationServer::dismiss(int id) {
    for (int i = 0; i < items_.size(); ++i) {
        if (items_[i].toMap().value(QStringLiteral("id"), -1).toInt() == id) {
            items_.removeAt(i);
            emit itemsChanged();
            return;
        }
    }
}

void NotificationServer::clearAll() {
    if (items_.isEmpty()) return;
    items_.clear();
    emit itemsChanged();
}

void NotificationServer::hideToast() {
    if (!toastVisible_) return;
    toastVisible_ = false;
    toastTimer_.stop();
    emit toastChanged();
}
