#ifndef AIRWAVE_VLC_BRIDGE_H
#define AIRWAVE_VLC_BRIDGE_H
#include <stdint.h>
typedef struct AWPlayer AWPlayer;
typedef struct { int state; int64_t time; unsigned width; unsigned height; int audioTrack; int subtitleTrack; int volume; int muted; } AWSnapshot;
typedef struct { int id; char name[256]; } AWTrack;
// The bridge loads the installed VLC 3 runtime without linking private Apple APIs.
AWPlayer *aw_create(const char *runtime, char *error, unsigned errorSize);
void aw_set_view(AWPlayer *, void *view);
int aw_play(AWPlayer *, const char *url, int cachingMilliseconds);
void aw_stop(AWPlayer *);
void aw_pause(AWPlayer *, int paused);
void aw_volume(AWPlayer *, int volume, int muted);
void aw_track(AWPlayer *, int id, int subtitles);
unsigned aw_tracks(AWPlayer *, int subtitles, AWTrack *output, unsigned capacity);
AWSnapshot aw_snapshot(AWPlayer *);
void aw_destroy(AWPlayer *);
#endif
