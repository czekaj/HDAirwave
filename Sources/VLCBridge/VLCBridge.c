#include "VLCBridge.h"
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef void Instance;
typedef void Player;
typedef void Media;
typedef struct Track { int id; char *name; struct Track *next; } Track;
struct AWPlayer {
    void *coreHandle, *handle;
    Instance *instance;
    Player *player;
    Instance *(*create)(int, const char *const *);
    void (*release)(Instance *);
    Player *(*newPlayer)(Instance *);
    void (*releasePlayer)(Player *);
    Media *(*newMedia)(Instance *, const char *);
    void (*releaseMedia)(Media *);
    void (*option)(Media *, const char *);
    void (*setMedia)(Player *, Media *);
    void (*setView)(Player *, void *);
    int (*play)(Player *);
    void (*stop)(Player *);
    void (*pause)(Player *, int);
    int (*volume)(Player *, int);
    void (*mute)(Player *, int);
    int (*state)(Player *);
    int64_t (*time)(Player *);
    int (*size)(Player *, unsigned, unsigned *, unsigned *);
    Track *(*audioTracks)(Player *);
    Track *(*subtitleTracks)(Player *);
    void (*freeTracks)(Track *);
    int (*setAudio)(Player *, int);
    int (*setSubtitle)(Player *, int);
    int (*getAudio)(Player *);
    int (*getSubtitle)(Player *);
    int (*getVolume)(Player *);
    int (*getMute)(Player *);
    void (*mouseInput)(Player *, unsigned);
    void (*keyInput)(Player *, unsigned);
    void (*deinterlace)(Player *, const char *);
};

#define LOAD(field, name) do { *(void **)(&p->field) = dlsym(p->handle, name); if (!p->field) { snprintf(error, errorSize, "VLC 3 is missing %s", name); goto fail; } } while (0)

AWPlayer *aw_create(const char *runtime, char *error, unsigned errorSize) {
    AWPlayer *p = calloc(1, sizeof(AWPlayer));
    if (!p) return NULL;
    char path[4096];
    snprintf(path, sizeof(path), "%s/plugins", runtime); setenv("VLC_PLUGIN_PATH", path, 1);
    snprintf(path, sizeof(path), "%s/share", runtime); setenv("VLC_DATA_PATH", path, 1);
    snprintf(path, sizeof(path), "%s/lib/libvlccore.dylib", runtime);
    p->coreHandle = dlopen(path, RTLD_NOW | RTLD_GLOBAL);
    if (!p->coreHandle) { snprintf(error, errorSize, "Cannot load VLC: %s", dlerror()); goto fail; }
    snprintf(path, sizeof(path), "%s/lib/libvlc.dylib", runtime);
    p->handle = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!p->handle) { snprintf(error, errorSize, "Cannot load VLC: %s", dlerror()); goto fail; }
    LOAD(create, "libvlc_new"); LOAD(release, "libvlc_release");
    LOAD(newPlayer, "libvlc_media_player_new"); LOAD(releasePlayer, "libvlc_media_player_release");
    LOAD(newMedia, "libvlc_media_new_location"); LOAD(releaseMedia, "libvlc_media_release");
    LOAD(option, "libvlc_media_add_option"); LOAD(setMedia, "libvlc_media_player_set_media");
    LOAD(setView, "libvlc_media_player_set_nsobject"); LOAD(play, "libvlc_media_player_play");
    LOAD(stop, "libvlc_media_player_stop"); LOAD(pause, "libvlc_media_player_set_pause");
    LOAD(volume, "libvlc_audio_set_volume"); LOAD(mute, "libvlc_audio_set_mute");
    LOAD(state, "libvlc_media_player_get_state"); LOAD(time, "libvlc_media_player_get_time");
    LOAD(size, "libvlc_video_get_size"); LOAD(audioTracks, "libvlc_audio_get_track_description");
    LOAD(subtitleTracks, "libvlc_video_get_spu_description"); LOAD(freeTracks, "libvlc_track_description_list_release");
    LOAD(setAudio, "libvlc_audio_set_track"); LOAD(setSubtitle, "libvlc_video_set_spu");
    LOAD(getAudio, "libvlc_audio_get_track"); LOAD(getSubtitle, "libvlc_video_get_spu");
    LOAD(getVolume, "libvlc_audio_get_volume"); LOAD(getMute, "libvlc_audio_get_mute");
    LOAD(mouseInput, "libvlc_video_set_mouse_input"); LOAD(keyInput, "libvlc_video_set_key_input");
    LOAD(deinterlace, "libvlc_video_set_deinterlace");
    const char *args[] = { "--no-video-title-show", "--no-osd", "--no-snapshot-preview", "--no-media-library", "--no-stats", "--quiet" };
    p->instance = p->create(6, args);
    if (!p->instance) { snprintf(error, errorSize, "The VLC playback engine could not start."); goto fail; }
    p->player = p->newPlayer(p->instance);
    if (!p->player) { snprintf(error, errorSize, "The video player could not start."); goto fail; }
    p->mouseInput(p->player, 0); p->keyInput(p->player, 0);
    p->deinterlace(p->player, "yadif");
    return p;
fail:
    aw_destroy(p); return NULL;
}

void aw_set_view(AWPlayer *p, void *view) { if (p) p->setView(p->player, view); }
int aw_play(AWPlayer *p, const char *url, int caching) {
    if (!p) return -1;
    p->stop(p->player);
    Media *media = p->newMedia(p->instance, url);
    if (!media) return -1;
    char option[96]; snprintf(option, sizeof(option), ":network-caching=%d", caching);
    p->option(media, option);
    p->option(media, ":http-reconnect=false");
    p->setMedia(p->player, media); p->releaseMedia(media);
    return p->play(p->player);
}
void aw_stop(AWPlayer *p) { if (p) p->stop(p->player); }
void aw_pause(AWPlayer *p, int paused) { if (p) p->pause(p->player, paused); }
void aw_volume(AWPlayer *p, int volume, int muted) { if (p) { p->volume(p->player, volume); p->mute(p->player, muted); } }
void aw_track(AWPlayer *p, int id, int subtitles) { if (p) { if (subtitles) p->setSubtitle(p->player, id); else p->setAudio(p->player, id); } }
unsigned aw_tracks(AWPlayer *p, int subtitles, AWTrack *output, unsigned capacity) {
    if (!p) return 0;
    Track *head = subtitles ? p->subtitleTracks(p->player) : p->audioTracks(p->player);
    unsigned count = 0;
    for (Track *t = head; t && count < capacity; t = t->next) {
        output[count].id = t->id;
        snprintf(output[count].name, 256, "%s", t->name ? t->name : "Unknown");
        count++;
    }
    p->freeTracks(head); return count;
}
AWSnapshot aw_snapshot(AWPlayer *p) {
    AWSnapshot s = {0};
    if (p) {
        s.state = p->state(p->player); s.time = p->time(p->player);
        p->size(p->player, 0, &s.width, &s.height);
        s.audioTrack = p->getAudio(p->player); s.subtitleTrack = p->getSubtitle(p->player);
        s.volume = p->getVolume(p->player); s.muted = p->getMute(p->player);
    }
    return s;
}
void aw_destroy(AWPlayer *p) {
    if (!p) return;
    if (p->player) { p->stop(p->player); p->setView(p->player, NULL); p->releasePlayer(p->player); }
    if (p->instance) p->release(p->instance);
    // VLC plug-ins may own Objective-C classes. Keep their images loaded until process exit.
    free(p);
}
