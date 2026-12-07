#ifndef HDAIRWAVE_AC4_DECODER_H
#define HDAIRWAVE_AC4_DECODER_H
#include <stdint.h>

// AC-4 decoding runs in a helper process: the app starts a second copy of itself
// with --ac4-decoder. The decoder belongs to the HDHomeRun app and can fault on
// sound damaged by a weak signal. In a helper, a fault ends only the helper, and
// the converter starts another one.
//
// The helper writes AW_HELPER_READY to its standard output once the decoder is
// loaded. After that the converter writes one request per AC-4 frame to the helper's
// standard input and reads one reply from its standard output.

// Returns 1 when the HDHomeRun app's decoder can be used, otherwise 0 with a reason for the person.
int aw_decoder_available(char *reason, unsigned reasonSize);

enum { AW_MAX_AUDIO = 8, AW_MAX_FRAME = 1 << 20, AW_MAX_REPLY = 1 << 20 };
#define AW_PTS_MASK ((INT64_C(1) << 33) - 1)

// A request is followed by `size` bytes: one complete AC-4 frame.
typedef struct { int64_t pts; uint32_t stream, flags, size, reserved; } AWDecodeRequest;
enum { AW_HAS_PTS = 1 };   // pts is the stream clock of this frame

// A reply is followed by `size` bytes: AC-3 frames, each an AWAudioRecord and its bytes.
typedef struct { int32_t status; uint32_t decoded, errors, size; } AWDecodeReply;
typedef struct { int64_t pts; uint32_t size, reserved; } AWAudioRecord;
enum { AW_DECODED = 0, AW_DECODE_ERROR = -1, AW_UNSUPPORTED = -2 };

// The helper's exit status after a fault in the decoder. Any other exit means the helper can't run.
enum { AW_FAULT_EXIT = 70 };
enum { AW_HELPER_READY = 0xA4 };
#endif
