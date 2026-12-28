#!/usr/bin/env python3
"""Remake the README screenshots in docs/screenshots.

Turns the stills in docs/stills into short sample videos, opens the built app in
its screenshot mode with sample channels, and resizes what it saves. Nothing here
contacts a tuner or the guide service. Needs ffmpeg and a built build/HDAirwave.app.
"""
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "build" / "HDAirwave.app" / "Contents" / "MacOS" / "HDAirwave"
WORK = ROOT / "build" / "screenshots"
# The sample channel each still plays on. The sample guide lists a matching program.
STILLS = {"4.1": "in-the-kitchen.jpg", "9.1": "wild-places.jpg", "2.1": "the-morning-report.jpg"}

if not shutil.which("ffmpeg"):
    sys.exit("ffmpeg is needed to make the sample videos.")
if not APP.exists():
    sys.exit("Build the app first: python3 scripts/build-app.py")

samples, raw = WORK / "samples", WORK / "raw"
shutil.rmtree(WORK, ignore_errors=True)
samples.mkdir(parents=True)
quiet = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-y"]
encoders = []
for channel, still in STILLS.items():
    shutil.copyfile(ROOT / "docs" / "stills" / still, samples / f"{channel}.jpg")   # the program's artwork
    encoders.append(subprocess.Popen(quiet + ["-loop", "1", "-framerate", "30", "-i", str(ROOT / "docs" / "stills" / still),
                            "-f", "lavfi", "-i", "anullsrc=r=48000:cl=stereo", "-t", "60",
                            "-vf", "scale=1920:1080", "-pix_fmt", "yuv420p", "-c:v", "mpeg2video", "-b:v", "8M",
                            "-c:a", "ac3", "-b:a", "192k", "-f", "mpegts", str(samples / f"{channel}.ts")]))
if any([encoder.wait() for encoder in encoders]):
    sys.exit("ffmpeg could not make the sample videos.")

subprocess.run([str(APP), "--screenshots", str(raw), "--sample", str(samples)], check=True,
               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

output = ROOT / "docs" / "screenshots"
output.mkdir(parents=True, exist_ok=True)
for name in ["on-now", "player", "signal", "guide"]:
    subprocess.run(quiet + ["-i", str(raw / f"{name}.png"), "-vf", "scale=1600:-1:flags=lanczos", str(output / f"{name}.png")], check=True)
shutil.copyfile(raw / "mini-player.png", output / "mini-player.png")
print(f"Wrote {output}")
