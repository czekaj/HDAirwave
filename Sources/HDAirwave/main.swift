import Foundation
import VLCBridge

// NextGen TV sound is decoded in a second copy of this program, started with
// --ac4-decoder, so a fault in the decoder can't close the app. That copy decodes
// and exits here, before any window or app state exists.
if CommandLine.arguments.contains("--ac4-decoder") {
    exit(aw_audio_helper_main())
}

HDAirwaveApp.main()
