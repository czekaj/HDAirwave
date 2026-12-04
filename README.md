# HDAirwave

A native macOS live TV player for [HDHomeRun](https://www.silicondust.com/hdhomerun/)
tuners: channel list, program guide, Mini Player, captions, and sound on
NextGen TV (ATSC 3.0) channels. SwiftUI interface, AppKit video surface, LibVLC playback.

HDAirwave is an independent open-source project. It is not affiliated with or
endorsed by SiliconDust. HDHomeRun is a trademark of SiliconDust USA, Inc.

## Requirements

- macOS 14 or later.
- An HDHomeRun tuner on your local network.
- [VLC 3](https://www.videolan.org/vlc/) in `/Applications`. HDAirwave plays video
  through VLC's engine.
- Xcode 16 or later, or the Swift 6 command line tools, to build.
- For sound on NextGen TV channels: the HDHomeRun app from the Mac App Store.
  See [NextGen TV audio](#nextgen-tv-atsc-30-audio).

## Build and run

```sh
git clone https://github.com/czekaj/HDAirwave.git
cd HDAirwave
python3 scripts/build-app.py
open build/HDAirwave.app
```

Click **Connect tuner**, then choose a channel. The tuner address starts as
`hdhomerun.local`, the name HDHomeRun tuners answer to on most home networks. If
the tuner isn't found, enter its IP address, which the HDHomeRun app and your
router both show. macOS asks once for permission to reach devices on your local
network.

The build copies VLC's runtime from `/Applications/VLC.app` into the app and signs
it locally (ad hoc). Pass `--vlc /path/to/VLC.app` for another location, or
`--external-vlc` to load VLC from `/Applications` at launch without copying it.

## Features

- Searchable channel list in natural channel-number order, with favorites and the
  last 20 channels watched.
- Program guide with a three-hour timeline, what's on now and next, episode
  details, artwork and station logos.
- Mini Player: a small floating window that stays above other apps and follows you across Spaces.
  The stream keeps playing when you switch between it and the main window.
- Broadcast closed captions (CEA-608/708) and subtitle tracks.
- Sound on NextGen TV channels, by converting their Dolby AC-4 audio while you watch.
- Audio track selection, volume, mute, full screen, keep-on-top, and deinterlacing.
- Adjustable buffering: 250 ms to 1.5 s.

Limits: channels with content protection (DRM) can't be played and are shown as
protected. There is no recording, and pause holds the live stream only briefly;
it is not a DVR.

## Keyboard

| Key | Action |
| --- | --- |
| Space | Play / pause |
| ↑ / ↓ | Previous / next channel |
| M | Mute |
| C | Closed captions |
| F | Full screen |
| ⌘⇧P | Mini Player / main window |
| ⌘G | Program guide / player |
| ⌘F | Find a channel |
| ⌘0 | Show / hide the channel list |
| ⌘R | Refresh channels |
| ⌘. | Stop |
| ⌘, | Settings |

Double-click the video for full screen. Double-click the Mini Player to return to
the main window. Closing the Mini Player stops playback.

## What HDAirwave connects to

- **Your tuner**, only after you click Connect: `/discover.json` and `/lineup.json`
  for the device and channel list, then the stream of the channel you choose.
  Stopping playback or quitting closes the stream and frees the tuner. No tuner
  settings are changed.
- **SiliconDust's guide service**, when **Show program guide and channel logos** is on in Settings:
  listings from `https://api.hdhomerun.com/api/guide`, requested with the device
  token your tuner provides, plus the logo and artwork images those listings link
  to. The token stays in memory and is never saved. Turn the setting off to stop
  these requests.

Nothing else. There is no account, analytics, or cloud discovery. Preferences,
favorites and recent channels are stored on your Mac in the
`io.github.czekaj.HDAirwave` defaults domain.

## Program guide

The guide loads four hours of listings at a time and fetches more as you move
through the timeline. What's on now refreshes every 30 minutes. Listings are kept
in memory only. Whether a guide is available depends on SiliconDust's service for
your tuner.

## Captions

**CC** in the main window or the Mini Player turns broadcast captions on or off and picks a caption
service; **C** toggles them. Captions come inside the channel's video, so what is
available depends on the broadcast. If you turn captions on before the channel
sends any, they appear once it does. The choice carries across channels.

## NextGen TV (ATSC 3.0) audio

NextGen TV channels carry Dolby AC-4 audio, which neither VLC 3 nor macOS can
decode. For these channels (lineup `AudioCodec` of `AC4`) HDAirwave reads the
tuner stream itself, decodes the audio with the decoder inside the installed
HDHomeRun app (`/Applications/HDHomeRun.app`), converts it to stereo Dolby
Digital, and hands the stream to VLC. Video, captions and timing are unchanged,
and the conversion uses a small fraction of one CPU core.

- The decoder is loaded from the HDHomeRun app at runtime. It is not part of
  HDAirwave and is not redistributed with it.
- HDAirwave supports the decoder version the HDHomeRun app shipped when this was
  written (FFmpeg 8.1). If an update changes it, HDAirwave shows a note instead of
  playing sound until support is added.
- Some broadcasts carry an immersive AC-4 mix this decoder can't read. HDAirwave
  then offers only the tracks that do decode, usually a stereo track. Stations
  sometimes label that track with another language.
- When there is no sound, the video shows a short note saying why.
- The decoder runs inside HDAirwave and reads audio that arrives from your tuner
  over your local network. HDAirwave passes it only complete AC-4 frames, but it
  cannot guard against faults inside the decoder itself.

## Development

```sh
swift test
python3 scripts/build-app.py --debug
open build/HDAirwave.app --args --demo
```

`--demo` shows sample channels and listings and never contacts a tuner or the
guide service. Add `--sample /absolute/path/to/file.ts` to play a local transport
stream through the sample channels.

Tests and checks must never contact a real tuner or the guide service. Unit tests
use a mock transport; playback checks use local files.

### Offline playback checks

`--playback-check` plays a local file through the real app, checks video, audio
tracks, pause and resume, channel switching, mute and volume, and the switch to the
Mini Player, then writes a JSON report and quits.

```sh
ffmpeg -f lavfi -i testsrc2=size=1280x720:rate=30 -f lavfi -i sine=frequency=440:sample_rate=48000 \
  -t 30 -c:v mpeg2video -b:v 4M -c:a ac3 -b:a 192k -f mpegts /tmp/hdairwave-playback.ts
open -n build/HDAirwave.app --args --playback-check --sample /tmp/hdairwave-playback.ts --report /tmp/hdairwave-check.json
```

Options:

- `--embedded-cc` also checks caption discovery and toggling. Generate a file with
  embedded captions first: `python3 scripts/make-cc-fixture.py build/fixtures/broadcast-cc.ts`.
- `--ac4` treats the sample as a NextGen TV recording and requires its AC-4 audio
  to reach the player converted. The report includes `convertedAudioStreams`.
- `--require-drag` waits for you to drag the Mini Player, and
  `--require-mini-controls` waits for you to use each Mini Player button.

For a manual check against a real tuner, `--stream-duration 20` asks the tuner to
end each stream after 20 seconds.

### Source layout

- `Sources/HDAirwaveCore`: tuner and guide clients, channel and guide models. No UI,
  fully unit-tested.
- `Sources/VLCBridge`: a small C bridge that loads LibVLC 3 at runtime, and the
  AC-4 to AC-3 transport stream converter (`AC4Remux.c`).
- `Sources/HDAirwave`: SwiftUI views, app state, windows and playback control.
- `scripts/build-app.py`: compiles, packages, draws the icon and signs the app.

Blocking playback calls run on one serial background queue; UI state lives on the
main actor. A generation counter drops results from channels you have already
switched away from.

## License

HDAirwave is released under the [MIT License](LICENSE). VLC, which the built app
loads or bundles, has its own licenses; see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) before distributing a built app.

References: [HDHomeRun HTTP API](https://info.hdhomerun.com/info/http_api),
[HDHomeRun guide API](https://github.com/Silicondust/documentation/wiki/Guide-API-Guide),
[LibVLC 3](https://videolan.videolan.me/vlc-3.0/).
