#ifndef HDAIRWAVE_AC4_REMUX_H
#define HDAIRWAVE_AC4_REMUX_H
#include <stddef.h>
#include <stdint.h>

// Converts the Dolby AC-4 audio of an ATSC 3.0 MPEG transport stream to AC-3,
// which VLC 3 can play. Video, captions and timing pass through unchanged.
// The AC-4 decoder is the one bundled with the installed HDHomeRun app. It runs in
// a helper process (AC4Decoder.h), so a fault in it can't end the app.
typedef struct AWRemux AWRemux;
// restarts counts decoding helpers replaced after a fault; dropped counts audio packets discarded as incomplete.
typedef struct { unsigned decoded; unsigned encoded; unsigned errors; unsigned streams; unsigned working; unsigned failed;
    unsigned restarts; unsigned dropped; } AWRemuxStats;

int aw_remux_available(char *reason, unsigned reasonSize);
AWRemux *aw_remux_new(void);
void aw_remux_free(AWRemux *);
void aw_remux_feed(AWRemux *, const uint8_t *data, size_t size);
size_t aw_remux_read(AWRemux *, uint8_t *output, size_t capacity);
AWRemuxStats aw_remux_stats(const AWRemux *);
#endif
