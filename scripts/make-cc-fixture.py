#!/usr/bin/env python3
"""Generate an offline MPEG-TS fixture with embedded ATSC/CEA-608 CC1 data.

Captions are video user-data packets, not burned-in text or a subtitle sidecar.
All media is generated locally; this script never contacts a tuner or service.
"""
import argparse
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

parser = argparse.ArgumentParser()
parser.add_argument("output", type=Path)
parser.add_argument("--duration", type=int, default=120)
args = parser.parse_args()
ffmpeg = shutil.which("ffmpeg")
if not ffmpeg:
    raise SystemExit("Install ffmpeg to generate the local fixture.")
args.output.parent.mkdir(parents=True, exist_ok=True)

def parity(value):
    value &= 0x7f
    return value | (0x80 if value.bit_count() % 2 == 0 else 0)

# Pop-on CC1: clear the off-screen caption, select its row, write it, display it.
commands = [(0x14, 0x2e)] * 2 + [(0x14, 0x20)] * 2 + [(0x14, 0x70)] * 2
text = b"HDAIRWAVE BROADCAST CC1 CHECK "
if len(text) % 2:
    text += b" "
commands += list(zip(text[::2], text[1::2])) + [(0x14, 0x2f)] * 2

with tempfile.TemporaryDirectory(prefix="hdairwave-cc-") as temporary:
    source = Path(temporary) / "source.m2v"
    captioned = Path(temporary) / "captioned.m2v"
    subprocess.run([ffmpeg, "-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i",
                    "testsrc2=size=1280x720:rate=30", "-t", str(args.duration), "-c:v", "mpeg2video",
                    "-b:v", "2M", "-bf", "0", "-f", "mpeg2video", str(source)], check=True)
    data = source.read_bytes()
    markers = list(re.finditer(b"\x00\x00\x01", data))
    output = bytearray(data[:markers[0].start()])
    picture = -1
    inserted = False
    for index, marker in enumerate(markers):
        start = marker.start()
        end = markers[index + 1].start() if index + 1 < len(markers) else len(data)
        code = data[start + 3]
        if code == 0:
            picture += 1
            inserted = False
        if 1 <= code <= 0xaf and not inserted and picture >= 0:
            phase = picture % 120
            pair = commands[phase] if phase < len(commands) else (0, 0)
            # ATSC GA94 user data, one valid field-1 CEA-608 pair per picture.
            output.extend(b"\x00\x00\x01\xb2GA94\x03\xc1\xff\xfc")
            output.extend(bytes([parity(pair[0]), parity(pair[1]), 0xff]))
            inserted = True
        output.extend(data[start:end])
    captioned.write_bytes(output)
    subprocess.run([ffmpeg, "-hide_banner", "-loglevel", "error", "-fflags", "+genpts", "-r", "30",
                    "-i", str(captioned), "-f", "lavfi", "-i", "anullsrc=sample_rate=48000:channel_layout=stereo",
                    "-t", str(args.duration), "-c:v", "copy", "-c:a", "ac3", "-b:a", "192k", "-f", "mpegts",
                    "-y", str(args.output)], check=True)
print(args.output)
