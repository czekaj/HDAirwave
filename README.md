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
  desktop Spaces. Drag the video or show-information area to move it. The main
  window hides while the mini-player is open; expanding restores it without
  restarting the stream.
- A program guide with a three-hour timeline, current-show progress, what's next,
  episode details, and program artwork. Click an airing for details and live tuning.
- Station logos from the official HDHomeRun guide, cached locally, with channel
  numbers as a fallback when an image isn't available. Light and dark logo tiles
  adapt to the artwork so white station marks remain readable.
- Adjustable 250–1500 ms stream buffer; 500 ms by default.
- Clear connection, protected-channel, and playback-error states.
- Visible CC controls in both players for captions and subtitle tracks carried
  inside the channel's broadcast stream.
- Sound on NextGen TV (ATSC 3.0) channels, whose Dolby AC-4 audio is converted
  to Dolby Digital while you watch. Requires the HDHomeRun app; see below.

Protected channels require a player that supports their content protection.
Recording and a disk-backed pause/rewind buffer are not implemented.
Pause is the playback engine's live-stream pause; it does not provide DVR retention.

## Keyboard

| Key | Action |
| --- | --- |
| Space | Play / pause |
| ↑ / ↓ | Previous / next channel |
| M | Mute |
| C | Toggle closed captions / subtitles |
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
version. The Guide button opens the timeline in the main window. Selecting an
airing returns to the main player. Opening the guide from the mini-player restores
the main window.

Guide pages load on demand when navigating the timeline. Visible now-playing
information refreshes the live guide after 30 minutes, with a five-minute retry
backoff on failure. The app keeps listings in memory and does not bulk-download
guide history. Device tokens remain in memory, are sent only to the official
guide endpoint, and are not stored in preferences or HTTP disk caches. Turn off
**HDHomeRun guide** in Settings to disable these requests.

The mini-player has play/pause, channel switching, and persistent mute/unmute and
return controls. Mute state is shared by both player windows; the M key toggles it.
Its close control stops playback, releases the tuner, and restores the main window.
Returning with the expand control or a double-click preserves playback. Buttons
stay clickable and the window's edges remain available for resizing.

## Captions and subtitles

Use **CC** in either player to enable broadcast captions, choose a caption service,
or turn them off. The **C** key toggles captions. Airwave discovers embedded
CEA-608/708 caption services and other subtitle tracks through its playback engine.
Caption data comes with the channel video from your tuner, without a separate
guide request or subtitle file. Available services depend on what the broadcast
provides. If captions are enabled before data arrives, they activate when the
channel starts sending them. This preference carries across channel changes.

Captions are rendered in the video and move with it between the main window and
mini-player.

## NextGen TV (ATSC 3.0) audio

NextGen TV channels (lineup `AudioCodec` of `AC4`) carry Dolby AC-4 audio, which
neither VLC 3 nor macOS can decode. For these channels Airwave reads the tuner
stream itself, decodes the AC-4 audio with the decoder bundled in the installed
HDHomeRun app (`/Applications/HDHomeRun.app`), converts it to stereo Dolby Digital,
and passes the stream to the playback engine. Video, captions and timing are
unchanged. The conversion uses a small fraction of one CPU core.

Some broadcasts carry an immersive (3D) AC-4 mix that this decoder can't read.
Airwave then offers only the tracks that do decode, usually a stereo track, which
can be labelled with another language by the station. If the HDHomeRun app isn't
installed, its decoder version isn't supported, or no track decodes, the video
shows a short note explaining why there is no sound.

The HDHomeRun app's decoder is loaded at runtime from that app and is not bundled
with Airwave.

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
It also verifies that the main window hides and restores. To exercise actual
broadcast-caption decoding, generate a local MPEG-TS file with embedded ATSC CC1
packets and run the check against it:

```sh
python3 scripts/make-cc-fixture.py build/fixtures/broadcast-cc.ts
open -n build/Airwave.app --args --playback-check --sample "$PWD/build/fixtures/broadcast-cc.ts" --embedded-cc --report /tmp/airwave-cc-check.json
```

This checks discovery, enabling/disabling, and caption preservation in the floating
player. Add `--require-drag` for an interactive local drag check: choose a sample
channel, then drag the mini-player when it appears. The report verifies that its
native window position changed.
Add `--require-mini-controls` with `--require-drag` to check real pointer actions:
mute/unmute, pause/resume, captions off/on, change channel, drag, return, then close
the mini-player when the check opens it again. The report checks the playback
engine state and main-window restoration after these interactions.

To check NextGen TV audio conversion offline, run the check against a short local
ATSC 3.0 recording with `--ac4`. The report includes `convertedAudioStreams`:

```sh
open -n build/Airwave.app --args --playback-check --sample /absolute/path/to/atsc3.ts --ac4 --report /tmp/airwave-ac4-check.json
```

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
