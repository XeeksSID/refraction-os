#include "core/audio_backend.hpp"
#include <QMetaObject>
#include <QVariantMap>
#include <algorithm>
#include <cmath>

AudioBackend::AudioBackend(QObject* parent) : QObject(parent) {
    ml_ = pa_threaded_mainloop_new();
    if (!ml_) return;
    pa_mainloop_api* api = pa_threaded_mainloop_get_api(ml_);
    ctx_ = pa_context_new(api, "refraction-shell");
    if (!ctx_) return;

    pa_context_set_state_callback(ctx_, &AudioBackend::contextStateCb, this);
    pa_threaded_mainloop_lock(ml_);
    if (pa_context_connect(ctx_, nullptr, PA_CONTEXT_NOFLAGS, nullptr) >= 0) {
        pa_threaded_mainloop_start(ml_);
    }
    pa_threaded_mainloop_unlock(ml_);
}

AudioBackend::~AudioBackend() {
    if (ml_) {
        pa_threaded_mainloop_lock(ml_);
        if (ctx_) {
            pa_context_set_state_callback(ctx_, nullptr, nullptr);
            pa_context_set_subscribe_callback(ctx_, nullptr, nullptr);
            pa_context_disconnect(ctx_);
            pa_context_unref(ctx_);
            ctx_ = nullptr;
        }
        pa_threaded_mainloop_unlock(ml_);
        pa_threaded_mainloop_stop(ml_);
        pa_threaded_mainloop_free(ml_);
        ml_ = nullptr;
    }
}

void AudioBackend::contextStateCb(pa_context* c, void* userdata) {
    auto* self = static_cast<AudioBackend*>(userdata);
    if (pa_context_get_state(c) == PA_CONTEXT_READY) {
        pa_context_set_subscribe_callback(c, &AudioBackend::subscribeCb, self);
        pa_operation* sub = pa_context_subscribe(
            c,
            static_cast<pa_subscription_mask_t>(PA_SUBSCRIPTION_MASK_SINK | PA_SUBSCRIPTION_MASK_SERVER),
            nullptr, nullptr);
        if (sub) pa_operation_unref(sub);
        self->requestRefreshLocked();
    }
}

void AudioBackend::subscribeCb(pa_context*, pa_subscription_event_type_t, uint32_t, void* userdata) {
    auto* self = static_cast<AudioBackend*>(userdata);
    self->requestRefreshLocked();
}

void AudioBackend::requestRefreshLocked() {
    if (!ctx_ || pa_context_get_state(ctx_) != PA_CONTEXT_READY) return;
    pa_operation* op = pa_context_get_server_info(ctx_, &AudioBackend::serverInfoCb, this);
    if (op) pa_operation_unref(op);
}

void AudioBackend::serverInfoCb(pa_context* c, const pa_server_info* info, void* userdata) {
    auto* self = static_cast<AudioBackend*>(userdata);
    if (!info) return;
    self->stagingDefault_ = info->default_sink_name ? QString::fromUtf8(info->default_sink_name) : QString();
    self->stagingSinks_.clear();
    pa_operation* op = pa_context_get_sink_info_list(c, &AudioBackend::sinkInfoCb, self);
    if (op) pa_operation_unref(op);
}

void AudioBackend::sinkInfoCb(pa_context*, const pa_sink_info* info, int eol, void* userdata) {
    auto* self = static_cast<AudioBackend*>(userdata);
    if (eol > 0) {
        const QString defName = self->stagingDefault_;
        const int vol = self->stagingVol_;
        const bool mut = self->stagingMuted_;
        const uint8_t ch = self->stagingChannels_;
        const QVariantList list = self->stagingSinks_;
        QMetaObject::invokeMethod(self, [self, defName, vol, mut, ch, list]() {
            self->applySnapshot(defName, vol, mut, ch, list);
        }, Qt::QueuedConnection);
        return;
    }
    if (!info) return;

    const QString name = QString::fromUtf8(info->name ? info->name : "");
    const QString desc = QString::fromUtf8(info->description ? info->description : name.toUtf8().constData());
    const bool isActive = (name == self->stagingDefault_);

    QVariantMap m;
    m["name"] = name;
    m["description"] = desc;
    m["active"] = isActive;
    self->stagingSinks_.push_back(m);

    if (isActive) {
        const pa_volume_t avg = pa_cvolume_avg(&info->volume);
        self->stagingVol_ = std::clamp(static_cast<int>(std::lround(static_cast<double>(avg) * 100.0 / PA_VOLUME_NORM)), 0, 100);
        self->stagingMuted_ = (info->mute != 0);
        self->stagingChannels_ = info->channel_map.channels > 0 ? info->channel_map.channels : 2;
    }
}

void AudioBackend::applySnapshot(const QString& defaultName, int vol, bool muted, uint8_t channels, const QVariantList& sinks) {
    defaultSinkName_ = defaultName;
    defaultChannels_ = channels;
    volume_ = vol;
    muted_ = muted;
    sinks_ = sinks;
    emit changed();
}

void AudioBackend::setVolume(int percent) {
    if (!ml_ || !ctx_ || defaultSinkName_.isEmpty()) return;
    const int clamped = std::clamp(percent, 0, 100);
    const pa_volume_t paVol = static_cast<pa_volume_t>(std::lround(static_cast<double>(clamped) * PA_VOLUME_NORM / 100.0));
    pa_cvolume cv;
    pa_cvolume_set(&cv, defaultChannels_, paVol);

    const QByteArray sinkUtf8 = defaultSinkName_.toUtf8();
    pa_threaded_mainloop_lock(ml_);
    if (pa_context_get_state(ctx_) == PA_CONTEXT_READY) {
        if (muted_ && clamped > 0) {
            if (auto* op = pa_context_set_sink_mute_by_name(ctx_, sinkUtf8.constData(), 0, nullptr, nullptr))
                pa_operation_unref(op);
        }
        if (auto* op = pa_context_set_sink_volume_by_name(ctx_, sinkUtf8.constData(), &cv, nullptr, nullptr))
            pa_operation_unref(op);
    }
    pa_threaded_mainloop_unlock(ml_);
}

void AudioBackend::adjustVolume(int deltaPercent) {
    setVolume(volume_ + deltaPercent);
}

void AudioBackend::toggleMute() {
    if (!ml_ || !ctx_ || defaultSinkName_.isEmpty()) return;
    const QByteArray sinkUtf8 = defaultSinkName_.toUtf8();
    pa_threaded_mainloop_lock(ml_);
    if (pa_context_get_state(ctx_) == PA_CONTEXT_READY) {
        if (auto* op = pa_context_set_sink_mute_by_name(ctx_, sinkUtf8.constData(), muted_ ? 0 : 1, nullptr, nullptr))
            pa_operation_unref(op);
    }
    pa_threaded_mainloop_unlock(ml_);
}

void AudioBackend::setDefaultSink(const QString& sinkName) {
    if (!ml_ || !ctx_ || sinkName.isEmpty()) return;
    const QByteArray utf8 = sinkName.toUtf8();
    pa_threaded_mainloop_lock(ml_);
    if (pa_context_get_state(ctx_) == PA_CONTEXT_READY) {
        if (auto* op = pa_context_set_default_sink(ctx_, utf8.constData(), nullptr, nullptr))
            pa_operation_unref(op);
    }
    pa_threaded_mainloop_unlock(ml_);
}
