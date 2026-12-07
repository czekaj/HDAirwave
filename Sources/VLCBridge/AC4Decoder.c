#include "AC4Decoder.h"
#include "VLCBridge.h"
#include <dlfcn.h>
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// The helper process that turns AC-4 frames into stereo AC-3. See AC4Decoder.h.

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
#ifdef AW_TEST_LIBRARY
    AW_TEST_LIBRARY,   // scripts/check-audio-helper.py builds with a stand-in decoder
#else
    "/Applications/HDHomeRun.app/Contents/Frameworks/ffmpeg.framework/ffmpeg",
    "/Applications/HDHomeRun.app/Contents/Frameworks/ffmpeg.framework/Versions/A/ffmpeg",
#endif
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

int aw_decoder_available(char *reason, unsigned size) {
    pthread_once(&loadOnce, loadLibrary);
    if (!ff.ok && reason && size) snprintf(reason, size, "%s", ff.reason);
    return ff.ok;
}

// ---- One audio stream: AC-4 frames in, AC-3 frames out ----
enum { OUT_RATE = 48000, AC3_SAMPLES = 1536, AC3_BITRATE = 192000, DECODER_PADDING = 64 };
static const FFLayout stereo = { CHANNEL_ORDER_NATIVE, 2, { 3 }, NULL };

typedef struct {
    int opened, unsupported;
    void *decoder, *encoder, *resampler, *frame, *packet, *encodeFrame, *encodePacket;
    FFLayout inputLayout; int inputRate, inputFormat;
    float *fifo[2]; int fifoCount, fifoCapacity; int64_t fifoPTS; int hasPTS;
} Stream;

typedef struct { uint8_t *data; size_t length, capacity; } Output;

static int openStream(Stream *s) {
    s->decoder = ff.allocContext(ff.findDecoder("ac4"));
    s->encoder = ff.allocContext(ff.findEncoder("ac3"));
    s->frame = ff.frameAlloc(); s->encodeFrame = ff.frameAlloc();
    s->packet = ff.packetAlloc(); s->encodePacket = ff.packetAlloc();
    if (!s->decoder || !s->encoder || !s->frame || !s->encodeFrame || !s->packet || !s->encodePacket) return 0;
    ff.setInt(s->decoder, "threads", 1, 0);
    if (ff.open(s->decoder, ff.findDecoder("ac4"), NULL) < 0) return 0;
    ff.setInt(s->encoder, "ar", OUT_RATE, 0);
    ff.setInt(s->encoder, "b", AC3_BITRATE, 0);
    ff.setLayout(s->encoder, "ch_layout", &stereo, 0);
    *(int *)((uint8_t *)s->encoder + CONTEXT_SAMPLE_FMT) = SAMPLE_FMT_FLTP;
    if (ff.open(s->encoder, ff.findEncoder("ac3"), NULL) < 0) return 0;
    FFFrame *frame = s->encodeFrame;
    frame->nb_samples = AC3_SAMPLES; frame->format = SAMPLE_FMT_FLTP;
    *(int *)((uint8_t *)frame + FRAME_SAMPLE_RATE) = OUT_RATE;
    ff.copyLayout((FFLayout *)((uint8_t *)frame + FRAME_CH_LAYOUT), &stereo);
    return ff.frameBuffer(frame, 0) >= 0;
}

static void append(Output *out, int64_t pts, const uint8_t *data, int size) {
    if (size <= 0) return;
    size_t needed = out->length + sizeof(AWAudioRecord) + (size_t)size;
    if (needed > AW_MAX_REPLY) return;
    if (needed > out->capacity) {
        size_t capacity = out->capacity ? out->capacity : 8192;
        while (capacity < needed) capacity *= 2;
        uint8_t *resized = realloc(out->data, capacity);
        if (!resized) return;
        out->data = resized; out->capacity = capacity;
    }
    AWAudioRecord record = { pts, (uint32_t)size, 0 };
    memcpy(out->data + out->length, &record, sizeof(record));
    memcpy(out->data + out->length + sizeof(record), data, (size_t)size);
    out->length = needed;
}

static void encodeAvailable(Stream *s, Output *out, AWDecodeReply *reply) {
    while (s->fifoCount >= AC3_SAMPLES) {
        FFFrame *frame = s->encodeFrame;
        if (ff.frameWritable(frame) < 0) { reply->errors++; return; }
        memcpy(frame->data[0], s->fifo[0], AC3_SAMPLES * sizeof(float));
        memcpy(frame->data[1], s->fifo[1], AC3_SAMPLES * sizeof(float));
        s->fifoCount -= AC3_SAMPLES;
        memmove(s->fifo[0], s->fifo[0] + AC3_SAMPLES, (size_t)s->fifoCount * sizeof(float));
        memmove(s->fifo[1], s->fifo[1] + AC3_SAMPLES, (size_t)s->fifoCount * sizeof(float));
        int64_t pts = s->fifoPTS;
        s->fifoPTS = (s->fifoPTS + AC3_SAMPLES * 90000 / OUT_RATE) & AW_PTS_MASK;
        if (ff.sendFrame(s->encoder, frame) < 0) { reply->errors++; continue; }
        while (ff.receivePacket(s->encoder, s->encodePacket) >= 0) {
            FFPacket *packet = s->encodePacket;
            append(out, pts, packet->data, packet->size);
            ff.packetUnref(packet);
        }
    }
}

static int prepareResampler(Stream *s, const FFFrame *frame) {
    int rate = *(const int *)((const uint8_t *)frame + FRAME_SAMPLE_RATE);
    const FFLayout *layout = (const FFLayout *)((const uint8_t *)frame + FRAME_CH_LAYOUT);
    int same = s->resampler && rate == s->inputRate && frame->format == s->inputFormat &&
        layout->order == s->inputLayout.order && layout->nb_channels == s->inputLayout.nb_channels &&
        (layout->order != CHANNEL_ORDER_NATIVE || layout->u.mask == s->inputLayout.u.mask);
    if (same) return 1;
    ff.swrFree(&s->resampler); ff.freeLayout(&s->inputLayout);
    if (rate <= 0 || layout->nb_channels <= 0 || ff.copyLayout(&s->inputLayout, layout) < 0) return 0;
    s->inputRate = rate; s->inputFormat = frame->format;
    if (ff.swrAlloc(&s->resampler, &stereo, SAMPLE_FMT_FLTP, OUT_RATE, layout, frame->format, rate, 0, NULL) < 0) return 0;
    return ff.swrInit(s->resampler) >= 0;
}

static void decodeFrame(Stream *s, const uint8_t *data, size_t size, AWDecodeReply *reply) {
    FFPacket *packet = s->packet;
    packet->data = (uint8_t *)data; packet->size = (int)size; packet->pts = packet->dts = FF_NOPTS;
    int sent = ff.sendPacket(s->decoder, packet);
    packet->data = NULL; packet->size = 0;
    if (sent < 0 && sent != FF_EAGAIN) { reply->status = AW_DECODE_ERROR; return; }
    while (ff.receiveFrame(s->decoder, s->frame) >= 0) {
        FFFrame *frame = s->frame;
        reply->decoded++;
        if (!prepareResampler(s, frame)) { reply->errors++; continue; }
        int room = frame->nb_samples * OUT_RATE / (s->inputRate ? s->inputRate : OUT_RATE) + 512;
        if (s->fifoCount + room > s->fifoCapacity) {
            int capacity = (s->fifoCount + room) * 2;
            float *left = realloc(s->fifo[0], (size_t)capacity * sizeof(float));
            if (left) s->fifo[0] = left;
            float *right = realloc(s->fifo[1], (size_t)capacity * sizeof(float));
            if (right) s->fifo[1] = right;
            if (!left || !right) continue;
            s->fifoCapacity = capacity;
        }
        uint8_t *planes[2] = { (uint8_t *)(s->fifo[0] + s->fifoCount), (uint8_t *)(s->fifo[1] + s->fifoCount) };
        int converted = ff.swrConvert(s->resampler, planes, s->fifoCapacity - s->fifoCount,
                                      (const uint8_t **)frame->extended_data, frame->nb_samples);
        if (converted > 0) s->fifoCount += converted;
    }
}

// Anchors buffered samples to the stream clock and resynchronizes after a gap.
static void anchor(Stream *s, int64_t pts) {
    if (s->hasPTS && s->fifoCount > 0) {
        int64_t buffered = (int64_t)s->fifoCount * 90000 / OUT_RATE;
        int64_t drift = (pts - s->fifoPTS - buffered) & AW_PTS_MASK;
        if (drift > (AW_PTS_MASK >> 1)) drift -= AW_PTS_MASK + 1;
        if (drift < 450 && drift > -450) return;   // within 5 ms: keep the running clock
        // A lost frame or two: keep the buffered samples and follow the stream clock,
        // so audio doesn't stay early for the rest of the channel.
        if (drift < 9000 && drift > -9000) { s->fifoPTS = (pts - buffered) & AW_PTS_MASK; return; }
        s->fifoCount = 0;
    }
    s->fifoPTS = pts; s->hasPTS = 1;
}

// ---- The helper process ----
static int readFully(int fd, void *buffer, size_t size) {
    uint8_t *p = buffer;
    while (size > 0) {
        ssize_t got = read(fd, p, size);
        if (got < 0 && errno == EINTR) continue;
        if (got <= 0) return 0;
        p += got; size -= (size_t)got;
    }
    return 1;
}

static int writeFully(int fd, const void *buffer, size_t size) {
    const uint8_t *p = buffer;
    while (size > 0) {
        ssize_t sent = write(fd, p, size);
        if (sent < 0 && errno == EINTR) continue;
        if (sent <= 0) return 0;
        p += sent; size -= (size_t)sent;
    }
    return 1;
}

// A decoder fault ends the helper quietly: the converter sees the closed pipe and
// starts a new helper. Exiting here keeps macOS from writing a crash report each time.
static void fault(int number) { (void)number; _exit(AW_FAULT_EXIT); }

static void handleFaults(void) {
    static uint8_t stack[1 << 17];   // faults are handled on their own stack, since the fault may be a full stack
    stack_t alternate = { stack, sizeof(stack), 0 };
    sigaltstack(&alternate, NULL);
    struct sigaction action;
    memset(&action, 0, sizeof(action));
    action.sa_handler = fault; action.sa_flags = SA_ONSTACK;
    sigemptyset(&action.sa_mask);
    const int faults[] = { SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGTRAP, SIGSYS };
    for (size_t i = 0; i < sizeof(faults) / sizeof(*faults); i++) sigaction(faults[i], &action, NULL);
    signal(SIGPIPE, SIG_IGN);   // a closed pipe is reported by write(), which ends the loop
}

int aw_audio_helper_main(void) {
    handleFaults();
    if (!aw_decoder_available(NULL, 0)) return 2;
    static Stream streams[AW_MAX_AUDIO];
    uint8_t *frame = NULL; size_t frameCapacity = 0;
    Output out = { NULL, 0, 0 };
    const uint8_t ready = AW_HELPER_READY;
    if (!writeFully(STDOUT_FILENO, &ready, 1)) return 0;
    for (;;) {
        AWDecodeRequest request;
        if (!readFully(STDIN_FILENO, &request, sizeof(request))) return 0;   // the app closed the pipe or quit
        if (request.stream >= AW_MAX_AUDIO || request.size == 0 || request.size > AW_MAX_FRAME) return 3;
        size_t needed = (size_t)request.size + DECODER_PADDING;
        if (needed > frameCapacity) {
            uint8_t *resized = realloc(frame, needed);
            if (!resized) return 4;
            frame = resized; frameCapacity = needed;
        }
        if (!readFully(STDIN_FILENO, frame, request.size)) return 0;
        memset(frame + request.size, 0, DECODER_PADDING);   // the decoder may read a little past a frame

        AWDecodeReply reply = { AW_DECODED, 0, 0, 0 };
        out.length = 0;
        Stream *s = &streams[request.stream];
        if (!s->opened) { s->opened = 1; s->unsupported = !openStream(s); }
        if (s->unsupported) reply.status = AW_UNSUPPORTED;
        else {
            if (request.flags & AW_HAS_PTS) anchor(s, request.pts & AW_PTS_MASK);
            if (s->hasPTS) {
                alarm(10);   // a decoder that never returns ends the helper, even if the app is gone
                decodeFrame(s, frame, request.size, &reply);
                encodeAvailable(s, &out, &reply);
                alarm(0);
            }
        }
        reply.size = (uint32_t)out.length;
        if (!writeFully(STDOUT_FILENO, &reply, sizeof(reply)) || !writeFully(STDOUT_FILENO, out.data, out.length)) return 0;
    }
}
