#pragma once
#include <QObject>
#include <QString>
#include <QVariantList>
#include <pulse/pulseaudio.h>

class AudioBackend : public QObject {
    Q_OBJECT
    Q_PROPERTY(int volume READ volume NOTIFY changed)
    Q_PROPERTY(bool muted READ muted NOTIFY changed)
    Q_PROPERTY(QVariantList sinks READ sinks NOTIFY changed)

public:
    explicit AudioBackend(QObject* parent = nullptr);
    ~AudioBackend() override;

    int volume() const { return volume_; }
    bool muted() const { return muted_; }
    QVariantList sinks() const { return sinks_; }

    Q_INVOKABLE void setVolume(int percent);
    Q_INVOKABLE void adjustVolume(int deltaPercent);
    Q_INVOKABLE void toggleMute();
    Q_INVOKABLE void setDefaultSink(const QString& sinkName);

signals:
    void changed();

private:
    static void contextStateCb(pa_context* c, void* userdata);
    static void subscribeCb(pa_context* c, pa_subscription_event_type_t t, uint32_t idx, void* userdata);
    static void serverInfoCb(pa_context* c, const pa_server_info* info, void* userdata);
    static void sinkInfoCb(pa_context* c, const pa_sink_info* info, int eol, void* userdata);

    void requestRefreshLocked();
    void applySnapshot(const QString& defaultName, int vol, bool muted, uint8_t channels, const QVariantList& sinks);

    pa_threaded_mainloop* ml_ = nullptr;
    pa_context* ctx_ = nullptr;

    QString defaultSinkName_;
    uint8_t defaultChannels_ = 2;
    int volume_ = 50;
    bool muted_ = false;
    QVariantList sinks_;
    QVariantList stagingSinks_;
    QString stagingDefault_;
    int stagingVol_ = 50;
    bool stagingMuted_ = false;
    uint8_t stagingChannels_ = 2;
};
