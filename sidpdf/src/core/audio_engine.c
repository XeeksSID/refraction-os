#include "audio_engine.h"
#include <mpg123.h>
#include <pthread.h>
#include <pulse/error.h>
#include <pulse/simple.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct SidAudioEngine {
    char *path;
    pthread_t thread;
    pthread_mutex_t mu;
    pthread_cond_t cv;
    int playing;
    int stop;
    int started;
};

static void *audio_thread_fn(void *arg) {
    SidAudioEngine *eng = (SidAudioEngine *)arg;
    mpg123_handle *mh = NULL;
    pa_simple *pa = NULL;
    unsigned char buf[4096];

    if (mpg123_init() != MPG123_OK) return NULL;
    int err = 0;
    mh = mpg123_new(NULL, &err);
    if (!mh) return NULL;

    if (mpg123_open(mh, eng->path) != MPG123_OK) {
        mpg123_delete(mh);
        return NULL;
    }

    long rate = 44100;
    int channels = 2;
    int encoding = MPG123_ENC_SIGNED_16;
    mpg123_getformat(mh, &rate, &channels, &encoding);
    mpg123_format_none(mh);
    mpg123_format(mh, rate, channels, MPG123_ENC_SIGNED_16);

    pa_sample_spec ss;
    ss.format = PA_SAMPLE_S16LE;
    ss.rate = (uint32_t)(rate > 0 ? rate : 44100);
    ss.channels = (uint8_t)(channels > 0 ? channels : 2);

    for (;;) {
        pthread_mutex_lock(&eng->mu);
        while (!eng->playing && !eng->stop) {
            if (pa) {
                pa_simple_flush(pa, NULL);
                pa_simple_free(pa);
                pa = NULL;
            }
            pthread_cond_wait(&eng->cv, &eng->mu);
        }
        int should_stop = eng->stop;
        pthread_mutex_unlock(&eng->mu);
        if (should_stop) break;

        if (!pa) {
            int pa_err = 0;
            pa = pa_simple_new(NULL, "SidPDF", PA_STREAM_PLAYBACK, NULL,
                               "Binaural Study Audio", &ss, NULL, NULL, &pa_err);
            if (!pa) {
                pthread_mutex_lock(&eng->mu);
                eng->playing = 0;
                pthread_mutex_unlock(&eng->mu);
                continue;
            }
        }

        size_t done = 0;
        int rc = mpg123_read(mh, buf, sizeof(buf), &done);
        if (done > 0 && pa) {
            int pa_err = 0;
            pa_simple_write(pa, buf, done, &pa_err);
        }
        if (rc == MPG123_DONE || (rc != MPG123_OK && rc != MPG123_NEW_FORMAT)) {
            mpg123_seek(mh, 0, SEEK_SET);
        }
    }

    if (pa) {
        pa_simple_flush(pa, NULL);
        pa_simple_free(pa);
    }
    mpg123_close(mh);
    mpg123_delete(mh);
    return NULL;
}

SidAudioEngine *sid_audio_create(const char *utf8_mp3_path) {
    if (!utf8_mp3_path || !*utf8_mp3_path) return NULL;
    SidAudioEngine *eng = (SidAudioEngine *)calloc(1, sizeof(SidAudioEngine));
    if (!eng) return NULL;

    size_t len = strlen(utf8_mp3_path) + 1;
    eng->path = (char *)malloc(len);
    if (!eng->path) {
        free(eng);
        return NULL;
    }
    memcpy(eng->path, utf8_mp3_path, len);

    pthread_mutex_init(&eng->mu, NULL);
    pthread_cond_init(&eng->cv, NULL);
    if (pthread_create(&eng->thread, NULL, audio_thread_fn, eng) == 0) {
        eng->started = 1;
    } else {
        pthread_cond_destroy(&eng->cv);
        pthread_mutex_destroy(&eng->mu);
        free(eng->path);
        free(eng);
        return NULL;
    }
    return eng;
}

void sid_audio_set_playing(SidAudioEngine *engine, int playing) {
    if (!engine) return;
    pthread_mutex_lock(&engine->mu);
    engine->playing = playing ? 1 : 0;
    pthread_cond_signal(&engine->cv);
    pthread_mutex_unlock(&engine->mu);
}

void sid_audio_destroy(SidAudioEngine *engine) {
    if (!engine) return;
    pthread_mutex_lock(&engine->mu);
    engine->stop = 1;
    engine->playing = 0;
    pthread_cond_signal(&engine->cv);
    pthread_mutex_unlock(&engine->mu);

    if (engine->started) {
        pthread_join(engine->thread, NULL);
    }
    pthread_cond_destroy(&engine->cv);
    pthread_mutex_destroy(&engine->mu);
    free(engine->path);
    free(engine);
}
