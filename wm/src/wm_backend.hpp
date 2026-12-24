#pragma once

#include <LayerShellQt/Window>
#include <QByteArray>
#include <QColor>
#include <QElapsedTimer>
#include <QFileSystemWatcher>
#include <QHash>
#include <QJsonArray>
#include <QJsonObject>
#include <QLocalServer>
#include <QLocalSocket>
#include <QObject>
#include <QQueue>
#include <QQuickWindow>
#include <QRect>
#include <QString>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>

class WmLayer : public QObject {
    Q_OBJECT
public:
    explicit WmLayer(QObject* parent = nullptr) : QObject(parent) {}

    Q_INVOKABLE void configureFullscreen(QQuickWindow* win, const QString& layer,
                                         const QString& keyboardMode, const QString& scope);
    Q_INVOKABLE void setClickThrough(QQuickWindow* win, bool clickThrough);
    Q_INVOKABLE void setInputRect(QQuickWindow* win, int x, int y, int w, int h);
    Q_INVOKABLE void clearInputMask(QQuickWindow* win);
};

class WmBackend : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool isLight READ isLight NOTIFY themeChanged)
    Q_PROPERTY(QColor accent READ accent NOTIFY themeChanged)
    Q_PROPERTY(QColor glassBg READ glassBg NOTIFY themeChanged)
    Q_PROPERTY(QColor border READ border NOTIFY themeChanged)
    Q_PROPERTY(QColor fg READ fg NOTIFY themeChanged)
    Q_PROPERTY(QColor sub READ sub NOTIFY themeChanged)
    Q_PROPERTY(QColor cardBg READ cardBg NOTIFY themeChanged)
    Q_PROPERTY(QColor cardHover READ cardHover NOTIFY themeChanged)
    Q_PROPERTY(int screenW READ screenW NOTIFY snapChanged)
    Q_PROPERTY(int screenH READ screenH NOTIFY snapChanged)
    Q_PROPERTY(bool hasSnapPair READ hasSnapPair NOTIFY snapChanged)
    Q_PROPERTY(int splitX READ splitX NOTIFY snapChanged)
    Q_PROPERTY(QVariantMap activeSnapRect READ activeSnapRect NOTIFY snapChanged)
    Q_PROPERTY(QVariantList inactiveSnapRects READ inactiveSnapRects NOTIFY snapChanged)
    Q_PROPERTY(bool layoutsOpen READ layoutsOpen WRITE setLayoutsOpen NOTIFY layoutsOpenChanged)

public:
    explicit WmBackend(QObject* parent = nullptr);

    bool isLight() const { return isLight_; }
    QColor accent() const { return accent_; }
    QColor glassBg() const { return glassBg_; }
    QColor border() const { return border_; }
    QColor fg() const { return fg_; }
    QColor sub() const { return sub_; }
    QColor cardBg() const { return cardBg_; }
    QColor cardHover() const { return cardHover_; }
    int screenW() const { return screenW_; }
    int screenH() const { return screenH_; }
    bool hasSnapPair() const { return hasSnapPair_; }
    int splitX() const { return splitX_; }
    QVariantMap activeSnapRect() const { return activeSnapRect_; }
    QVariantList inactiveSnapRects() const { return inactiveSnapRects_; }
    bool layoutsOpen() const { return layoutsOpen_; }
    void setLayoutsOpen(bool open);

    Q_INVOKABLE void handleAction(const QString& action);
    Q_INVOKABLE void applyLayoutPreset(const QString& preset);
    Q_INVOKABLE void beginDividerDrag();
    Q_INVOKABLE void dragDividerTo(int newSplitX);
    Q_INVOKABLE void endDividerDrag();

signals:
    void themeChanged();
    void snapChanged();
    void layoutsOpenChanged();

private:
    struct ViewInfo {
        int id = -1;
        int outputId = -1;
        QString appId;
        bool activated = false;
        bool minimized = false;
        bool fullscreen = false;
        int tiledEdges = 0;
        QRect geom;
    };

    struct PendingCmd {
        QJsonObject payload;
        bool isListViews = false;
    };

    void reloadTheme();
    void ensureThemeWatch();
    void startCtlServer();
    QString findWayfireSocket() const;
    void connectEventSocket();
    void connectCmdSocket();
    void sendFrame(QLocalSocket* sock, const QJsonObject& obj);
    void enqueueCommand(const QJsonObject& obj, bool expectListViews = false);
    void pumpNextCommand();
    void requestViewsRefresh();
    void processViewsList(const QJsonArray& arr);
    void updateSnapPairAndFocus();
    void updateLiveDragOverlayRects();
    void configureView(int viewId, const QRect& r, bool clearTiled = true);
    void setMinimized(int viewId, bool state);
    void focusView(int viewId);
    QRect defaultFloatingRect() const;
    QRect rectForSlot(const QString& slot, int split) const;
    QString detectSlot(const ViewInfo& v) const;
    const ViewInfo* findActiveView() const;
    void applySlotToView(const ViewInfo& v, const QString& slot, int customSplit = -1);
    void restoreFloatingView(const ViewInfo& v);

    QFileSystemWatcher themeWatcher_;
    QString themePath_;
    bool isLight_ = false;
    QColor accent_{"#73a9c6"};
    QColor glassBg_{18, 22, 30, 210};
    QColor border_{255, 255, 255, 70};
    QColor fg_{"#f1f5f9"};
    QColor sub_{226, 232, 240, 188};
    QColor cardBg_{255, 255, 255, 26};
    QColor cardHover_{115, 169, 198, 66};

    QLocalServer ctlServer_;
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
    QElapsedTimer dragThrottle_;

    int screenW_ = 1366;
    int screenH_ = 768;
    QList<ViewInfo> views_;
    QHash<int, QRect> savedFloating_;
    QHash<int, QString> viewSlot_;
    QHash<int, int> prevTiled_;
    QHash<int, qint64> suppressRestoreUntil_;

    bool hasSnapPair_ = false;
    int splitX_ = 683;
    int leftGroupIds_[2] = {-1, -1};
    int rightGroupIds_[2] = {-1, -1};
    int leftCount_ = 0;
    int rightCount_ = 0;
    bool dragging_ = false;
    bool layoutsOpen_ = false;
    QVariantMap activeSnapRect_;
    QVariantList inactiveSnapRects_;
};
