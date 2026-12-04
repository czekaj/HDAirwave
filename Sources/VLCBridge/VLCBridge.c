#include "VLCBridge.h"
#include "AC4Remux.h"
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <poll.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

typedef void Instance;
typedef void Player;
typedef void Media;
typedef struct Track { int id; char *name; struct Track *next; } Track;
typedef struct Source Source;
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
    Media *(*newCallbacks)(Instance *, int (*)(void *, void **, uint64_t *), ssize_t (*)(void *, unsigned char *, size_t),
                           int (*)(void *, uint64_t), void (*)(void *), void *);
    Source *source;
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
    LOAD(newCallbacks, "libvlc_media_new_callbacks");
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
// ---- Converted streams ----
// A channel whose audio VLC can't decode is read here instead of by VLC: the
// transport stream is fetched over HTTP (or read from a local sample file), its
// AC-4 audio is converted to AC-3, and VLC reads the result through callbacks.
struct Source {
    char *url;
    pthread_mutex_t lock;
    int fd; FILE *file; int cancelled;
    AWRemux *remux;
    uint8_t buffer[65536];
};

static int sourceCancelled(Source *s) {
    pthread_mutex_lock(&s->lock);
    int cancelled = s->cancelled;
    pthread_mutex_unlock(&s->lock);
    return cancelled;
}

// Connects without blocking, so stopping or changing channel never waits on a
// tuner that is switched off. Gives up after five seconds.
static int connectWithTimeout(Source *s, int fd, const struct sockaddr *address, socklen_t length) {
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0) return -1;
    if (connect(fd, address, length) != 0) {
        if (errno != EINPROGRESS) return -1;
        int ready = 0;
        for (int waited = 0; waited < 5000 && !ready; waited += 100) {
            if (sourceCancelled(s)) return -1;
            struct pollfd poller = { .fd = fd, .events = POLLOUT };
            ready = poll(&poller, 1, 100);
            if (ready < 0 && errno == EINTR) ready = 0;
            if (ready < 0) return -1;
        }
        int failure = 0; socklen_t size = sizeof(failure);
        if (!ready || getsockopt(fd, SOL_SOCKET, SO_ERROR, &failure, &size) != 0 || failure) return -1;
    }
    return fcntl(fd, F_SETFL, flags);
}

static int sourceConnect(Source *s) {
    const char *rest = s->url + 7;   // after "http://"
    const char *slash = strchr(rest, '/');
    char host[256], port[8] = "80";
    size_t hostLength = slash ? (size_t)(slash - rest) : strlen(rest);
    if (hostLength == 0 || hostLength >= sizeof(host)) return -1;
    memcpy(host, rest, hostLength); host[hostLength] = 0;
    char *colon = strrchr(host, ':');
    if (colon) { snprintf(port, sizeof(port), "%s", colon + 1); *colon = 0; }
    const char *path = slash ? slash : "/";
    struct addrinfo hints = { .ai_family = AF_UNSPEC, .ai_socktype = SOCK_STREAM }, *found = NULL;
    if (getaddrinfo(host, port, &hints, &found) != 0 || !found) return -1;
    int fd = -1;
    for (struct addrinfo *candidate = found; candidate && fd < 0 && !sourceCancelled(s); candidate = candidate->ai_next) {
        int attempt = socket(candidate->ai_family, candidate->ai_socktype, candidate->ai_protocol);
        if (attempt < 0) continue;
        if (connectWithTimeout(s, attempt, candidate->ai_addr, candidate->ai_addrlen) == 0) fd = attempt;
        else close(attempt);
    }
    freeaddrinfo(found);
    if (fd < 0) return -1;
    struct timeval timeout = { 10, 0 };
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
    int nosigpipe = 1; setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, sizeof(nosigpipe));
    pthread_mutex_lock(&s->lock);
    if (s->cancelled) { pthread_mutex_unlock(&s->lock); close(fd); return -1; }
    s->fd = fd;   // from here sourceCancel can wake a blocked read, and sourceClose closes it
    pthread_mutex_unlock(&s->lock);
    char request[2048];
    int length = snprintf(request, sizeof(request), "GET %s HTTP/1.0\r\nHost: %s\r\nUser-Agent: HDAirwave\r\nConnection: close\r\n\r\n", path, host);
    if (length <= 0 || length >= (int)sizeof(request) || send(fd, request, (size_t)length, 0) != length) return -1;
    char header[8193]; size_t used = 0;
    while (used < sizeof(header) - 1) {
        ssize_t got = recv(fd, header + used, sizeof(header) - 1 - used, 0);
        if (got <= 0) return -1;
        used += (size_t)got;
        for (size_t i = 3; i < used; i++) {
            if (memcmp(header + i - 3, "\r\n\r\n", 4)) continue;
            header[i - 3] = 0;   // end the header text before reading the status from it
            int status = 0;
            if (sscanf(header, "HTTP/%*d.%*d %d", &status) != 1 || status != 200) return -1;
            pthread_mutex_lock(&s->lock);
            aw_remux_feed(s->remux, (const uint8_t *)header + i + 1, used - i - 1);
            pthread_mutex_unlock(&s->lock);
            return 0;
        }
    }
    return -1;
}

static int sourceOpen(void *opaque, void **data, uint64_t *size) {
    Source *s = opaque;
    *data = s; *size = UINT64_MAX;
    if (!strncmp(s->url, "file://", 7)) {
        s->file = fopen(s->url + 7, "rb");
        return s->file ? 0 : -1;
    }
    return !strncmp(s->url, "http://", 7) && sourceConnect(s) == 0 ? 0 : -1;
}

static ssize_t sourceRead(void *opaque, unsigned char *output, size_t capacity) {
    Source *s = opaque;
    for (;;) {
        pthread_mutex_lock(&s->lock);
        size_t ready = aw_remux_read(s->remux, output, capacity);
        int cancelled = s->cancelled;
        pthread_mutex_unlock(&s->lock);
        if (ready) return (ssize_t)ready;
        if (cancelled) return 0;
        ssize_t got;
        if (s->file) got = (ssize_t)fread(s->buffer, 1, sizeof(s->buffer), s->file);
        else do { got = recv(s->fd, s->buffer, sizeof(s->buffer), 0); } while (got < 0 && errno == EINTR);
        if (got <= 0) return got == 0 ? 0 : -1;
        pthread_mutex_lock(&s->lock);
        aw_remux_feed(s->remux, s->buffer, (size_t)got);
        pthread_mutex_unlock(&s->lock);
    }
}

static void sourceClose(void *opaque) {
    Source *s = opaque;
    pthread_mutex_lock(&s->lock);
    if (s->fd >= 0) { close(s->fd); s->fd = -1; }
    if (s->file) { fclose(s->file); s->file = NULL; }
    pthread_mutex_unlock(&s->lock);
}

static void sourceCancel(Source *s) {
    if (!s) return;
    pthread_mutex_lock(&s->lock);
    s->cancelled = 1;
    if (s->fd >= 0) shutdown(s->fd, SHUT_RDWR);   // wakes a blocked read so VLC can stop
    pthread_mutex_unlock(&s->lock);
}

static void sourceFree(Source *s) {
    if (!s) return;
    sourceClose(s);
    aw_remux_free(s->remux); pthread_mutex_destroy(&s->lock); free(s->url); free(s);
}

// Stops playback, including a converted stream, and releases the tuner connection.
static void stopPlayback(AWPlayer *p) {
    sourceCancel(p->source);
    p->stop(p->player);   // returns after VLC has closed the source
    sourceFree(p->source); p->source = NULL;
}

int aw_audio_conversion_available(char *reason, unsigned size) { return aw_remux_available(reason, size); }

int aw_play(AWPlayer *p, const char *url, int caching, int convertAudio) {
    if (!p) return -1;
    stopPlayback(p);
    Media *media = NULL;
    if (convertAudio && aw_remux_available(NULL, 0)) {
        Source *s = calloc(1, sizeof(Source));
        if (!s) return -1;
        s->fd = -1; s->url = strdup(url); s->remux = aw_remux_new();
        pthread_mutex_init(&s->lock, NULL);
        if (!s->url || !s->remux) { sourceFree(s); return -1; }
        media = p->newCallbacks(p->instance, sourceOpen, sourceRead, NULL, sourceClose, s);
        if (!media) { sourceFree(s); return -1; }
        p->source = s;
    } else {
        media = p->newMedia(p->instance, url);
    }
    if (!media) return -1;
    char option[96]; snprintf(option, sizeof(option), ":network-caching=%d", caching);
    p->option(media, option);
    p->option(media, ":http-reconnect=false");
    p->setMedia(p->player, media); p->releaseMedia(media);
    return p->play(p->player);
}
void aw_stop(AWPlayer *p) { if (p) stopPlayback(p); }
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
        s.convertedAudio = -1;
        if (p->source) {
            pthread_mutex_lock(&p->source->lock);
            AWRemuxStats stats = aw_remux_stats(p->source->remux);
            pthread_mutex_unlock(&p->source->lock);
            if (stats.streams && stats.failed == stats.streams) s.convertedAudio = 0;
            else if (stats.working) s.convertedAudio = (int)stats.working;
        }
    }
    return s;
}
void aw_destroy(AWPlayer *p) {
    if (!p) return;
    if (p->player) { stopPlayback(p); p->setView(p->player, NULL); p->releasePlayer(p->player); }
    if (p->instance) p->release(p->instance);
    // VLC plug-ins may own Objective-C classes. Keep their images loaded until process exit.
    free(p);
}
