#pragma once
#include <QHash>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <vector>

class WayfireIpcClient;

class AppRegistry : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList dockItems READ dockItems NOTIFY dockItemsChanged)

public:
    explicit AppRegistry(WayfireIpcClient* wayfire, QObject* parent = nullptr);

    QVariantList dockItems() const { return dockItems_; }

    Q_INVOKABLE void activateItem(const QString& key);
    Q_INVOKABLE void launchNewWindow(const QString& key);
    Q_INVOKABLE void toggleMinimizeItem(const QString& key);
    Q_INVOKABLE void closeAllItem(const QString& key);
    Q_INVOKABLE void togglePin(const QString& key);
    Q_INVOKABLE void createDesktopFolder();
    Q_INVOKABLE QString encodeIcon(const QString& iconRef) const;

signals:
    void dockItemsChanged();

private:
    struct PinnedApp {
        QString key;
        QString name;
        QString program;
        QStringList args;
        QString icon;
        bool isStart = false;
    };

    struct DesktopMeta {
        QString name;
        QString icon;
        QString program;
        QStringList args;
    };

    void initBuiltinCatalog();
    void loadPinnedOrder();
    void savePinnedOrder() const;
    void indexDesktopFiles();
    void rebuildDockItems();
    QString matchKnownKey(const QString& appId, const QString& title) const;
    QString resolveIconRef(const QString& explicitIcon, const QString& appKey) const;
    QVariantMap findDockItem(const QString& key) const;
    static QStringList splitExecCommand(const QString& execRaw);

    WayfireIpcClient* wayfire_;
    QString dockConfigPath_;
    QHash<QString, PinnedApp> catalog_;
    QStringList pinnedKeys_;
    QHash<QString, DesktopMeta> desktopMeta_;
    QHash<QString, QString> builtinIcons_;
    QVariantList dockItems_;
};
