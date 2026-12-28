<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="HDAirwave app icon">
</p>

<h1 align="center">HDAirwave</h1>

<p align="center">
  <strong>Live TV from your HDHomeRun, in a native Mac app.</strong><br>
  Your channels, a program guide, a floating Mini Player, captions, signal readings,<br>
  and sound on NextGen TV channels.
</p>

<p align="center">
  <a href="https://github.com/czekaj/HDAirwave/actions/workflows/ci.yml"><img src="https://github.com/czekaj/HDAirwave/actions/workflows/ci.yml/badge.svg" alt="CI status"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-black" alt="macOS 14 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT license"></a>
</p>

<p align="center">
  <img src="docs/screenshots/player.png" width="900" alt="HDAirwave playing a channel, with the channel list on the left and the program's details below the picture">
</p>

## What you get

### See what's on now

<p align="center">
  <img src="docs/screenshots/on-now.png" width="900" alt="On Now: a picture of the current program for every channel, with the time left">
</p>

**On Now** shows every channel your tuner receives as a picture of its current
program, with how much of it is left. Show all channels, your favorites or the last
20 you watched, or find a channel by name or number. Select a picture to watch.

### The picture comes first

While you watch, the window takes its color from the program and the controls stay
out of the way. Move the pointer over the picture to bring them up. The channel list
sits beside the picture, and the arrow keys change channels. The picture keeps
playing in a small bar while you look through On Now or the guide. On macOS 26 and
later, the channel list and controls use Liquid Glass.

### A program guide for the whole day

<p align="center">
  <img src="docs/screenshots/guide.png" width="900" alt="The program guide: channels down the side and a three-hour timeline of programs">
</p>

See what's on now and next across all your channels on a three-hour timeline, with
episode details and artwork. Select any program to read more or start watching.

### Signal you can see

<p align="center">
  <img src="docs/screenshots/signal.png" width="900" alt="The signal panel showing signal strength, signal quality and symbol quality with a chart over time">
</p>

The channel list marks channels with marginal or weak reception. While you watch,
the signal button shows live signal strength, signal quality and symbol quality, and
charts them over the last half hour, which makes it easy to see whether moving the
antenna helped.

### A Mini Player that stays with you

<p align="center">
  <img src="docs/screenshots/mini-player.png" width="448" alt="The Mini Player: a small floating video window with the program name and controls">
</p>

Keep TV on in a small window that floats above your other apps and follows you
across Spaces. Switching between the Mini Player and the main window never
interrupts the picture.

### Sound on NextGen TV

NextGen TV (ATSC 3.0) channels use Dolby AC-4 audio, which most Mac players can't
play. HDAirwave converts it as you watch, so those channels have sound.
[How it works](#nextgen-tv-atsc-30-audio).

### And the details

- Closed captions (CEA-608/708) and subtitle tracks, with a choice of caption service.
- Full screen that shows only the picture. Move the pointer to bring up the
  controls; they hide again after a few seconds. While a channel plays in full
  screen, your Mac's screen saver and screen lock don't start.
- Audio track selection, volume, mute, and keep-on-top.
- Smooth playback of interlaced broadcasts.
- Adjustable buffering, from 250 ms to 1.5 s.
- A [keyboard shortcut](#keyboard-shortcuts) for everything you do often.

Channels with copy protection (DRM) can't be played and are marked as
copy-protected. HDAirwave plays live TV; it does not record, and pause holds the
live stream only briefly.

## Get started

You need:

- A Mac with macOS 14 or later.
- An HDHomeRun tuner on your local network.
- [VLC 3](https://www.videolan.org/vlc/) in your Applications folder. HDAirwave
  plays video with VLC's engine.
- Xcode 16 or later, or the Swift 6 command line tools, to build the app.
- For sound on NextGen TV channels: the HDHomeRun app from the Mac App Store.

Build and open the app:

```sh
git clone https://github.com/czekaj/HDAirwave.git
cd HDAirwave
python3 scripts/build-app.py
open build/HDAirwave.app
```

Click **Connect**, then choose a channel. The tuner address starts as
`hdhomerun.local`, the name HDHomeRun tuners answer to on most home networks. If
the tuner isn't found, enter its IP address, which the HDHomeRun app and your
router both show. macOS asks once for permission to reach devices on your local
network.

The build copies VLC's runtime from `/Applications/VLC.app` into the app and signs
it locally (ad hoc). Pass `--vlc /path/to/VLC.app` for another location, or
`--external-vlc` to load VLC from `/Applications` at launch without copying it.

## Keyboard shortcuts

| Key | Action |
| --- | --- |
| Space | Play / pause |
| ↑ / ↓ | Previous / next channel |
| M | Mute |
| C | Closed captions |
| F | Full screen |
| ⌘1 / ⌘2 / ⌘3 | On Now / Guide / Watch |
| ⌘G | Go to the guide and back |
| ⌘⇧P | Mini Player / main window |
| ⌘F | Find a channel |
| ⌘0 | Show / hide the channel list |
| ⌘R | Refresh channels |
| ⌘. | Stop |
| ⌘, | Settings |

Double-click the picture for full screen, and press **F** or **Esc** to leave it.
The controls appear when you move the pointer over the picture or use a shortcut.
Double-click the Mini Player to return to the main window. Closing the Mini Player
stops playback.

**Stop** is in the Playback menu, and frees the tuner for other devices. **Keep on
Top** is in the View menu.

## What HDAirwave connects to

- **Your tuner**, only after you click Connect:
  - `/discover.json` and `/lineup.json` for the device and channel list.
  - The stream of the channel you choose. Stopping playback or quitting closes the
    stream and frees the tuner.
  - `/status.json` every two seconds while a channel plays, to read its signal.

  No tuner settings are changed.
- **SiliconDust's guide service**, when **Show program guide and channel logos** is
  on in Settings: listings from `https://api.hdhomerun.com/api/guide`, requested
  with the device token your tuner provides, plus the logo and artwork images those
  listings link to. The token stays in memory and is never saved. Turn the setting
  off to stop these requests.

Nothing else. Preferences, favorites and recently watched channels are stored on
your Mac in the `io.github.czekaj.HDAirwave` defaults domain.

## How it works

### Program guide

The guide loads four hours of listings at a time and fetches more as you move
through the timeline. What's on now refreshes every 30 minutes. Listings are kept
in memory only. Whether a guide is available depends on SiliconDust's service for
your tuner.

### Captions

The captions and audio button on the picture or the Mini Player turns broadcast
captions on or off and picks a caption service or an audio track; **C** toggles
captions. Captions come inside the channel's
video, so what is available depends on the broadcast. If you turn captions on
before the channel sends any, they appear once it does. The choice carries across
channels.

### Signal

HDHomeRun tuners report three percentages:

- **Signal strength**: the raw power of the broadcast at the tuner.
- **Signal quality**: how cleanly the broadcast can be read. This predicts a clean
  picture best.
- **Symbol quality**: how much of the data arrives without errors. Below 100%, the
  picture breaks up.

The bars in the channel list come from the channel list your tuner provides, as it
last measured each channel; **⌘R** reloads them. They fill by signal quality, and
are amber when reception is marginal (quality under 70% or strength under 75%) or
orange when it is weak (quality or strength under 50%). Channels with good reception,
or that the tuner has no measurement for, show no bars.

While a channel plays, HDAirwave reads live values from the tuner every two
seconds. The signal button in the player controls opens the current readings and a
chart of the last 30 minutes; move the pointer over the chart to read any moment.

### NextGen TV (ATSC 3.0) audio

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
- The decoder runs in a helper process, a second copy of HDAirwave that starts
  when you watch a NextGen TV channel and stops with it. A weak signal can damage
  the audio, and the decoder can fault on damaged audio. If it does, only the
  helper ends: HDAirwave starts another, the picture keeps playing, and sound
  returns within a moment.
- HDAirwave passes the decoder only complete AC-4 frames, and drops audio the
  tuner marks as damaged or that arrives with a piece missing.

## Development

```sh
swift test
python3 scripts/build-app.py --debug
open build/HDAirwave.app --args --demo
```

`--demo` shows sample channels, listings and signal readings and never contacts a
tuner or the guide service. Add `--sample /absolute/path/to/file.ts` to play a
local transport stream through the sample channels.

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
- `--full-screen` also goes into full screen and back, and checks that macOS keeps the
  display on only while a channel plays there.
- `--ac4` treats the sample as a NextGen TV recording and requires its AC-4 audio
  to reach the player converted. The report includes `convertedAudioStreams`.
- `--require-drag` waits for you to drag the Mini Player, and
  `--require-mini-controls` waits for you to use each Mini Player button.

For a manual check against a real tuner, `--stream-duration 20` asks the tuner to
end each stream after 20 seconds.

### Sound decoder check

```sh
python3 scripts/check-audio-helper.py
```

This builds the NextGen TV sound converter with a stand-in decoder that faults,
stalls and fails on demand, and checks that the converter carries on and sound
returns. It needs only a C compiler: no tuner, no HDHomeRun app and no VLC.

### Screenshots

The screenshots in this README show sample channels and listings. The pictures on
screen are AI-generated stills kept in `docs/stills`; they are not real broadcasts.
To remake the screenshots after a change to the interface (needs `ffmpeg`):

```sh
python3 scripts/build-app.py
python3 scripts/make-screenshots.py
```

The script turns each still into a short sample video, one per sample channel, and
starts the app with `--screenshots`. The app opens each view in turn, saves
`on-now.png`, `player.png`, `signal.png`, `guide.png`, `settings.png`,
`mini-player.png` and two pictures of the full screen layout, and quits. It captures only its own windows and never contacts a tuner or the guide
service. The script then writes the README images to `docs/screenshots`.

`--sample` also accepts a folder with one file per channel, named by channel number
(`4.1.ts`, `9.1.ts`). A picture with the same name (`4.1.jpg`) becomes the artwork of
the program that's on.

### Source layout

- `Sources/HDAirwaveCore`: tuner and guide clients, channel, guide and signal
  models. No UI, fully unit-tested.
- `Sources/VLCBridge`: a small C bridge that loads LibVLC 3 at runtime, the AC-4
  to AC-3 transport stream converter (`AC4Remux.c`), and the decoding helper it
  starts (`AC4Decoder.c`).
- `Sources/HDAirwave`: SwiftUI views, app state, windows and playback control.
- `scripts/build-app.py`: compiles, packages, draws the icon and signs the app.

Blocking playback calls run on one serial background queue; UI state lives on the
main actor. A generation counter drops results from channels you have already
switched away from.

## License

HDAirwave is released under the [MIT License](LICENSE). VLC, which the built app
loads or bundles, has its own licenses; see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) before distributing a built app.

HDAirwave is an independent open-source project. It is not affiliated with or
endorsed by SiliconDust. HDHomeRun is a trademark of SiliconDust USA, Inc.

References: [HDHomeRun HTTP API](https://info.hdhomerun.com/info/http_api),
[HDHomeRun guide API](https://github.com/Silicondust/documentation/wiki/Guide-API-Guide),
[LibVLC 3](https://videolan.videolan.me/vlc-3.0/).
