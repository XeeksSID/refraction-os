#pragma once
#include <QElapsedTimer>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <atomic>
#include <vector>

class WayfireIpcClient;

class LauncherBackend : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString displayName READ displayName CONSTANT)
    Q_PROPERTY(int fileIndexVersion READ fileIndexVersion NOTIFY fileIndexChanged)

public:
    explicit LauncherBackend(WayfireIpcClient* wayfire, QObject* parent = nullptr);

    QString displayName() const { return displayName_; }
    int fileIndexVersion() const { return fileIndexVersion_; }

    Q_INVOKABLE QVariantList searchStartApps(const QString& query);
    Q_INVOKABLE QVariantList searchSpotlight(const QString& query);
    Q_INVOKABLE void executeItem(const QVariantMap& item);
    Q_INVOKABLE void copyToClipboard(const QString& text);
    Q_INVOKABLE void triggerLock();
    Q_INVOKABLE void triggerRestart();
    Q_INVOKABLE void triggerShutdown();
    Q_INVOKABLE void refreshAppsIfStale();

signals:
    void fileIndexChanged();
    void toastRequested(const QString& title, const QString& body);

private:
    struct AppEntry {
        QString key;
        QString name;
        QString icon;
        bool isSvg = false;
        QString program;
        QStringList args;
        QString focusKey;
        QString keywords;
        bool featured = false;
    };

    struct FileEntry {
        QString name;
        QString nameLower;
        QString path;
        QString relDir;
    };

    void loadDesktopApps();
    void ensureFileIndexAsync();
    bool tryFocusExisting(const QString& focusKey) const;
    static QStringList splitExec(const QString& execRaw);
    static bool evaluateMath(const QString& expr, QString& outFormatted);

    WayfireIpcClient* wayfire_;
    QString displayName_;
    std::vector<AppEntry> apps_;
    QElapsedTimer appCacheTimer_;

    std::vector<FileEntry> fileIndex_;
    QElapsedTimer fileIndexTimer_;
    std::atomic<bool> fileIndexBuilding_{false};
    int fileIndexVersion_ = 0;
};
