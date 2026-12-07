// A stand-in for the HDHomeRun app's decoder library, used by
// scripts/check-audio-helper.py. It has the functions AC4Decoder.c loads, and its
// "decoder" misbehaves on demand: the first byte of a frame says what to do.
#include <signal.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef struct { int order; int nb_channels; union { uint64_t mask; void *map; } u; void *opaque; } Layout;
typedef struct { void *buf; int64_t pts, dts; uint8_t *data; int size; } Packet;
typedef struct { uint8_t *data[8]; int linesize[8]; uint8_t **extended_data; int width, height, nb_samples, format; } Frame;
enum { FRAME_SAMPLE_RATE = 180, FRAME_CH_LAYOUT = 384, SAMPLES = 1536, AGAIN = -35, STRUCT_SIZE = 1024 };
enum { FAULT = 0xEE, OVERFLOW = 0x50, ABORT = 0xAB, STALL = 0xDD, ERROR = 0xCC };

typedef struct { int encoder, pending; } Context;
static const char decoderName[] = "ac4", encoderName[] = "ac3";
static float samples[2][SAMPLES];
static uint8_t encoded[384] = { 0x0B, 0x77 };

unsigned avcodec_version(void) { return 62u << 16; }
unsigned avutil_version(void) { return 60u << 16; }
unsigned swresample_version(void) { return 6u << 16; }
const void *avcodec_find_decoder_by_name(const char *name) { return strcmp(name, decoderName) ? NULL : decoderName; }
const void *avcodec_find_encoder_by_name(const char *name) { return strcmp(name, encoderName) ? NULL : encoderName; }
void *avcodec_alloc_context3(const void *codec) {
    Context *context = calloc(1, STRUCT_SIZE);
    if (context) context->encoder = codec == encoderName;
    return context;
}
int avcodec_open2(void *context, const void *codec, void **options) { (void)context; (void)codec; (void)options; return 0; }
void avcodec_free_context(void **context) { free(*context); *context = NULL; }

// Uses up the stack, the way the decoder fault in the field did.
static int overflow(volatile int depth) {
    volatile char filler[4096];
    filler[0] = (char)depth;
    return overflow(depth + 1) + filler[0];
}

int avcodec_send_packet(void *context, const void *input) {
    const Packet *packet = input;
    switch (packet->size > 0 ? packet->data[0] : 0) {
        case FAULT: *(volatile int *)8 = 1; break;
        case OVERFLOW: return overflow(0);
        case ABORT: abort();
        case STALL: for (;;) pause();
        case ERROR: return -1;
    }
    ((Context *)context)->pending = 1;
    return 0;
}
int avcodec_receive_frame(void *context, void *output) {
    Context *decoder = context; Frame *frame = output;
    if (!decoder->pending) return AGAIN;
    decoder->pending = 0;
    frame->data[0] = (uint8_t *)samples[0]; frame->data[1] = (uint8_t *)samples[1];
    frame->extended_data = frame->data; frame->nb_samples = SAMPLES; frame->format = 8;
    *(int *)((uint8_t *)frame + FRAME_SAMPLE_RATE) = 48000;
    Layout stereo = { 1, 2, { 3 }, NULL };
    memcpy((uint8_t *)frame + FRAME_CH_LAYOUT, &stereo, sizeof(stereo));
    return 0;
}
int avcodec_send_frame(void *context, const void *frame) { (void)frame; ((Context *)context)->pending = 1; return 0; }
int avcodec_receive_packet(void *context, void *output) {
    Context *encoder = context; Packet *packet = output;
    if (!encoder->pending) return AGAIN;
    encoder->pending = 0;
    packet->data = encoded; packet->size = (int)sizeof(encoded);
    return 0;
}

void *av_packet_alloc(void) { return calloc(1, STRUCT_SIZE); }
void av_packet_free(void **packet) { free(*packet); *packet = NULL; }
void av_packet_unref(void *packet) { ((Packet *)packet)->data = NULL; ((Packet *)packet)->size = 0; }
void *av_frame_alloc(void) { return calloc(1, STRUCT_SIZE); }
void av_frame_free(void **frame) { free(*frame); *frame = NULL; }
int av_frame_get_buffer(void *input, int align) {
    Frame *frame = input; (void)align;
    for (int i = 0; i < 2; i++) if (!(frame->data[i] = calloc((size_t)frame->nb_samples, sizeof(float)))) return -1;
    frame->extended_data = frame->data;
    return 0;
}
int av_frame_make_writable(void *frame) { (void)frame; return 0; }
int av_opt_set_int(void *object, const char *name, int64_t value, int flags) { (void)object; (void)name; (void)value; (void)flags; return 0; }
int av_opt_set_chlayout(void *object, const char *name, const Layout *layout, int flags) { (void)object; (void)name; (void)layout; (void)flags; return 0; }
int av_channel_layout_copy(Layout *to, const Layout *from) { *to = *from; return 0; }
void av_channel_layout_uninit(Layout *layout) { memset(layout, 0, sizeof(*layout)); }
int swr_alloc_set_opts2(void **resampler, const Layout *outLayout, int outFormat, int outRate,
                        const Layout *inLayout, int inFormat, int inRate, int offset, void *log) {
    (void)outLayout; (void)outFormat; (void)outRate; (void)inLayout; (void)inFormat; (void)inRate; (void)offset; (void)log;
    return (*resampler = calloc(1, 16)) ? 0 : -1;
}
int swr_init(void *resampler) { (void)resampler; return 0; }
void swr_free(void **resampler) { free(*resampler); *resampler = NULL; }
int swr_convert(void *resampler, uint8_t **output, int outputCount, const uint8_t **input, int inputCount) {
    (void)resampler;
    int count = inputCount < outputCount ? inputCount : outputCount;
    for (int i = 0; i < 2; i++) memcpy(output[i], input[i], (size_t)count * sizeof(float));
    return count;
}
void av_log_set_level(int level) { (void)level; }
