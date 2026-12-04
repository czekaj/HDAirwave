#include "AC4Remux.h"
#include <dlfcn.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// ---- FFmpeg 8.1 interface (libavcodec 62, libavutil 60, libswresample 6) ----
// The HDHomeRun app ships an LGPL FFmpeg build with an AC-4 decoder and an AC-3
// encoder. These declarations mirror the parts of FFmpeg 8.1's public structs
// used here. Loading is refused for any other major version, whose layout may differ.
typedef struct { int order; int nb_channels; union { uint64_t mask; void *map; } u; void *opaque; } FFLayout;
typedef struct { void *buf; int64_t pts, dts; uint8_t *data; int size; } FFPacket;
typedef struct { uint8_t *data[8]; int linesize[8]; uint8_t **extended_data; int width, height, nb_samples, format; } FFFrame;
enum { FRAME_SAMPLE_RATE = 180, FRAME_CH_LAYOUT = 384, CONTEXT_SAMPLE_FMT = 348 };
enum { SAMPLE_FMT_FLTP = 8, CHANNEL_ORDER_NATIVE = 1, LOG_QUIET = -8 };
#define FF_NOPTS ((int64_t)UINT64_C(0x8000000000000000))
#define FF_EAGAIN (-35)

static const char *const libraryPaths[] = {
    "/Applications/HDHomeRun.app/Contents/Frameworks/ffmpeg.framework/ffmpeg",
    "/Applications/HDHomeRun.app/Contents/Frameworks/ffmpeg.framework/Versions/A/ffmpeg",
};

static struct {
    int ok; char reason[256];
    unsigned (*codecVersion)(void), (*utilVersion)(void), (*resampleVersion)(void);
    const void *(*findDecoder)(const char *), *(*findEncoder)(const char *);
    void *(*allocContext)(const void *);
    int (*open)(void *, const void *, void **);
    void (*freeContext)(void **);
    int (*sendPacket)(void *, const void *), (*receiveFrame)(void *, void *);
    int (*sendFrame)(void *, const void *), (*receivePacket)(void *, void *);
    void *(*packetAlloc)(void); void (*packetFree)(void **); void (*packetUnref)(void *);
    void *(*frameAlloc)(void); void (*frameFree)(void **);
    int (*frameBuffer)(void *, int), (*frameWritable)(void *);
    int (*setInt)(void *, const char *, int64_t, int);
    int (*setLayout)(void *, const char *, const FFLayout *, int);
    int (*copyLayout)(FFLayout *, const FFLayout *); void (*freeLayout)(FFLayout *);
    int (*swrAlloc)(void **, const FFLayout *, int, int, const FFLayout *, int, int, int, void *);
    int (*swrInit)(void *); void (*swrFree)(void **);
    int (*swrConvert)(void *, uint8_t **, int, const uint8_t **, int);
    void (*logLevel)(int);
} ff;
static pthread_once_t loadOnce = PTHREAD_ONCE_INIT;

static void loadLibrary(void) {
    void *handle = NULL;
    for (size_t i = 0; i < sizeof(libraryPaths) / sizeof(*libraryPaths) && !handle; i++)
        handle = dlopen(libraryPaths[i], RTLD_NOW | RTLD_LOCAL);
    if (!handle) { snprintf(ff.reason, sizeof(ff.reason), "Install the HDHomeRun app to hear NextGen TV channels."); return; }
#define FIND(field, name) do { *(void **)(&ff.field) = dlsym(handle, name); if (!ff.field) { snprintf(ff.reason, sizeof(ff.reason), "This version of the HDHomeRun app isn't supported yet for NextGen TV sound (missing %s).", name); return; } } while (0)
    FIND(codecVersion, "avcodec_version"); FIND(utilVersion, "avutil_version"); FIND(resampleVersion, "swresample_version");
    if (ff.codecVersion() >> 16 != 62 || ff.utilVersion() >> 16 != 60 || ff.resampleVersion() >> 16 != 6) {
        snprintf(ff.reason, sizeof(ff.reason), "This version of the HDHomeRun app isn't supported yet for NextGen TV sound (libavcodec %u).", ff.codecVersion() >> 16);
        return;
    }
    FIND(findDecoder, "avcodec_find_decoder_by_name"); FIND(findEncoder, "avcodec_find_encoder_by_name");
    FIND(allocContext, "avcodec_alloc_context3"); FIND(open, "avcodec_open2"); FIND(freeContext, "avcodec_free_context");
    FIND(sendPacket, "avcodec_send_packet"); FIND(receiveFrame, "avcodec_receive_frame");
    FIND(sendFrame, "avcodec_send_frame"); FIND(receivePacket, "avcodec_receive_packet");
    FIND(packetAlloc, "av_packet_alloc"); FIND(packetFree, "av_packet_free"); FIND(packetUnref, "av_packet_unref");
    FIND(frameAlloc, "av_frame_alloc"); FIND(frameFree, "av_frame_free");
    FIND(frameBuffer, "av_frame_get_buffer"); FIND(frameWritable, "av_frame_make_writable");
    FIND(setInt, "av_opt_set_int"); FIND(setLayout, "av_opt_set_chlayout");
    FIND(copyLayout, "av_channel_layout_copy"); FIND(freeLayout, "av_channel_layout_uninit");
    FIND(swrAlloc, "swr_alloc_set_opts2"); FIND(swrInit, "swr_init"); FIND(swrFree, "swr_free"); FIND(swrConvert, "swr_convert");
    FIND(logLevel, "av_log_set_level");
#undef FIND
    if (!ff.findDecoder("ac4") || !ff.findEncoder("ac3")) {
        snprintf(ff.reason, sizeof(ff.reason), "This version of the HDHomeRun app can't decode NextGen TV sound."); return;
    }
    ff.logLevel(LOG_QUIET);
    ff.ok = 1;
    // The library stays loaded for the life of the process.
}

int aw_remux_available(char *reason, unsigned size) {
    pthread_once(&loadOnce, loadLibrary);
    if (!ff.ok && reason && size) snprintf(reason, size, "%s", ff.reason);
    return ff.ok;
}

// ---- Transport stream conversion ----
enum { TS = 188, MAX_AUDIO = 8, OUT_RATE = 48000, AC3_SAMPLES = 1536, AC3_BITRATE = 192000 };
enum { MAX_PES = 1 << 20, DECODER_PADDING = 64, HOLD_PACKETS = 8000, MAP_CAPACITY = 1024 + 64 };
static const FFLayout stereo = { CHANNEL_ORDER_NATIVE, 2, { 3 }, NULL };
#define PTS_MASK ((INT64_C(1) << 33) - 1)

typedef struct {
    int pid;
    uint8_t *pes; size_t pesLength, pesCapacity;
    void *decoder, *encoder, *resampler, *frame, *packet, *encodeFrame, *encodePacket;
    FFLayout inputLayout; int inputRate, inputFormat;
    float *fifo[2]; int fifoCount, fifoCapacity; int64_t fifoPTS; int hasPTS;
    uint8_t continuity; int failed;
    unsigned successes, consecutiveErrors;
} Audio;

struct AWRemux {
    uint8_t carry[TS]; size_t carryLength;
    int pmtPID; uint8_t pmtContinuity;
    uint8_t *pmtPackets; size_t pmtPacketsLength;
    uint8_t section[1024]; size_t sectionLength; int sectionActive;
    Audio audio[MAX_AUDIO]; int audioCount;
    int converted;              // streams announced as AC-3 in the last program map sent; 0 passes AC-4 through
    int announced; unsigned announcedMask, versionOffset;
    uint8_t held[1024]; size_t heldLength; unsigned heldPackets;   // a program map waiting for its streams to be decided
    uint8_t *out; size_t outLength, outCapacity, outPosition;
    AWRemuxStats stats;
};

static int grow(uint8_t **buffer, size_t *capacity, size_t needed) {
    if (needed <= *capacity) return 1;
    size_t next = *capacity ? *capacity : 4096;
    while (next < needed) next *= 2;
    uint8_t *resized = realloc(*buffer, next);
    if (!resized) return 0;
    *buffer = resized; *capacity = next; return 1;
}

static void emit(AWRemux *r, const uint8_t *data, size_t size) {
    if (r->outPosition && r->outPosition == r->outLength) r->outPosition = r->outLength = 0;
    if (r->outPosition > (1 << 20)) {
        memmove(r->out, r->out + r->outPosition, r->outLength - r->outPosition);
        r->outLength -= r->outPosition; r->outPosition = 0;
    }
    if (!grow(&r->out, &r->outCapacity, r->outLength + size)) return;
    memcpy(r->out + r->outLength, data, size); r->outLength += size;
}

// Splits a PES packet or PSI section into transport packets on one PID.
static void packetize(AWRemux *r, int pid, uint8_t *continuity, const uint8_t *data, size_t size, int psi) {
    int first = 1;
    while (size > 0 || first) {
        uint8_t packet[TS]; memset(packet, 0xFF, TS);
        packet[0] = 0x47; packet[1] = (uint8_t)((first ? 0x40 : 0) | ((pid >> 8) & 0x1F)); packet[2] = (uint8_t)pid;
        size_t room = TS - 4 - (first && psi ? 1 : 0), take = size < room ? size : room;
        uint8_t *payload = packet + 4;
        if (take < room && !psi) {
            size_t stuffing = room - take;   // adaptation field: length byte, flags, padding
            packet[3] = (uint8_t)(0x30 | (*continuity & 0x0F));
            packet[4] = (uint8_t)(stuffing - 1);
            if (stuffing > 1) packet[5] = 0;
            payload = packet + 4 + stuffing;
        } else {
            packet[3] = (uint8_t)(0x10 | (*continuity & 0x0F));
            if (first && psi) *payload++ = 0;   // pointer field
        }
        memcpy(payload, data, take);
        *continuity = (uint8_t)((*continuity + 1) & 0x0F);
        emit(r, packet, TS);
        data += take; size -= take; first = 0;
    }
}

static uint32_t crc32mpeg(const uint8_t *data, size_t size) {
    uint32_t crc = 0xFFFFFFFF;
    for (size_t i = 0; i < size; i++) {
        crc ^= (uint32_t)data[i] << 24;
        for (int bit = 0; bit < 8; bit++) crc = crc & 0x80000000 ? (crc << 1) ^ 0x04C11DB7 : crc << 1;
    }
    return crc;
}

static void closeAudio(Audio *a) {
    if (ff.ok) {
        ff.freeContext(&a->decoder); ff.freeContext(&a->encoder); ff.swrFree(&a->resampler);
        ff.frameFree(&a->frame); ff.frameFree(&a->encodeFrame);
        ff.packetFree(&a->packet); ff.packetFree(&a->encodePacket);
        ff.freeLayout(&a->inputLayout);
    }
    free(a->pes); free(a->fifo[0]); free(a->fifo[1]);
    memset(a, 0, sizeof(*a));
}

static int openAudio(Audio *a, int pid) {
    memset(a, 0, sizeof(*a)); a->pid = pid;
    a->decoder = ff.allocContext(ff.findDecoder("ac4"));
    a->encoder = ff.allocContext(ff.findEncoder("ac3"));
    a->frame = ff.frameAlloc(); a->encodeFrame = ff.frameAlloc();
    a->packet = ff.packetAlloc(); a->encodePacket = ff.packetAlloc();
    if (!a->decoder || !a->encoder || !a->frame || !a->encodeFrame || !a->packet || !a->encodePacket) return 0;
    ff.setInt(a->decoder, "threads", 1, 0);
    if (ff.open(a->decoder, ff.findDecoder("ac4"), NULL) < 0) return 0;
    ff.setInt(a->encoder, "ar", OUT_RATE, 0);
    ff.setInt(a->encoder, "b", AC3_BITRATE, 0);
    ff.setLayout(a->encoder, "ch_layout", &stereo, 0);
    *(int *)((uint8_t *)a->encoder + CONTEXT_SAMPLE_FMT) = SAMPLE_FMT_FLTP;
    if (ff.open(a->encoder, ff.findEncoder("ac3"), NULL) < 0) return 0;
    FFFrame *frame = a->encodeFrame;
    frame->nb_samples = AC3_SAMPLES; frame->format = SAMPLE_FMT_FLTP;
    *(int *)((uint8_t *)frame + FRAME_SAMPLE_RATE) = OUT_RATE;
    ff.copyLayout((FFLayout *)((uint8_t *)frame + FRAME_CH_LAYOUT), &stereo);
    return ff.frameBuffer(frame, 0) >= 0;
}

static void writeAC3(AWRemux *r, Audio *a, const uint8_t *data, int size, int64_t pts) {
    uint8_t header[14] = { 0, 0, 1, 0xBD, 0, 0, 0x84, 0x80, 5 };
    int length = 8 + size;
    header[4] = (uint8_t)(length >> 8); header[5] = (uint8_t)length;
    header[9] = (uint8_t)(0x21 | ((pts >> 29) & 0x0E));
    header[10] = (uint8_t)(pts >> 22); header[11] = (uint8_t)(((pts >> 14) & 0xFE) | 1);
    header[12] = (uint8_t)(pts >> 7); header[13] = (uint8_t)(((pts << 1) & 0xFE) | 1);
    uint8_t *pes = malloc(sizeof(header) + (size_t)size);
    if (!pes) return;
    memcpy(pes, header, sizeof(header)); memcpy(pes + sizeof(header), data, (size_t)size);
    packetize(r, a->pid, &a->continuity, pes, sizeof(header) + (size_t)size, 0);
    free(pes);
}

static void encodeAvailable(AWRemux *r, Audio *a) {
    while (a->fifoCount >= AC3_SAMPLES) {
        FFFrame *frame = a->encodeFrame;
        if (ff.frameWritable(frame) < 0) { r->stats.errors++; return; }
        memcpy(frame->data[0], a->fifo[0], AC3_SAMPLES * sizeof(float));
        memcpy(frame->data[1], a->fifo[1], AC3_SAMPLES * sizeof(float));
        a->fifoCount -= AC3_SAMPLES;
        memmove(a->fifo[0], a->fifo[0] + AC3_SAMPLES, (size_t)a->fifoCount * sizeof(float));
        memmove(a->fifo[1], a->fifo[1] + AC3_SAMPLES, (size_t)a->fifoCount * sizeof(float));
        int64_t pts = a->fifoPTS;
        a->fifoPTS = (a->fifoPTS + AC3_SAMPLES * 90000 / OUT_RATE) & PTS_MASK;
        if (ff.sendFrame(a->encoder, frame) < 0) { r->stats.errors++; continue; }
        while (ff.receivePacket(a->encoder, a->encodePacket) >= 0) {
            FFPacket *packet = a->encodePacket;
            writeAC3(r, a, packet->data, packet->size, pts);
            r->stats.encoded++;
            ff.packetUnref(packet);
        }
    }
}

static int prepareResampler(Audio *a, const FFFrame *frame) {
    int rate = *(const int *)((const uint8_t *)frame + FRAME_SAMPLE_RATE);
    const FFLayout *layout = (const FFLayout *)((const uint8_t *)frame + FRAME_CH_LAYOUT);
    int same = a->resampler && rate == a->inputRate && frame->format == a->inputFormat &&
        layout->order == a->inputLayout.order && layout->nb_channels == a->inputLayout.nb_channels &&
        (layout->order != CHANNEL_ORDER_NATIVE || layout->u.mask == a->inputLayout.u.mask);
    if (same) return 1;
    ff.swrFree(&a->resampler); ff.freeLayout(&a->inputLayout);
    if (rate <= 0 || layout->nb_channels <= 0 || ff.copyLayout(&a->inputLayout, layout) < 0) return 0;
    a->inputRate = rate; a->inputFormat = frame->format;
    if (ff.swrAlloc(&a->resampler, &stereo, SAMPLE_FMT_FLTP, OUT_RATE, layout, frame->format, rate, 0, NULL) < 0) return 0;
    return ff.swrInit(a->resampler) >= 0;
}

static void decodeFailed(AWRemux *r, Audio *a) {
    r->stats.errors++; a->consecutiveErrors++;
    // Give up on a stream this decoder can't read, such as an immersive mix, so
    // the program map can offer the streams that do decode.
    if ((a->successes == 0 && a->consecutiveErrors >= 3) || a->consecutiveErrors >= 60) a->failed = 1;
}

static void decodeFrame(AWRemux *r, Audio *a, const uint8_t *data, size_t size) {
    FFPacket *packet = a->packet;
    packet->data = (uint8_t *)data; packet->size = (int)size; packet->pts = packet->dts = FF_NOPTS;
    int sent = ff.sendPacket(a->decoder, packet);
    packet->data = NULL; packet->size = 0;
    if (sent < 0 && sent != FF_EAGAIN) { decodeFailed(r, a); return; }
    while (ff.receiveFrame(a->decoder, a->frame) >= 0) {
        FFFrame *frame = a->frame;
        r->stats.decoded++; a->successes++; a->consecutiveErrors = 0;
        if (!prepareResampler(a, frame)) { r->stats.errors++; continue; }
        int room = frame->nb_samples * OUT_RATE / (a->inputRate ? a->inputRate : OUT_RATE) + 512;
        if (a->fifoCount + room > a->fifoCapacity) {
            int capacity = (a->fifoCount + room) * 2;
            float *left = realloc(a->fifo[0], (size_t)capacity * sizeof(float));
            if (left) a->fifo[0] = left;
            float *right = realloc(a->fifo[1], (size_t)capacity * sizeof(float));
            if (right) a->fifo[1] = right;
            if (!left || !right) continue;
            a->fifoCapacity = capacity;
        }
        uint8_t *planes[2] = { (uint8_t *)(a->fifo[0] + a->fifoCount), (uint8_t *)(a->fifo[1] + a->fifoCount) };
        int converted = ff.swrConvert(a->resampler, planes, a->fifoCapacity - a->fifoCount,
                                      (const uint8_t **)frame->extended_data, frame->nb_samples);
        if (converted > 0) a->fifoCount += converted;
    }
}

// Anchors buffered samples to the stream clock and resynchronizes after a gap.
static void anchor(Audio *a, int64_t pts) {
    if (a->hasPTS && a->fifoCount > 0) {
        int64_t buffered = (int64_t)a->fifoCount * 90000 / OUT_RATE;
        int64_t drift = (pts - a->fifoPTS - buffered) & PTS_MASK;
        if (drift > (PTS_MASK >> 1)) drift -= PTS_MASK + 1;
        if (drift < 450 && drift > -450) return;   // within 5 ms: keep the running clock
        // A lost frame or two: keep the buffered samples and follow the stream clock,
        // so audio doesn't stay early for the rest of the channel.
        if (drift < 9000 && drift > -9000) { a->fifoPTS = (pts - buffered) & PTS_MASK; return; }
        a->fifoCount = 0;
    }
    a->fifoPTS = pts; a->hasPTS = 1;
}

static void processPES(AWRemux *r, Audio *a) {
    uint8_t *b = a->pes; size_t length = a->pesLength;
    a->pesLength = 0;
    if (a->failed || length < 9 || b[0] || b[1] || b[2] != 1) return;
    size_t start = 9 + (size_t)b[8];
    if (start > length) return;
    if ((b[7] & 0x80) && length >= 14) {
        int64_t pts = ((int64_t)(b[9] & 0x0E) << 29) | ((int64_t)b[10] << 22) | ((int64_t)(b[11] & 0xFE) << 14) |
                      ((int64_t)b[12] << 7) | (b[13] >> 1);
        anchor(a, pts);
    }
    if (!a->hasPTS) return;
    memset(b + length, 0, DECODER_PADDING);   // the decoder may read a little past a frame
    const uint8_t *p = b + start; size_t left = length - start;
    while (left >= 4 && !a->failed) {
        // Only complete AC-4 sync frames reach the decoder.
        int sync = p[0] << 8 | p[1];
        if (sync != 0xAC40 && sync != 0xAC41) { decodeFailed(r, a); break; }
        size_t frameSize = (size_t)(p[2] << 8 | p[3]), header = 4;
        if (frameSize == 0xFFFF) {
            if (left < 7) break;
            frameSize = (size_t)(p[4] << 16 | p[5] << 8 | p[6]); header = 7;
        }
        size_t total = header + frameSize + (sync == 0xAC41 ? 2 : 0);
        if (frameSize == 0 || total > left) { decodeFailed(r, a); break; }
        decodeFrame(r, a, p + header, frameSize);
        p += total; left -= total;
    }
    encodeAvailable(r, a);
}

static Audio *findAudio(AWRemux *r, int pid) {
    for (int i = 0; i < r->audioCount; i++) if (r->audio[i].pid == pid) return &r->audio[i];
    return NULL;
}

static int isAC4(int type, const uint8_t *descriptors, size_t length) {
    if (type != 0x06) return 0;
    for (size_t i = 0; i + 2 <= length; i += 2 + descriptors[i + 1]) {
        const uint8_t *d = descriptors + i; size_t size = d[1];
        if (i + 2 + size > length) break;
        if (d[0] == 0x05 && size >= 4 && !memcmp(d + 2, "AC-4", 4)) return 1;
        if (d[0] == 0x7F && size >= 1 && d[2] == 0x15) return 1;
    }
    return 0;
}

static void setUpStreams(AWRemux *r, const int *pids, int count) {
    int changed = count != r->audioCount;
    for (int i = 0; i < count && !changed; i++) changed = !findAudio(r, pids[i]);
    if (!changed) return;
    for (int i = 0; i < r->audioCount; i++) closeAudio(&r->audio[i]);
    r->audioCount = 0; r->announced = 0; r->heldPackets = 0;
    for (int i = 0; i < count; i++) {
        Audio *a = &r->audio[r->audioCount++];
        if (!openAudio(a, pids[i])) { closeAudio(a); a->pid = pids[i]; a->failed = 1; r->stats.errors++; }
    }
    r->stats.streams = (unsigned)count;
}

// True once every stream has either decoded a frame or been given up on.
static int streamsDecided(const AWRemux *r) {
    for (int i = 0; i < r->audioCount; i++) if (!r->audio[i].failed && !r->audio[i].successes) return 0;
    return 1;
}

// Finishes a program map section: length, version and checksum. Returns its size.
static size_t sealSection(const AWRemux *r, uint8_t *output, size_t out, const uint8_t *original) {
    size_t sectionLength = out + 4 - 3;
    output[1] = (uint8_t)((original[1] & 0xF0) | ((sectionLength >> 8) & 0x0F)); output[2] = (uint8_t)sectionLength;
    output[5] = (uint8_t)((original[5] & 0xC1) | ((((original[5] >> 1) + r->versionOffset) & 0x1F) << 1));
    uint32_t crc = crc32mpeg(output, out);
    output[out] = (uint8_t)(crc >> 24); output[out + 1] = (uint8_t)(crc >> 16); output[out + 2] = (uint8_t)(crc >> 8); output[out + 3] = (uint8_t)crc;
    return out + 4;
}

// Rewrites the program map: AC-4 streams that decode are announced as ATSC AC-3,
// and streams that can't be decoded are left out so the player picks a working one.
// Returns 1 with a rewritten section, 0 to send the original, or -1 to hold the map
// briefly while the first frames show which streams decode.
static int rewritePMT(AWRemux *r, const uint8_t *s, size_t total, uint8_t *output, size_t capacity, size_t *outputLength) {
    if (total < 16 || total > capacity || s[0] != 0x02) return 0;
    size_t programInfo = (size_t)((s[10] & 0x0F) << 8 | s[11]);
    size_t first = 12 + programInfo, end = total - 4;
    if (first > end) return 0;
    int pids[MAX_AUDIO], count = 0;
    for (size_t position = first; position + 5 <= end;) {
        size_t infoLength = (size_t)((s[position + 3] & 0x0F) << 8 | s[position + 4]);
        if (position + 5 + infoLength > end) return 0;
        if (isAC4(s[position], s + position + 5, infoLength)) {
            int pid = (s[position + 1] & 0x1F) << 8 | s[position + 2], known = 0;
            for (int i = 0; i < count; i++) known |= pids[i] == pid;
            if (!known && count < MAX_AUDIO) pids[count++] = pid;
        }
        position += 5 + infoLength;
    }
    setUpStreams(r, pids, count);
    if (!count) { r->converted = 0; r->stats.working = 0; return 0; }

    unsigned mask = 0;
    for (int i = 0; i < r->audioCount; i++) if (!r->audio[i].failed) mask |= 1u << i;
    if (!streamsDecided(r) && !r->announced && r->heldPackets < HOLD_PACKETS) return -1;
    // A changed set of working streams needs a new version, or the player ignores the map.
    if (r->announced && mask != r->announcedMask) r->versionOffset++;
    r->announced = 1; r->announcedMask = mask;
    if (!mask) {
        r->converted = 0; r->stats.working = 0;
        if (!r->versionOffset) return 0;
        memcpy(output, s, end);
        *outputLength = sealSection(r, output, end, s);
        return 1;
    }

    size_t out = first;
    memcpy(output, s, first);
    int converted = 0; unsigned written = 0;
    for (size_t position = first; position + 5 <= end;) {
        size_t infoLength = (size_t)((s[position + 3] & 0x0F) << 8 | s[position + 4]);
        const uint8_t *info = s + position + 5;
        int pid = (s[position + 1] & 0x1F) << 8 | s[position + 2];
        Audio *a = isAC4(s[position], info, infoLength) ? findAudio(r, pid) : NULL;
        unsigned bit = a ? 1u << (a - r->audio) : 0;
        if (a && !a->failed && !(written & bit)) {
            uint8_t descriptors[256]; size_t used = 6;
            memcpy(descriptors, "\x05\x04" "AC-3", 6);
            for (size_t i = 0; i + 2 <= infoLength; i += 2 + info[i + 1]) {
                size_t size = info[i + 1];
                if (i + 2 + size > infoLength) break;
                if (info[i] == 0x0A && used + 2 + size <= sizeof(descriptors)) { memcpy(descriptors + used, info + i, 2 + size); used += 2 + size; }
            }
            if (out + 5 + used + 4 > capacity) return 0;
            output[out] = 0x81; output[out + 1] = s[position + 1]; output[out + 2] = s[position + 2];
            output[out + 3] = (uint8_t)(0xF0 | (used >> 8)); output[out + 4] = (uint8_t)used;
            memcpy(output + out + 5, descriptors, used); out += 5 + used;
            converted++; written |= bit;
        } else if (!a) {
            if (out + 5 + infoLength + 4 > capacity) return 0;
            memcpy(output + out, s + position, 5 + infoLength); out += 5 + infoLength;
        }
        position += 5 + infoLength;
    }
    *outputLength = sealSection(r, output, out, s);
    r->converted = converted; r->stats.working = (unsigned)converted;
    return 1;
}

// Sends the program map for a section, or keeps the section until its audio streams
// are decided. `held` is set when the section is the one already being kept.
static void sendMap(AWRemux *r, const uint8_t *section, size_t size, int held) {
    uint8_t rewritten[MAP_CAPACITY]; size_t length = 0;
    int result = ff.ok ? rewritePMT(r, section, size, rewritten, sizeof(rewritten), &length) : 0;
    if (result < 0) {
        if (!held) { if (!r->heldLength) r->heldPackets = 0; memcpy(r->held, section, size); r->heldLength = size; }
        return;
    }
    r->heldLength = 0;
    if (result == 1) { packetize(r, r->pmtPID, &r->pmtContinuity, rewritten, length, 1); return; }
    r->converted = 0;
    if (held) packetize(r, r->pmtPID, &r->pmtContinuity, section, size, 1);
    else emit(r, r->pmtPackets, r->pmtPacketsLength);
}

static void handlePMT(AWRemux *r, const uint8_t *packet, const uint8_t *payload, size_t size) {
    int start = packet[1] & 0x40;
    if (start) {
        if (r->sectionActive) { emit(r, r->pmtPackets, r->pmtPacketsLength); r->pmtPacketsLength = 0; }
        size_t pointer = payload[0];
        if (1 + pointer >= size) { emit(r, packet, TS); r->sectionActive = 0; return; }
        r->sectionLength = 0; r->sectionActive = 1;
        payload += 1 + pointer; size -= 1 + pointer;
    } else if (!r->sectionActive) { emit(r, packet, TS); return; }
    uint8_t *packets = realloc(r->pmtPackets, r->pmtPacketsLength + TS);
    if (!packets) return;
    r->pmtPackets = packets; memcpy(packets + r->pmtPacketsLength, packet, TS); r->pmtPacketsLength += TS;
    size_t room = sizeof(r->section) - r->sectionLength, take = size < room ? size : room;
    memcpy(r->section + r->sectionLength, payload, take); r->sectionLength += take;
    if (r->sectionLength >= 3) {
        size_t need = 3 + (size_t)((r->section[1] & 0x0F) << 8 | r->section[2]);
        if (need > sizeof(r->section)) { emit(r, r->pmtPackets, r->pmtPacketsLength); r->pmtPacketsLength = 0; r->sectionActive = 0; return; }
        if (r->sectionLength >= need) {
            sendMap(r, r->section, need, 0);
            r->pmtPacketsLength = 0; r->sectionActive = 0;
        }
    }
}

// Keeps the program clock when it rides on an audio packet that is being replaced.
static void emitClock(AWRemux *r, const Audio *a, const uint8_t *packet) {
    uint8_t clock[TS]; memset(clock, 0xFF, TS);
    clock[0] = 0x47; clock[1] = packet[1] & 0x1F; clock[2] = packet[2];
    clock[3] = (uint8_t)(0x20 | ((a->continuity - 1) & 0x0F));   // no payload: repeats the last counter
    clock[4] = TS - 5; clock[5] = packet[5] & 0x90;
    memcpy(clock + 6, packet + 6, 6);
    emit(r, clock, TS);
}

static void handlePacket(AWRemux *r, const uint8_t *packet) {
    int pid = (packet[1] & 0x1F) << 8 | packet[2];
    int control = (packet[3] >> 4) & 3;
    size_t offset = 4;
    if (control & 2) offset += 1 + (size_t)packet[4];
    const uint8_t *payload = packet + offset;
    size_t size = offset < TS && (control & 1) ? TS - offset : 0;

    // A held program map goes out as soon as the streams are decided, or after about
    // 1.5 MB of stream, so a silent or missing audio stream can't stall the channel.
    if (r->heldLength && (++r->heldPackets >= HOLD_PACKETS || streamsDecided(r))) sendMap(r, r->held, r->heldLength, 1);

    if (pid == 0 && (packet[1] & 0x40) && size > 1) {
        size_t pointer = payload[0];
        const uint8_t *s = payload + 1 + pointer;
        if (1 + pointer + 12 <= size && s[0] == 0x00) {
            size_t sectionEnd = 3 + (size_t)((s[1] & 0x0F) << 8 | s[2]);
            for (size_t i = 8; i + 8 <= sectionEnd && 1 + pointer + i + 4 <= size; i += 4) {
                int program = s[i] << 8 | s[i + 1];
                if (program) { r->pmtPID = (s[i + 2] & 0x1F) << 8 | s[i + 3]; break; }
            }
        }
    }
    if (pid == r->pmtPID && r->pmtPID > 0) { if (size) handlePMT(r, packet, payload, size); else emit(r, packet, TS); return; }
    Audio *a = findAudio(r, pid);
    // When no stream converts, the original AC-4 passes through untouched.
    if (!a || (a->failed && !r->converted)) { emit(r, packet, TS); return; }
    if ((control & 2) && packet[4] >= 7 && (packet[5] & 0x10)) emitClock(r, a, packet);
    // A stream left out of the program map is dropped.
    if (a->failed || !size) return;
    if (packet[1] & 0x40) {
        if (a->pesLength) processPES(r, a);
    } else if (!a->pesLength) return;
    // An audio packet that never ends is discarded instead of growing without limit.
    if (a->pesLength + size > MAX_PES) { a->pesLength = 0; decodeFailed(r, a); return; }
    if (!grow(&a->pes, &a->pesCapacity, a->pesLength + size + DECODER_PADDING)) { a->pesLength = 0; return; }
    memcpy(a->pes + a->pesLength, payload, size); a->pesLength += size;
    if (a->pesLength >= 6) {
        size_t declared = (size_t)(a->pes[4] << 8 | a->pes[5]);
        if (declared && a->pesLength >= declared + 6) { a->pesLength = declared + 6; processPES(r, a); }
    }
}

AWRemux *aw_remux_new(void) {
    aw_remux_available(NULL, 0);
    AWRemux *r = calloc(1, sizeof(AWRemux));
    if (r) r->pmtPID = -1;
    return r;
}

void aw_remux_free(AWRemux *r) {
    if (!r) return;
    for (int i = 0; i < r->audioCount; i++) closeAudio(&r->audio[i]);
    free(r->pmtPackets); free(r->out); free(r);
}

void aw_remux_feed(AWRemux *r, const uint8_t *data, size_t size) {
    if (!r) return;
    while (size > 0) {
        if (r->carryLength == 0 && data[0] != 0x47) { data++; size--; continue; }
        if (r->carryLength == 0 && size >= TS) {
            if (data[0] == 0x47) handlePacket(r, data);
            data += TS; size -= TS; continue;
        }
        size_t take = TS - r->carryLength < size ? TS - r->carryLength : size;
        memcpy(r->carry + r->carryLength, data, take); r->carryLength += take; data += take; size -= take;
        if (r->carryLength == TS) { handlePacket(r, r->carry); r->carryLength = 0; }
    }
}

size_t aw_remux_read(AWRemux *r, uint8_t *output, size_t capacity) {
    if (!r) return 0;
    size_t available = r->outLength - r->outPosition, take = available < capacity ? available : capacity;
    if (take) { memcpy(output, r->out + r->outPosition, take); r->outPosition += take; }
    return take;
}

AWRemuxStats aw_remux_stats(const AWRemux *r) {
    AWRemuxStats stats = {0};
    if (!r) return stats;
    stats = r->stats;
    for (int i = 0; i < r->audioCount; i++) stats.failed += r->audio[i].failed ? 1u : 0u;
    return stats;
}
