#include "AC4Remux.h"
#include "AC4Decoder.h"
#include <crt_externs.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

int aw_remux_available(char *reason, unsigned size) { return aw_decoder_available(reason, size); }

// ---- Transport stream conversion ----
enum { TS = 188, MAX_AUDIO = AW_MAX_AUDIO };
enum { MAX_PES = 1 << 20, HOLD_PACKETS = 8000, MAP_CAPACITY = 1024 + 64 };
// How long the decoding helper may take to start and to answer, how often a helper that
// can't run is tried, and the longest pause before a helper that keeps faulting is started again.
enum { START_MS = 5000, REPLY_MS = 500, HELPER_ATTEMPTS = 3, LONGEST_PAUSE_MS = 8000 };

typedef struct {
    int pid;
    uint8_t *pes; size_t pesLength, pesCapacity;
    uint8_t continuity;   // counter of the AC-3 packets written
    int counter;          // counter of the last AC-4 packet read, -1 before the first
    int failed;
    unsigned successes, consecutiveErrors;
} Audio;

// The process that decodes (AC4Decoder.c). It is replaced when it faults or stops answering.
typedef struct { pid_t pid; int requests, replies, ready; int64_t started; } Helper;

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
    Helper helper; int helperUnavailable; unsigned unusable;
    unsigned faults; int64_t restartAt;   // faults in a row, and when the next helper may start
    uint8_t *reply; size_t replyCapacity;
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
    free(a->pes);
    memset(a, 0, sizeof(*a));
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

static void decodeFailed(AWRemux *r, Audio *a) {
    r->stats.errors++; a->consecutiveErrors++;
    // Give up on a stream this decoder can't read, such as an immersive mix, so
    // the program map can offer the streams that do decode.
    if ((a->successes == 0 && a->consecutiveErrors >= 3) || a->consecutiveErrors >= 60) a->failed = 1;
}

// ---- Decoding helper ----
static int64_t milliseconds(void) {
    struct timespec now; clock_gettime(CLOCK_MONOTONIC, &now);
    return (int64_t)now.tv_sec * 1000 + now.tv_nsec / 1000000;
}

// Ends the helper. Returns 1 when it had already ended on its own without a decoder
// fault, which means it can't run at all here.
static int helperStop(AWRemux *r) {
    Helper *h = &r->helper;
    if (h->pid <= 0) return 0;
    close(h->requests); close(h->replies);
    kill(h->pid, SIGKILL);
    int status = 0; pid_t ended;
    while ((ended = waitpid(h->pid, &status, 0)) < 0 && errno == EINTR) {}
    memset(h, 0, sizeof(*h));
    return ended > 0 && WIFEXITED(status) && WEXITSTATUS(status) != AW_FAULT_EXIT;
}

// Starts this app's own program again as the decoding helper.
static int helperStart(AWRemux *r) {
    Helper *h = &r->helper;
    if (h->pid > 0) return 1;
    if (r->helperUnavailable) return 0;
    char path[PATH_MAX]; uint32_t size = sizeof(path);
    int down[2] = { -1, -1 }, up[2] = { -1, -1 };
    if (_NSGetExecutablePath(path, &size) != 0 || pipe(down) != 0 || pipe(up) != 0) {
        if (down[0] >= 0) { close(down[0]); close(down[1]); }
        r->helperUnavailable = 1; return 0;
    }
    posix_spawn_file_actions_t actions; posix_spawnattr_t attributes;
    posix_spawn_file_actions_init(&actions); posix_spawnattr_init(&attributes);
    posix_spawn_file_actions_adddup2(&actions, down[0], STDIN_FILENO);
    posix_spawn_file_actions_adddup2(&actions, up[1], STDOUT_FILENO);
    posix_spawn_file_actions_addinherit_np(&actions, STDERR_FILENO);
    posix_spawnattr_setflags(&attributes, POSIX_SPAWN_CLOEXEC_DEFAULT);   // the helper gets these three files and no others
    char *arguments[] = { path, "--ac4-decoder", NULL };
    pid_t pid = 0;
    int failed = posix_spawn(&pid, path, &actions, &attributes, arguments, *_NSGetEnviron());
    posix_spawn_file_actions_destroy(&actions); posix_spawnattr_destroy(&attributes);
    close(down[0]); close(up[1]);
    if (failed) { close(down[1]); close(up[0]); r->helperUnavailable = 1; return 0; }
    fcntl(down[1], F_SETNOSIGPIPE, 1);   // a helper that has gone is an error from write(), not a signal
    fcntl(down[1], F_SETFL, O_NONBLOCK); fcntl(up[0], F_SETFL, O_NONBLOCK);
    fcntl(down[1], F_SETFD, FD_CLOEXEC); fcntl(up[0], F_SETFD, FD_CLOEXEC);
    h->pid = pid; h->requests = down[1]; h->replies = up[0]; h->ready = 0; h->started = milliseconds();
    return 1;
}

// Writes or reads exactly `size` bytes before the deadline. Returns 0 when the helper has gone or is too slow.
static int transfer(int fd, void *buffer, size_t size, int writing, int64_t deadline) {
    uint8_t *p = buffer;
    while (size > 0) {
        ssize_t moved = writing ? write(fd, p, size) : read(fd, p, size);
        if (moved > 0) { p += moved; size -= (size_t)moved; continue; }
        if (moved == 0 && !writing) return 0;
        if (moved < 0 && errno == EINTR) continue;
        if (moved < 0 && errno != EAGAIN) return 0;
        int64_t left = deadline - milliseconds();
        if (left <= 0) return 0;
        struct pollfd wait = { fd, (short)(writing ? POLLOUT : POLLIN), 0 };
        int ready = poll(&wait, 1, (int)left);
        if (ready == 0 || (ready < 0 && errno != EINTR)) return 0;
    }
    return 1;
}

// Replaces a helper that faulted, stalled or didn't start. The next one starts at once
// after a single fault and after a growing pause when faults follow each other, so a
// run of bad frames can't hold up the picture. A helper that can't run is given up on.
static void helperLost(AWRemux *r, int neverStarted) {
    int unusable = helperStop(r) || neverStarted;
    if (unusable && ++r->unusable >= HELPER_ATTEMPTS) r->helperUnavailable = 1;
    r->stats.restarts++;
    int pause = r->faults == 0 ? 0 : r->faults >= 5 ? LONGEST_PAUSE_MS : 250 << r->faults;
    r->faults++; r->restartAt = milliseconds() + pause;
    if (!pause) helperStart(r);
}

// True once the helper has loaded the decoder and takes frames. Never waits: sound
// that arrives while a helper is starting is skipped, and the picture carries on.
static int helperReady(AWRemux *r) {
    Helper *h = &r->helper;
    if (h->pid <= 0) {
        if (milliseconds() < r->restartAt || !helperStart(r)) return 0;
    }
    if (h->ready) return 1;
    uint8_t hello = 0;
    ssize_t got = read(h->replies, &hello, 1);
    if (got == 1 && hello == AW_HELPER_READY) { h->ready = 1; r->unusable = 0; return 1; }
    int starting = got < 0 && (errno == EAGAIN || errno == EINTR);
    if (starting && milliseconds() - h->started < START_MS) return 0;
    helperLost(r, starting);
    return 0;
}

// Sends one AC-4 frame to the helper and writes out the AC-3 it returns.
static void convert(AWRemux *r, Audio *a, const uint8_t *frame, size_t size, int hasPTS, int64_t pts) {
    if (!helperReady(r)) {
        if (r->helperUnavailable) { a->failed = 1; r->stats.errors++; }
        return;
    }
    Helper *h = &r->helper;
    AWDecodeRequest request = { pts, (uint32_t)(a - r->audio), hasPTS ? AW_HAS_PTS : 0, (uint32_t)size, 0 };
    AWDecodeReply reply;
    int64_t deadline = milliseconds() + REPLY_MS;
    int answered = transfer(h->requests, &request, sizeof(request), 1, deadline)
        && transfer(h->requests, (void *)(uintptr_t)frame, size, 1, deadline)
        && transfer(h->replies, &reply, sizeof(reply), 0, deadline)
        && reply.size <= AW_MAX_REPLY && grow(&r->reply, &r->replyCapacity, reply.size)
        && transfer(h->replies, r->reply, reply.size, 0, deadline);
    if (!answered) {
        // The decoder faulted or stalled on this frame. The frame is dropped.
        helperLost(r, 0);
        decodeFailed(r, a);
        return;
    }
    r->stats.decoded += reply.decoded; r->stats.errors += reply.errors;
    if (reply.status == AW_UNSUPPORTED) { a->failed = 1; r->stats.errors++; return; }
    if (reply.status == AW_DECODE_ERROR) decodeFailed(r, a);
    if (reply.decoded) { a->successes += reply.decoded; a->consecutiveErrors = 0; r->faults = 0; }
    for (size_t at = 0; at + sizeof(AWAudioRecord) <= reply.size; ) {
        AWAudioRecord record; memcpy(&record, r->reply + at, sizeof(record));
        at += sizeof(record);
        if (record.size == 0 || record.size > reply.size - at || record.size > 60000) break;
        writeAC3(r, a, r->reply + at, (int)record.size, record.pts & AW_PTS_MASK);
        r->stats.encoded++;
        at += record.size;
    }
}

static void processPES(AWRemux *r, Audio *a) {
    uint8_t *b = a->pes; size_t length = a->pesLength;
    a->pesLength = 0;
    if (a->failed || length < 9 || b[0] || b[1] || b[2] != 1) return;
    size_t start = 9 + (size_t)b[8];
    if (start > length) return;
    int hasPTS = (b[7] & 0x80) && length >= 14;
    int64_t pts = 0;
    if (hasPTS) pts = ((int64_t)(b[9] & 0x0E) << 29) | ((int64_t)b[10] << 22) | ((int64_t)(b[11] & 0xFE) << 14) |
                      ((int64_t)b[12] << 7) | (b[13] >> 1);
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
        convert(r, a, p + header, frameSize, hasPTS, pts);
        hasPTS = 0;   // the clock belongs to the first frame; later ones follow on from it
        p += total; left -= total;
    }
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
    if (r->audioCount) helperStop(r);   // a new set of streams starts with a helper that knows nothing of the old one
    r->audioCount = 0; r->announced = 0; r->heldPackets = 0;
    for (int i = 0; i < count; i++) {
        Audio *a = &r->audio[r->audioCount++];
        memset(a, 0, sizeof(*a)); a->pid = pids[i]; a->counter = -1;
    }
    r->stats.streams = (unsigned)count;
    helperStart(r);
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
    int result = aw_decoder_available(NULL, 0) ? rewritePMT(r, section, size, rewritten, sizeof(rewritten), &length) : 0;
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
    // A packet the tuner marked as damaged, or a jump in the packet counter, means part
    // of this audio packet is damaged or missing, as happens with a weak signal. What
    // was collected is dropped and collection waits for the next audio packet to start,
    // so the decoder isn't given a frame with a piece missing.
    int counter = packet[3] & 0x0F, previous = a->counter;
    int restarted = (control & 2) && packet[4] > 0 && (packet[5] & 0x80);   // the stream says its counter starts again
    int damaged = packet[1] & 0x80;
    int jumped = previous >= 0 && !restarted && counter != previous && counter != ((previous + 1) & 0x0F);
    a->counter = counter;
    if (damaged || jumped) {
        if (a->pesLength) r->stats.dropped++;
        a->pesLength = 0;
        if (damaged) return;
    }
    if (packet[1] & 0x40) {
        if (a->pesLength) processPES(r, a);
    } else if (!a->pesLength) return;
    // An audio packet that never ends is discarded instead of growing without limit.
    if (a->pesLength + size > MAX_PES) { a->pesLength = 0; decodeFailed(r, a); return; }
    if (!grow(&a->pes, &a->pesCapacity, a->pesLength + size)) { a->pesLength = 0; return; }
    memcpy(a->pes + a->pesLength, payload, size); a->pesLength += size;
    if (a->pesLength >= 6) {
        size_t declared = (size_t)(a->pes[4] << 8 | a->pes[5]);
        if (declared && a->pesLength >= declared + 6) { a->pesLength = declared + 6; processPES(r, a); }
    }
}

AWRemux *aw_remux_new(void) {
    aw_remux_available(NULL, 0);
    AWRemux *r = calloc(1, sizeof(AWRemux));
    if (!r) return NULL;
    r->pmtPID = -1;
    helperStart(r);   // ready by the time the first sound arrives
    return r;
}

void aw_remux_free(AWRemux *r) {
    if (!r) return;
    for (int i = 0; i < r->audioCount; i++) closeAudio(&r->audio[i]);
    helperStop(r);
    free(r->pmtPackets); free(r->out); free(r->reply); free(r);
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
