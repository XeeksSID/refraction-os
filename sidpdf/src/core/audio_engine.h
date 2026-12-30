#ifndef SID_AUDIO_ENGINE_H
#define SID_AUDIO_ENGINE_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct SidAudioEngine SidAudioEngine;

SidAudioEngine *sid_audio_create(const char *utf8_mp3_path);
void sid_audio_set_playing(SidAudioEngine *engine, int playing);
void sid_audio_destroy(SidAudioEngine *engine);

#ifdef __cplusplus
}
#endif

#endif /* SID_AUDIO_ENGINE_H */
