#!/usr/bin/env python3
"""Build build/HDAirwave.app: compile, package, make the icon and sign locally.

Nothing here contacts a tuner or the network.
"""
import argparse
import os
import pathlib
import platform
import plistlib
import shutil
import struct
import subprocess

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP_NAME = "HDAirwave"
BUNDLE_ID = "io.github.czekaj.HDAirwave"
VERSION, BUILD = "1.3", "4"
parser = argparse.ArgumentParser()
parser.add_argument("--debug", action="store_true")
parser.add_argument("--external-vlc", action="store_true", help="Use installed VLC instead of bundling its runtime")
parser.add_argument("--vlc", type=pathlib.Path, default=pathlib.Path("/Applications/VLC.app"))
args = parser.parse_args()

runtime = args.vlc / "Contents" / "MacOS"
if not args.external_vlc:
    # Fail before compiling when the playback runtime can't be bundled.
    library = runtime / "lib" / "libvlc.dylib"
    if not library.exists():
        raise SystemExit(f"VLC 3 was not found at {args.vlc}. Install it from https://www.videolan.org/vlc/ "
                         "or pass --vlc /path/to/VLC.app.")
    with (args.vlc / "Contents" / "Info.plist").open("rb") as plist:
        vlc_version = plistlib.load(plist).get("CFBundleShortVersionString", "")
    if not vlc_version.startswith("3."):
        raise SystemExit(f"{args.vlc} is VLC {vlc_version}. HDAirwave uses the LibVLC 3 API; install VLC 3.")
    architectures = subprocess.check_output(["lipo", "-archs", str(library)], text=True).split()
    if platform.machine() not in architectures:
        raise SystemExit(f"{args.vlc} is built for {' '.join(architectures)}, but this Mac is {platform.machine()}. "
                         "Install the VLC build for this Mac.")
configuration = "debug" if args.debug else "release"
environment = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(ROOT / ".build" / "ModuleCache"),
                   SWIFTPM_MODULECACHE_OVERRIDE=str(ROOT / ".build" / "ModuleCache"))
build_command = ["swift", "build", "--disable-sandbox", "--cache-path", str(ROOT / ".build" / "PackageCache"), "-c", configuration]
subprocess.run(build_command, cwd=ROOT, env=environment, check=True)
binary_dir = pathlib.Path(subprocess.check_output(build_command + ["--show-bin-path"], cwd=ROOT, env=environment, text=True).strip())
app = ROOT / "build" / f"{APP_NAME}.app"
if app.exists():
    shutil.rmtree(app)
contents = app / "Contents"
for directory in ["MacOS", "Resources", "Frameworks"]:
    (contents / directory).mkdir(parents=True, exist_ok=True)
executable = contents / "MacOS" / APP_NAME
shutil.copy2(binary_dir / APP_NAME, executable)
# SwiftPM records the oldest supported macOS as the SDK, which makes newer systems
# draw the app's toolbar, sidebar and controls in their old style. Record the real one.
sdk = subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-version"], text=True).strip()
subprocess.run(["vtool", "-set-build-version", "macos", "14.0", sdk, "-replace", "-output", str(executable), str(executable)],
               check=True, stderr=subprocess.DEVNULL)
info = {
    "CFBundleName": APP_NAME, "CFBundleDisplayName": APP_NAME, "CFBundleExecutable": APP_NAME,
    "CFBundleIdentifier": BUNDLE_ID, "CFBundleVersion": BUILD, "CFBundleShortVersionString": VERSION,
    "CFBundlePackageType": "APPL", "CFBundleIconFile": APP_NAME, "LSMinimumSystemVersion": "14.0",
    "NSHighResolutionCapable": True, "NSSupportsAutomaticGraphicsSwitching": True,
    "NSHumanReadableCopyright": "HDAirwave · An open-source HDHomeRun player",
    "NSLocalNetworkUsageDescription": "HDAirwave connects to your HDHomeRun to load channels and play live TV.",
    "NSAppTransportSecurity": {"NSAllowsArbitraryLoads": True},
    "LSApplicationCategoryType": "public.app-category.entertainment",
}
with (contents / "Info.plist").open("wb") as output:
    plistlib.dump(info, output)
subprocess.run(["swift", str(ROOT / "scripts" / "make-icon.swift"), str(contents / "Resources")], env=environment, check=True)
iconset = contents / "Resources" / "HDAirwave.iconset"
chunks = bytearray()
for kind, name in [("ic07", "128x128"), ("ic08", "256x256"), ("ic09", "512x512"), ("ic10", "512x512@2x"),
                   ("ic11", "16x16@2x"), ("ic12", "32x32@2x"), ("ic13", "128x128@2x"), ("ic14", "256x256@2x")]:
    data = (iconset / f"icon_{name}.png").read_bytes()
    chunks.extend(kind.encode("ascii") + struct.pack(">I", len(data) + 8) + data)
(contents / "Resources" / "HDAirwave.icns").write_bytes(b"icns" + struct.pack(">I", len(chunks) + 8) + chunks)
shutil.rmtree(iconset)
shutil.copy2(ROOT / "THIRD_PARTY_NOTICES.md", contents / "Resources")
if not args.external_vlc:
    destination = contents / "Frameworks" / "VLC"
    for directory in ["lib", "plugins", "share"]:
        shutil.copytree(runtime / directory, destination / directory, symlinks=True)
subprocess.run(["codesign", "--force", "--deep", "--sign", "-", str(app)], check=True)
subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
print(f"\nBuilt {app}")
