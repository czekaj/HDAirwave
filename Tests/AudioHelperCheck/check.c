// Checks that a fault in the AC-4 decoder can't end the program that plays TV.
// scripts/check-audio-helper.py builds this with the converter (AC4Remux.c), the
// decoding helper (AC4Decoder.c) and a stand-in decoder that faults on demand.
// Like the app, this program starts a second copy of itself as the helper.
#include "AC4Remux.h"
#include "VLCBridge.h"
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

enum { TS = 188, MAP_PID = 0x100, AUDIO_PID = 0x101, VIDEO_PID = 0x102, FRAME_BYTES = 400 };
enum { GOOD = 0x00, FAULT = 0xEE, OVERFLOW = 0x50, ABORT = 0xAB, STALL = 0xDD, ERROR = 0xCC };   // see stand-in-decoder.c
enum { WHOLE, MARKED_DAMAGED, PACKET_LOST };

static AWRemux *remux;
static uint8_t tableCounter, mapCounter, audioCounter;
static int64_t streamClock = 900000;
static struct { unsigned converted, original; int mapType; } seen;   // what came out of the converter
static int failures;

static void expect(int ok, const char *what) {
    printf("%s  %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok) failures++;
}

static double seconds(void) {
    struct timespec now; clock_gettime(CLOCK_MONOTONIC, &now);
    return (double)now.tv_sec + now.tv_nsec / 1e9;
}

static void seal(uint8_t *section, size_t size) {
    uint32_t crc = 0xFFFFFFFF;
    for (size_t i = 0; i < size; i++) {
        crc ^= (uint32_t)section[i] << 24;
        for (int bit = 0; bit < 8; bit++) crc = crc & 0x80000000 ? (crc << 1) ^ 0x04C11DB7 : crc << 1;
    }
    for (int i = 0; i < 4; i++) section[size + i] = (uint8_t)(crc >> (24 - 8 * i));
}

// Feeds a table or an audio packet to the converter as transport packets. `damage`
// marks the second transport packet as damaged, or leaves it out.
static void feed(int pid, uint8_t *counter, const uint8_t *data, size_t size, int table, int damage) {
    for (int index = 0; size > 0; index++) {
        uint8_t packet[TS]; memset(packet, 0xFF, TS);
        int first = index == 0;
        packet[0] = 0x47; packet[1] = (uint8_t)((first ? 0x40 : 0) | ((pid >> 8) & 0x1F)); packet[2] = (uint8_t)pid;
        size_t room = TS - 4 - (first && table ? 1 : 0), take = size < room ? size : room;
        uint8_t *payload = packet + 4;
        if (take < room && !table) {
            size_t stuffing = room - take;
            packet[3] = (uint8_t)(0x30 | *counter); packet[4] = (uint8_t)(stuffing - 1);
            if (stuffing > 1) packet[5] = 0;
            payload += stuffing;
        } else {
            packet[3] = (uint8_t)(0x10 | *counter);
            if (first && table) *payload++ = 0;
        }
        memcpy(payload, data, take);
        *counter = (uint8_t)((*counter + 1) & 0x0F);
        if (index == 1 && damage == MARKED_DAMAGED) packet[1] |= 0x80;
        if (!(index == 1 && damage == PACKET_LOST)) aw_remux_feed(remux, packet, TS);
        data += take; size -= take;
    }
}

// The program tables: one program with a video stream and an AC-4 audio stream.
static void feedTables(void) {
    uint8_t programs[16] = { 0x00, 0xB0, 0x0D, 0x00, 0x01, 0xC1, 0x00, 0x00, 0x00, 0x01, 0xE0 | (MAP_PID >> 8), MAP_PID & 0xFF };
    seal(programs, 12);
    feed(0, &tableCounter, programs, sizeof(programs), 1, WHOLE);
    uint8_t map[32] = { 0x02, 0xB0, 0x1D, 0x00, 0x01, 0xC1, 0x00, 0x00, 0xE0 | (VIDEO_PID >> 8), VIDEO_PID & 0xFF, 0xF0, 0x00,
        0x1B, 0xE0 | (VIDEO_PID >> 8), VIDEO_PID & 0xFF, 0xF0, 0x00,
        0x06, 0xE0 | (AUDIO_PID >> 8), AUDIO_PID & 0xFF, 0xF0, 0x06, 0x05, 0x04, 'A', 'C', '-', '4' };
    seal(map, 28);
    feed(MAP_PID, &mapCounter, map, sizeof(map), 1, WHOLE);
}

// One audio packet holding one AC-4 frame. The frame's first byte tells the stand-in decoder what to do.
static void feedFrame(int behavior, int damage) {
    uint8_t packet[14 + 4 + FRAME_BYTES] = { 0, 0, 1, 0xBD, 0, 0, 0x80, 0x80, 5 };
    size_t length = sizeof(packet) - 6; int64_t pts = streamClock;
    packet[4] = (uint8_t)(length >> 8); packet[5] = (uint8_t)length;
    packet[9] = (uint8_t)(0x21 | ((pts >> 29) & 0x0E)); packet[10] = (uint8_t)(pts >> 22);
    packet[11] = (uint8_t)(((pts >> 14) & 0xFE) | 1); packet[12] = (uint8_t)(pts >> 7); packet[13] = (uint8_t)(((pts << 1) & 0xFE) | 1);
    packet[14] = 0xAC; packet[15] = 0x40; packet[16] = FRAME_BYTES >> 8; packet[17] = FRAME_BYTES & 0xFF;
    for (int i = 0; i < FRAME_BYTES; i++) packet[18 + i] = (uint8_t)(i & 0x7F);
    packet[18] = (uint8_t)behavior;
    streamClock += 2880;   // 1536 samples at 48 kHz
    feed(AUDIO_PID, &audioCounter, packet, sizeof(packet), 0, damage);
}

static void feedFrames(int count) { for (int i = 0; i < count; i++) feedFrame(GOOD, WHOLE); }

// Reads what the converter produced and counts the audio in it.
static AWRemuxStats collect(void) {
    uint8_t packet[TS];
    while (aw_remux_read(remux, packet, TS) == TS) {
        int pid = (packet[1] & 0x1F) << 8 | packet[2], control = (packet[3] >> 4) & 3;
        if (!(packet[1] & 0x40) || !(control & 1)) continue;
        const uint8_t *payload = packet + 4 + (control & 2 ? 1 + packet[4] : 0);
        if (pid == MAP_PID) {
            const uint8_t *s = payload + 1 + payload[0];
            size_t end = 3 + (size_t)((s[1] & 0x0F) << 8 | s[2]) - 4;
            seen.mapType = -1;
            for (size_t at = 12 + (size_t)((s[10] & 0x0F) << 8 | s[11]); at + 5 <= end; at += 5 + (size_t)((s[at + 3] & 0x0F) << 8 | s[at + 4]))
                if (((s[at + 1] & 0x1F) << 8 | s[at + 2]) == AUDIO_PID) seen.mapType = s[at];
        } else if (pid == AUDIO_PID && !memcmp(payload, "\0\0\1\xBD", 4)) {
            const uint8_t *frame = payload + 9 + payload[8];
            if (frame[0] == 0x0B && frame[1] == 0x77) seen.converted++;
            if (frame[0] == 0xAC && frame[1] == 0x40) seen.original++;
        }
    }
    return aw_remux_stats(remux);
}

// Feeds good frames at about the pace of a broadcast until sound comes out. Returns the wait in seconds, or -1.
static double waitForSound(void) {
    double started = seconds(); unsigned heard = seen.converted;
    for (int i = 0; i < 500; i++) {
        feedFrame(GOOD, WHOLE); collect();
        if (seen.converted > heard) return seconds() - started;
        usleep(10000);
    }
    return -1;
}

// One bad frame in the middle of good sound: the helper is replaced once, then every good frame comes out again.
static void faultThenRecover(int behavior, const char *what) {
    AWRemuxStats before = collect();
    double started = seconds();
    feedFrame(behavior, WHOLE);
    double held = seconds() - started, silent = waitForSound();
    unsigned heard = seen.converted;
    feedFrames(20);
    AWRemuxStats after = collect();
    char line[200];
    snprintf(line, sizeof(line), "%s: stream held %.2f s, sound back after %.2f s with a new helper", what, held, silent);
    expect(silent >= 0 && after.restarts == before.restarts + 1 && seen.converted == heard + 20, line);
}

int main(int argc, char **argv) {
    for (int i = 1; i < argc; i++) if (!strcmp(argv[i], "--ac4-decoder")) {
        const char *status = getenv("AW_CHECK_HELPER_EXIT");   // stands for a helper that can't run
        return status ? atoi(status) : aw_audio_helper_main();
    }
    setvbuf(stdout, NULL, _IOLBF, 0);
    char reason[256] = "";
    if (!aw_remux_available(reason, sizeof(reason))) { printf("FAIL  the stand-in decoder did not load: %s\n", reason); return 1; }

    remux = aw_remux_new();
    feedTables();
    expect(waitForSound() >= 0, "sound starts once the helper is ready");
    AWRemuxStats stats = collect(); unsigned heard = seen.converted;
    feedFrames(50); feedTables();
    AWRemuxStats before = stats; stats = collect();
    expect(stats.decoded == before.decoded + 50 && stats.encoded == before.encoded + 50 && seen.converted == heard + 50,
           "good sound is converted: 50 frames in, 50 out");
    expect(seen.mapType == 0x81 && stats.working == 1, "the program map announces the converted sound");
    expect(stats.restarts == 0 && stats.errors == 0 && stats.dropped == 0, "nothing is counted as an error");

    faultThenRecover(FAULT, "a decoder that reads bad memory");
    faultThenRecover(OVERFLOW, "a decoder that runs out of stack");
    faultThenRecover(ABORT, "a decoder that aborts");
    faultThenRecover(STALL, "a decoder that never returns");

    before = collect(); heard = seen.converted;
    feedFrame(ERROR, WHOLE); feedFrames(20);
    stats = collect();
    expect(stats.errors == before.errors + 1 && stats.restarts == before.restarts && seen.converted == heard + 20,
           "a frame the decoder rejects is skipped without a new helper");

    // These frames would fault the decoder. A transport packet of each is damaged or lost, so they must never reach it.
    before = stats; heard = seen.converted;
    feedFrame(FAULT, MARKED_DAMAGED); feedFrame(FAULT, PACKET_LOST); feedFrames(20);
    stats = collect();
    expect(stats.dropped == before.dropped + 2 && stats.restarts == before.restarts && seen.converted == heard + 20,
           "audio with a damaged or missing transport packet never reaches the decoder");

    before = stats; heard = seen.converted;
    double held = 0;
    for (int i = 0; i < 100; i++) {   // one second of sound in which every frame faults the decoder
        double started = seconds();
        feedFrame(FAULT, WHOLE);
        held += seconds() - started;
        usleep(10000);
    }
    stats = collect();
    char line[200];
    snprintf(line, sizeof(line), "a second of faulting frames: %u new helpers, stream held %.2f s in all", stats.restarts - before.restarts, held);
    expect(stats.restarts - before.restarts >= 1 && stats.restarts - before.restarts <= 4 && held < 0.5, line);
    double silent = waitForSound();
    snprintf(line, sizeof(line), "sound returns %.2f s after the run of faults", silent);
    expect(silent >= 0, line);

    aw_remux_free(remux);
    expect(waitpid(-1, NULL, WNOHANG) < 0 && errno == ECHILD, "no helper is left running after the channel stops");

    // A helper that can't run at all: the converter gives up and passes the original sound through.
    setenv("AW_CHECK_HELPER_EXIT", "2", 1);
    memset(&seen, 0, sizeof(seen));
    remux = aw_remux_new();
    feedTables();
    for (int i = 0; i < 100 && !aw_remux_stats(remux).failed; i++) { feedFrame(GOOD, WHOLE); usleep(50000); }
    feedFrames(20); feedTables();
    stats = collect();
    expect(stats.failed == 1 && stats.encoded == 0 && stats.restarts == 3, "a helper that can't run is tried 3 times, then left alone");
    expect(seen.mapType == 0x06 && seen.original >= 20 && seen.converted == 0, "the original sound then passes through untouched");
    aw_remux_free(remux);
    expect(waitpid(-1, NULL, WNOHANG) < 0 && errno == ECHILD, "no helper is left running");

    printf(failures ? "%d check(s) failed\n" : "All checks passed\n", failures);
    return failures ? 1 : 0;
}
