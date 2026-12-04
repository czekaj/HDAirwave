# Third-party software

HDAirwave's own source code is released under the MIT License (see `LICENSE`).
This repository contains no third-party binaries or source code. A built app
loads the software below at runtime.

## VLC / LibVLC

HDAirwave plays video through the public LibVLC 3 API. The default build copies
the VLC runtime from your installed VLC.app into HDAirwave.app for your own use.

VLC and its plugins are developed by the VideoLAN project and their contributors.
LibVLC is licensed under LGPL 2.1 or later. VLC plugins and their dependencies
have their own licenses, including GPL licenses.

- VideoLAN: https://www.videolan.org/vlc/
- VLC source and licenses: https://code.videolan.org/videolan/vlc/-/tree/3.0.x
- Source archives: https://download.videolan.org/pub/videolan/vlc/
- LibVLC documentation: https://videolan.videolan.me/vlc-3.0/

Do not redistribute a built app that bundles VLC without reviewing and meeting
the licenses of the VLC distribution and its components. Build with
`python3 scripts/build-app.py --external-vlc` for an app that contains no VLC files.

## HDHomeRun app audio decoder

For NextGen TV (ATSC 3.0) channels, HDAirwave loads the FFmpeg library inside the
installed HDHomeRun app (`/Applications/HDHomeRun.app`) at runtime to decode Dolby
AC-4 audio. That library is SiliconDust's LGPL build of FFmpeg. It is not included
in this repository or in a built HDAirwave.app, and HDAirwave works without it,
minus sound on those channels.

- FFmpeg: https://ffmpeg.org/

## HDHomeRun

HDAirwave talks to HDHomeRun tuners and the HDHomeRun guide service using
SiliconDust's public documentation:

- HTTP API: https://info.hdhomerun.com/info/http_api
- Guide API: https://github.com/Silicondust/documentation/wiki/Guide-API-Guide

HDHomeRun is a trademark of SiliconDust USA, Inc. HDAirwave is not affiliated with
or endorsed by SiliconDust.

The hdhomerun-mcp project (https://github.com/Knuckles-Team/hdhomerun-mcp) was
consulted as an integration reference. No code from it is included.
