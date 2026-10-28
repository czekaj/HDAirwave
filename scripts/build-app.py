#!/usr/bin/env python3
"""Build a local, ad-hoc-signed macOS application. No tuner access."""
import argparse
import os
import pathlib
import plistlib
import shutil
import struct
import subprocess

ROOT = pathlib.Path(__file__).resolve().parent.parent
parser = argparse.ArgumentParser()
parser.add_argument("--debug", action="store_true")
parser.add_argument("--external-vlc", action="store_true", help="Use installed VLC instead of bundling its runtime")
parser.add_argument("--vlc", type=pathlib.Path, default=pathlib.Path("/Applications/VLC.app"))
args = parser.parse_args()
configuration = "debug" if args.debug else "release"
environment = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(ROOT / ".build" / "ModuleCache"),
                   SWIFTPM_MODULECACHE_OVERRIDE=str(ROOT / ".build" / "ModuleCache"))
build_command = ["swift", "build", "--disable-sandbox", "--cache-path", str(ROOT / ".build" / "PackageCache"), "-c", configuration]
subprocess.run(build_command, cwd=ROOT, env=environment, check=True)
binary_dir = pathlib.Path(subprocess.check_output(build_command + ["--show-bin-path"], cwd=ROOT, env=environment, text=True).strip())
app = ROOT / "build" / "Airwave.app"
if app.exists():
    shutil.rmtree(app)
contents = app / "Contents"
for directory in ["MacOS", "Resources", "Frameworks"]:
    (contents / directory).mkdir(parents=True, exist_ok=True)
shutil.copy2(binary_dir / "Airwave", contents / "MacOS" / "Airwave")
info = {
    "CFBundleName": "Airwave", "CFBundleDisplayName": "Airwave", "CFBundleExecutable": "Airwave",
    "CFBundleIdentifier": "app.airwave.HHRTV", "CFBundleVersion": "2", "CFBundleShortVersionString": "1.1",
    "CFBundlePackageType": "APPL", "CFBundleIconFile": "Airwave", "LSMinimumSystemVersion": "14.0",
    "NSHighResolutionCapable": True, "NSSupportsAutomaticGraphicsSwitching": True,
    "NSHumanReadableCopyright": "Airwave · Personal HDHomeRun player",
    "NSLocalNetworkUsageDescription": "Airwave connects to your HDHomeRun to load channels and play live TV.",
    "NSAppTransportSecurity": {"NSAllowsArbitraryLoads": True},
    "LSApplicationCategoryType": "public.app-category.entertainment",
}
with (contents / "Info.plist").open("wb") as output:
    plistlib.dump(info, output)
subprocess.run(["swift", str(ROOT / "scripts" / "make-icon.swift"), str(contents / "Resources")], env=environment, check=True)
iconset = contents / "Resources" / "Airwave.iconset"
chunks = bytearray()
for kind, name in [("ic07", "128x128"), ("ic08", "256x256"), ("ic09", "512x512"), ("ic10", "512x512@2x"),
                   ("ic11", "16x16@2x"), ("ic12", "32x32@2x"), ("ic13", "128x128@2x"), ("ic14", "256x256@2x")]:
    data = (iconset / f"icon_{name}.png").read_bytes()
    chunks.extend(kind.encode("ascii") + struct.pack(">I", len(data) + 8) + data)
(contents / "Resources" / "Airwave.icns").write_bytes(b"icns" + struct.pack(">I", len(chunks) + 8) + chunks)
shutil.rmtree(iconset)
shutil.copy2(ROOT / "THIRD_PARTY_NOTICES.md", contents / "Resources")
if not args.external_vlc:
    runtime = args.vlc / "Contents" / "MacOS"
    if not (runtime / "lib" / "libvlc.dylib").exists():
        raise SystemExit("Install VLC 3 or pass --vlc /path/to/VLC.app")
    destination = contents / "Frameworks" / "VLC"
    for directory in ["lib", "plugins", "share"]:
        shutil.copytree(runtime / directory, destination / directory, symlinks=True)
subprocess.run(["codesign", "--force", "--deep", "--sign", "-", str(app)], check=True)
subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
print(f"\nBuilt {app}")
