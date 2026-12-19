#pragma once
#include <QElapsedTimer>
#include <QHash>
#include <QObject>
#include <QProcess>
#include <QSet>
#include <QString>
#include <QTimer>

class WayfireIpcClient;

class ThumbnailManager : public QObject {
    Q_OBJECT
    Q_PROPERTY(int version READ version NOTIFY updated)

public:
    explicit ThumbnailManager(WayfireIpcClient* wayfire, QObject* parent = nullptr);
    ~ThumbnailManager() override;

    int version() const { return version_; }
    Q_INVOKABLE int revisionFor(int viewId) const { return revisions_.value(viewId, 0); }
    Q_INVOKABLE QString pathFor(int viewId) const;
    Q_INVOKABLE void captureActiveNow();

signals:
    void updated();

private:
    void onViewsChanged();
    void pruneClosedViews();

    WayfireIpcClient* wayfire_;
    QString thumbDir_;
    QProcess proc_;
    QTimer periodicTimer_;
    int capturingId_ = -1;
    QString capturingTmpPath_;
    QHash<int, int> revisions_;
    QHash<int, qint64> lastCaptureMs_;
    QElapsedTimer clock_;
    int version_ = 0;
};
