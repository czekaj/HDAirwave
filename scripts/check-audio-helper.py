#!/usr/bin/env python3
"""Checks that a fault in the NextGen TV sound decoder can't close the app.

Builds the sound converter and its decoding helper with a stand-in decoder that
faults, stalls and fails on demand, then checks that the converter carries on and
sound returns. Needs only a C compiler: no tuner, no HDHomeRun app and no VLC.
"""
import pathlib
import subprocess
import sys

root = pathlib.Path(__file__).resolve().parent.parent
sources = root / "Sources" / "VLCBridge"
checks = root / "Tests" / "AudioHelperCheck"
output = root / "build" / "audio-helper-check"
output.mkdir(parents=True, exist_ok=True)

library = output / "stand-in-decoder.dylib"
program = output / "check"
warnings = ["-Wall", "-Wextra", "-Wno-infinite-recursion"]
subprocess.run(["clang", "-dynamiclib", "-O1", *warnings, "-o", str(library), str(checks / "stand-in-decoder.c")], check=True)
subprocess.run(["clang", "-O1", *warnings, f'-DAW_TEST_LIBRARY="{library}"', f"-I{sources}", f"-I{sources / 'include'}",
                "-o", str(program), str(checks / "check.c"), str(sources / "AC4Remux.c"), str(sources / "AC4Decoder.c")], check=True)
sys.exit(subprocess.run([str(program)], timeout=120).returncode)
