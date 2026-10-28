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
- A separate, resizable floating mini-player that stays above other apps and joins
  desktop Spaces. Move video back to the main window without restarting the stream.
- A program guide with a three-hour timeline, current-show progress, what's next,
  episode details, and program artwork. Click an airing for details and live tuning.
- Station logos from the official HDHomeRun guide, cached locally, with channel
  numbers as a fallback when an image isn't available. Light and dark logo tiles
  adapt to the artwork so white station marks remain readable.
- Adjustable 250–1500 ms stream buffer; 500 ms by default.
- Clear connection, protected-channel, and playback-error states.

Protected channels require a player that supports their content protection.
Recording and a disk-backed pause/rewind buffer are not implemented.
Pause is the playback engine's live-stream pause; it does not provide DVR retention.

## Keyboard

| Key | Action |
| --- | --- |
| Space | Play / pause |
| ↑ / ↓ | Previous / next channel |
| M | Mute |
| F | Full screen |
| ⌘⇧P | Floating mini-player / return to main player |
| ⌘G | Program guide / player |
| ⌘F | Find channel |
| ⌘0 | Toggle channel sidebar |
| ⌘R | Refresh lineup |
| ⌘. | Stop and release tuner |
| ⌘, | Settings |

Double-click the video to toggle full screen. App preferences, favorite overrides,
and recent channel numbers live in the local `app.airwave.HHRTV` user defaults.
No cloud discovery service is called. No tuner settings are changed.

## HDHomeRun guide and logos

Connecting the tuner reads its device information and lineup. With **HDHomeRun
guide** enabled in Settings, Airwave uses the tuner's DeviceAuth token to request
four hours of listings from `https://api.hdhomerun.com/api/guide`. Channel logos
and program artwork load from the URLs supplied in those listings. No separate
guide feed is needed. Guide availability depends on SiliconDust's service access
for the connected tuner.

The main header shows the selected station, current show, its start/end time,
progress, minutes remaining, and the next show. The mini-player shows a compact
version. The Guide button opens the timeline; opening it during playback moves
video into the floating mini-player so you can browse while watching.

Guide pages load on demand when navigating the timeline. Visible now-playing
information refreshes the live guide after 30 minutes, with a five-minute retry
backoff on failure. The app keeps listings in memory and does not bulk-download
guide history. Device tokens remain in memory, are sent only to the official
guide endpoint, and are not stored in preferences or HTTP disk caches. Turn off
**HDHomeRun guide** in Settings to disable these requests.

The mini-player has play/pause, channel switching, and persistent mute/unmute and
return controls. Mute state is shared by both player windows; the M key toggles it.
Its close control stops playback and releases the tuner. Returning to the main
player preserves playback. It can remain open when the main window is closed.

## Development and offline checks

```sh
env CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache" SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/ModuleCache" swift test --disable-sandbox --cache-path "$PWD/.build/PackageCache"
python3 scripts/build-app.py --debug
open build/Airwave.app --args --demo
```

`--demo` uses clearly labeled sample channels and guide listings and never
connects to a tuner or the guide service. Sample logos fall back to channel numbers.
Add `--sample /absolute/path/to/local.ts` to play a local file through those channels.

An offline integration check can verify MPEG-2/AC-3 transport-stream playback,
resolution, pause/resume, switching, actual mute/volume values, floating-window
video handoff without retuning, restoration, and stop:

```sh
ffmpeg -f lavfi -i testsrc2=size=1280x720:rate=30 -f lavfi -i sine=frequency=440:sample_rate=48000 -t 30 -c:v mpeg2video -b:v 4M -c:a ac3 -b:a 192k -f mpegts /tmp/airwave-playback.ts
open -n build/Airwave.app --args --playback-check --sample /tmp/airwave-playback.ts --report /tmp/airwave-check.json
```

This check terminates its own app instance when complete and writes a JSON report.
All automated tests use a mock transport or local files. Do not point tests at the
live tuner. Live verification needs the owner's approval for the exact requests
and bounded playback session before connecting.

For an approved manual live check, `--stream-duration 20` adds the HDHomeRun's
server-side 20-second duration limit to streams. It does not connect or start
playback automatically, and does not apply to local files.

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
Device authentication tokens are used in memory only for the official guide.

References: [SiliconDust HTTP API](https://info.hdhomerun.com/info/http_api),
[LibVLC 3](https://videolan.videolan.me/vlc-3.0/),
[HDHomeRun guide API](https://github.com/Silicondust/documentation/wiki/Guide-API-Guide),
[hdhomerun-mcp](https://github.com/Knuckles-Team/hdhomerun-mcp).
