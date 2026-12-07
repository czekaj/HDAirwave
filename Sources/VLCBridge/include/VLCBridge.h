#ifndef HDAIRWAVE_VLC_BRIDGE_H
#define HDAIRWAVE_VLC_BRIDGE_H
#include <stdint.h>
typedef struct AWPlayer AWPlayer;
typedef struct { int state; int64_t time; unsigned width; unsigned height; int audioTrack; int subtitleTrack; int volume; int muted;
    // Converted audio streams: -1 when not converting or not yet known, 0 when none decode.
    int convertedAudio; } AWSnapshot;
typedef struct { int id; char name[256]; } AWTrack;
// The bridge loads the installed VLC 3 runtime without linking private Apple APIs.
AWPlayer *aw_create(const char *runtime, char *error, unsigned errorSize);
void aw_set_view(AWPlayer *, void *view);
// convertAudio converts AC-4 (ATSC 3.0) audio to AC-3 using the HDHomeRun app's decoder.
int aw_play(AWPlayer *, const char *url, int cachingMilliseconds, int convertAudio);
// Returns 1 when AC-4 conversion is possible, otherwise 0 with a reason for the person.
int aw_audio_conversion_available(char *reason, unsigned reasonSize);
// Runs the AC-4 decoding helper. The app starts a second copy of itself with
// --ac4-decoder for this, and calls it before anything else. Returns the exit status.
int aw_audio_helper_main(void);
void aw_stop(AWPlayer *);
void aw_pause(AWPlayer *, int paused);
void aw_volume(AWPlayer *, int volume, int muted);
void aw_track(AWPlayer *, int id, int subtitles);
unsigned aw_tracks(AWPlayer *, int subtitles, AWTrack *output, unsigned capacity);
AWSnapshot aw_snapshot(AWPlayer *);
void aw_destroy(AWPlayer *);
#endif
