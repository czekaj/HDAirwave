# Airwave

A native macOS live TV player for HDHomeRun. SwiftUI interface, AppKit video surface,
and LibVLC playback. No browser wrapper, Python service, or MCP server at runtime.

## Open the app

Build with `python3 scripts/build-app.py`, then open `build/Airwave.app`.
The default build includes the playback runtime from `/Applications/VLC.app`.
Requires macOS 14 or later and Xcode / the Swift toolchain to build.

The tuner address starts at `192.168.1.140`. Click **Connect tuner**, then choose a
channel. Nothing contacts the tuner until you connect. The app reads
`/lineup.json` and `/discover.json`, then opens the selected channel's stream.
Stopping playback or quitting closes the connection and releases its tuner.

Features:

- Searchable channels with natural channel-number ordering.
- Local favorites, quick-tune cards, and the last 20 watched channels.
- Embedded MPEG-TS playback, hardware decoding where VLC supports it, and deinterlacing.
- Volume, mute, audio track selection, and stream-provided captions.
- Full screen, window-on-top mode, and a collapsible channel sidebar.
- Adjustable 250–1500 ms stream buffer; 500 ms by default.
- Clear connection, protected-channel, and playback-error states.

Protected channels require a player that supports their content protection.
Guide listings, recording, and a disk-backed pause/rewind buffer are not implemented.
Pause is the playback engine's live-stream pause; it does not provide DVR retention.

## Keyboard

| Key | Action |
| --- | --- |
| Space | Play / pause |
| ↑ / ↓ | Previous / next channel |
| M | Mute |
| F | Full screen |
| ⌘F | Find channel |
| ⌘0 | Toggle channel sidebar |
| ⌘R | Refresh lineup |
| ⌘. | Stop and release tuner |
| ⌘, | Settings |

Double-click the video to toggle full screen. App preferences, favorite overrides,
and recent channel numbers live in the local `app.airwave.HHRTV` user defaults.
No cloud guide or discovery service is called. No tuner settings are changed.

## Development and offline checks

```sh
env CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache" SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/ModuleCache" swift test --disable-sandbox --cache-path "$PWD/.build/PackageCache"
python3 scripts/build-app.py --debug
open build/Airwave.app --args --demo
```

`--demo` uses clearly labeled sample channels and never connects to a tuner.
Add `--sample /absolute/path/to/local.ts` to play a local file through those channels.

An offline integration check can verify MPEG-2/AC-3 transport-stream playback,
resolution, pause/resume, switching, mute/volume commands, and stop:

```sh
ffmpeg -f lavfi -i testsrc2=size=1280x720:rate=30 -f lavfi -i sine=frequency=440:sample_rate=48000 -t 30 -c:v mpeg2video -b:v 4M -c:a ac3 -b:a 192k -f mpegts /tmp/airwave-playback.ts
open -n build/Airwave.app --args --playback-check --sample /tmp/airwave-playback.ts --report /tmp/airwave-check.json
```

This check terminates its own app instance when complete and writes a JSON report.
All automated tests use a mock transport or local files. Do not point tests at the
live tuner. Live verification needs the owner's approval for the exact requests
and bounded playback session before connecting.

Build an app that uses an existing VLC installation instead of bundling its runtime:

```sh
python3 scripts/build-app.py --external-vlc
```

The app is signed locally with an ad-hoc signature. It has not been notarized for
distribution. See [third-party notices](THIRD_PARTY_NOTICES.md) before distribution.

## Source layout

- `AirwaveCore`: tuner HTTP client, lineup models, and local channel library.
- `VLCBridge`: a small typed C bridge to the public LibVLC 3 API.
- `Airwave`: SwiftUI views, application state, keyboard/window integration, and playback.
- `scripts/build-app.py`: compile, package, create an icon, and sign locally.

Blocking playback operations run on one serial background queue. UI updates run
on the main actor. Generation checks discard obsolete channel-switch requests.
Device authentication tokens are neither decoded nor stored.

References: [SiliconDust HTTP API](https://info.hdhomerun.com/info/http_api),
[LibVLC 3](https://videolan.videolan.me/vlc-3.0/),
[hdhomerun-mcp](https://github.com/Knuckles-Team/hdhomerun-mcp).
