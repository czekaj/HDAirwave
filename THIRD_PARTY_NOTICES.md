# Third-party software

Airwave uses the public LibVLC 3 API. The default local build copies the VLC runtime
from your installed VLC.app into Airwave.app for personal use. The source project
does not contain VLC binaries or third-party source code.

VLC and its plugins are developed by the VideoLAN project and their respective
contributors. LibVLC is licensed under LGPL 2.1 or later. VLC plugins and their
dependencies have their own licenses, including GPL licenses. See the original
VLC distribution and the corresponding source for complete terms.

- VideoLAN: https://www.videolan.org/vlc/
- VLC source and licenses: https://code.videolan.org/videolan/vlc/-/tree/3.0.x
- Source archives: https://download.videolan.org/pub/videolan/vlc/
- LibVLC documentation: https://videolan.videolan.me/vlc-3.0/

Do not redistribute the bundled personal build without reviewing and fulfilling
the licenses of the VLC distribution and included components. An external-runtime
build is available with `python3 scripts/build-app.py --external-vlc`.

The HDHomeRun API implementation was written for this app using SiliconDust's
public HTTP documentation: https://info.hdhomerun.com/info/http_api

The hdHomerun-mcp project was consulted as an integration reference. No code from
that repository is included, and Airwave does not require an MCP server.
