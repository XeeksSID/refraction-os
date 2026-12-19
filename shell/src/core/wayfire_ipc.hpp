#pragma once
#include <QByteArray>
#include <QJsonObject>
#include <QLocalSocket>
#include <QObject>
#include <QQueue>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>
#include <vector>

class WayfireIpcClient : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool dockBlocked READ dockBlocked NOTIFY stateChanged)
    Q_PROPERTY(bool topBlocked READ topBlocked NOTIFY stateChanged)
    Q_PROPERTY(QVariantList views READ views NOTIFY viewsChanged)
    Q_PROPERTY(QVariantMap activeWindow READ activeWindow NOTIFY viewsChanged)

public:
    explicit WayfireIpcClient(QObject* parent = nullptr);

    bool dockBlocked() const { return dockBlocked_; }
    bool topBlocked() const { return topBlocked_; }
    QVariantList views() const { return views_; }
    QVariantMap activeWindow() const { return activeWindow_; }
    bool aeroPeeking() const { return aeroActive_; }

    Q_INVOKABLE void focusView(int viewId);
    Q_INVOKABLE void setMinimized(int viewId, bool minimized);
    Q_INVOKABLE void toggleMaximizeView(int viewId);
    Q_INVOKABLE void closeView(int viewId);
    Q_INVOKABLE void beginAeroPeek(int viewId);
    Q_INVOKABLE void endAeroPeek(bool commit);
    Q_INVOKABLE void startDesktopPeek();
    Q_INVOKABLE void endDesktopPeek();
    Q_INVOKABLE void toggleShowDesktop();

signals:
    void stateChanged();
    void viewsChanged();

private:
    QString findSocketPath() const;
    void connectEventSocket();
    void connectCmdSocket();
    void sendFrame(QLocalSocket* sock, const QJsonObject& obj);
    void enqueueCommand(const QJsonObject& obj, bool expectListViews = false);
    void pumpNextCommand();
    void requestViewsRefresh();
    void processViewsList(const QJsonArray& arr);
    void restoreWindowsZOrder(const std::vector<int>& ids, int activeId);

    struct PendingCmd {
        QJsonObject payload;
        bool isListViews = false;
    };

    QLocalSocket eventSock_;
    QLocalSocket cmdSock_;
    QByteArray eventBuf_;
    QByteArray cmdBuf_;
    QQueue<PendingCmd> cmdQueue_;
    bool cmdInFlight_ = false;
    bool currentCmdIsListViews_ = false;
    bool listViewsQueued_ = false;

    QTimer reconnectTimer_;
    QTimer coalesceTimer_;
    QTimer cmdWatchdog_;
    QTimer fallbackSyncTimer_;

    bool dockBlocked_ = false;
    bool topBlocked_ = false;
    QVariantList views_;
    QVariantMap activeWindow_;

    // Windows 10 Aero Peek snapshot state
    bool aeroActive_ = false;
    int aeroTargetVid_ = -1;
    bool aeroTargetWasMin_ = false;
    int aeroPrevActiveVid_ = -1;
    std::vector<int> aeroHiddenVids_;

    std::vector<int> peekVids_;
    int peekActiveVid_ = -1;
    std::vector<int> lockedVids_;
    int lockedActiveVid_ = -1;
};
