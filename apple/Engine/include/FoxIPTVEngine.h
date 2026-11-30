// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

#ifndef FOXIPTV_ENGINE_H
#define FOXIPTV_ENGINE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C"
{
#endif

enum
{
    FoxIPTVLogError = 1,
    FoxIPTVLogInfo = 2,
    FoxIPTVLogDebug = 3,
    FoxIPTVLogMessage = 4
};

enum
{
    FoxIPTVPlayerIdle = 0,
    FoxIPTVPlayerOpening = 1,
    FoxIPTVPlayerBuffering = 2,
    FoxIPTVPlayerPlaying = 3,
    FoxIPTVPlayerEnded = 4,
    FoxIPTVPlayerFailed = 5,
    FoxIPTVPlayerProtected = 6
};

typedef struct FoxIPTVInfo
{
    const char *videoCodec;
    const char *audioCodec;
    double frameRate;
    int32_t width;
    int32_t height;
    int32_t interlaced;
    int32_t hardwareDecoding;
    int32_t audioChannels;
    int32_t audioRate;
    int32_t captions;
} FoxIPTVInfo;

typedef struct FoxIPTVCallbacks
{
    void *context;
    void (*state)(void *context, int32_t state, const char *detail);
    void (*info)(void *context, const FoxIPTVInfo *info);
    void (*caption)(void *context, const char *caption);
    void (*buffer)(void *context, int32_t percent);
    void (*captionTracks)(void *context);
} FoxIPTVCallbacks;

typedef struct FoxIPTVFrame
{
    void *frame;
    void *pixelBuffer;
    double aspect;
    double time;
    double duration;
    int32_t width;
    int32_t height;
} FoxIPTVFrame;

typedef struct FoxIPTVAds
{
    double secondsLeft;
    double adSecondsLeft;
    int32_t inAd;
    int32_t adNumber;
    int32_t adTotal;
} FoxIPTVAds;

int32_t foxiptv_engine_start(const char *librariesFolder, const char *cacheFolder, const char *tempFolder, const char *version, void (*log)(int32_t level, const char *message));

void *foxiptv_player_create(const FoxIPTVCallbacks *callbacks);
void foxiptv_player_destroy(void *player);
void foxiptv_player_play(void *player, const char *address, int32_t live, double liveDelay, int32_t quiet, const char *label);
void foxiptv_player_stop(void *player);
void foxiptv_player_set_muted(void *player, int32_t muted);
void foxiptv_player_set_ducked(void *player, int32_t ducked);
void foxiptv_player_set_volume(void *player, double volume);
void foxiptv_player_set_stereo_mode(void *player, int32_t mode);
void foxiptv_player_set_preferred_caption(void *player, const char *language);
void foxiptv_player_select_caption(void *player, const char *id);
char *foxiptv_player_caption_tracks(void *player);
char *foxiptv_player_stats(void *player);
char *foxiptv_player_tags(void *player);
void foxiptv_text_free(char *text);

int32_t foxiptv_player_take_frame(void *player, double lead, FoxIPTVFrame *taken);
int32_t foxiptv_frame_copy_nv12(void *player, void *frame, uint8_t *luma, int32_t lumaStride, uint8_t *chroma, int32_t chromaStride);
void foxiptv_frame_free(void *frame);

void foxiptv_ads_reset(void);
void foxiptv_ads_state(FoxIPTVAds *ads);
void foxiptv_trace_begin(const char *what);

#ifdef __cplusplus
}
#endif

#endif
