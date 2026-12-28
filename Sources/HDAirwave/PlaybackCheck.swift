import AppKit
import IOKit.pwr_mgt

// An explicitly requested, entirely offline integration check. No tuner endpoints
// are used: AppModel supplies only the --sample file URL in this launch mode.
@MainActor
final class PlaybackCheck {
    let model: AppModel
    private var timer: Timer?
    private var stage = 0
    private var ticks = 0
    private var initialTime: Int64 = 0
    private var dragOrigin: NSPoint?
    private var miniChannel: String?
    private var report: [String: Any] = [:]
    private let started = Date()
    init(model: AppModel) { self.model = model }
    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.advance() }
        }
    }
    private func advance() {
        ticks += 1
        let args = ProcessInfo.processInfo.arguments
        if ticks > (args.contains("--require-mini-controls") ? 600 : args.contains("--require-drag") ? 240 : args.contains("--full-screen") ? 110 : 70) { finish(error: "Offline playback check timed out at stage \(stage)"); return }
        let player = model.player
        if let error = player.engineError { finish(error: error); return }
        switch stage {
        case 0:
            guard player.ready, let channel = model.channels.first else { return }
            if args.contains("--require-drag") {
                guard model.selectedChannel != nil else { return }
            } else { model.watch(channel) }
            stage = 1
        case 1:
            guard player.state == .playing, !player.resolution.isEmpty, player.elapsed > 1000 else { return }
            let audioCount = player.audioTracks.filter { $0.id >= 0 }.count
            guard audioCount > 0 else { return }
            if args.contains("--ac4") {
                // An ATSC 3.0 sample: its AC-4 audio must reach the player as converted AC-3.
                guard player.convertedAudioStreams >= 0 else { return }
                guard player.convertedAudioStreams > 0 else { finish(error: player.audioNotice ?? "No AC-4 stream converted"); return }
                report["convertedAudioStreams"] = player.convertedAudioStreams
            }
            report["video"] = player.resolution; report["audioTracks"] = audioCount
            report["playbackVerifiedSeconds"] = Date().timeIntervalSince(started)
            initialTime = player.elapsed; player.togglePause(); stage = 2
        case 2:
            guard player.state == .paused else { return }
            report["paused"] = true; player.togglePause(); stage = 3
        case 3:
            guard player.state == .playing, player.elapsed > initialTime + 500 else { return }
            report["resumed"] = true
            initialTime = player.elapsed
            model.miniPlayer.show(); stage = 4
        case 4:
            guard model.miniPlayerVisible, player.videoView.window === model.miniPlayer.window,
                  player.elapsed > initialTime + 500 else { return }
            guard model.miniPlayer.window?.level == .floating else { finish(error: "Mini player is not floating"); return }
            guard model.mainWindow?.isVisible == false else { finish(error: "Main window did not hide"); return }
            report["floatingMiniPlayer"] = true
            report["mainWindowHidden"] = true
            model.miniPlayer.restore(); stage = 5
        case 5:
            guard !model.miniPlayerVisible, player.videoView.window === model.mainWindow,
                  model.mainWindow?.isVisible == true,
                  player.elapsed > initialTime + 1000 else { return }
            report["restoredWithoutRetuning"] = true
            report["mainWindowRestored"] = true
            report["guidePrograms"] = model.guide.guide?.channels.first?.programs.count ?? 0
            model.changeChannel(1); stage = 6
        case 6:
            guard player.state == .playing, player.elapsed > 500 else { return }
            report["channelSwitch"] = model.selectedChannel?.number
            model.show(.guide); stage = 19
        case 7:
            guard player.engineVolume == 30, player.engineMuted else { return }
            report["muteAndVolume"] = true
            player.muted = false; stage = 8
        case 8:
            guard !player.engineMuted else { return }
            report["unmuted"] = true
            if args.contains("--full-screen"), report["displayAwakeInFullScreen"] == nil {
                guard !holdsDisplayAwake else { finish(error: "The display is held awake outside full screen"); return }
                model.toggleFullScreen(); stage = 15; return
            }
            if args.contains("--embedded-cc") {
                guard let track = player.subtitleTracks.first(where: { $0.id >= 0 }) else { return }
                report["broadcastCaptionTrack"] = track.name
                player.setCaptionsEnabled(true); stage = 10
            } else { model.stop(); stage = 9 }
        case 10:
            guard player.selectedSubtitle >= 0, player.subtitleTracks.contains(where: { $0.id >= 0 }) else { return }
            player.toggleCaptions(); stage = 11
        case 11:
            guard player.selectedSubtitle < 0 else { return }
            report["captionsDisabled"] = true
            player.toggleCaptions(); stage = 12
        case 12:
            guard player.selectedSubtitle >= 0 else { return }
            report["captionsEnabled"] = true
            model.miniPlayer.show(); dragOrigin = model.miniPlayer.window?.frame.origin
            miniChannel = model.selectedChannel?.number; stage = 13
        case 13:
            if player.selectedSubtitle >= 0, player.videoView.window === model.miniPlayer.window { report["captionsInMiniPlayer"] = true }
            if let original = dragOrigin, let current = model.miniPlayer.window?.frame.origin,
               hypot(current.x - original.x, current.y - original.y) > 24 {
                if report["nativeWindowDragging"] == nil { print("Offline check: Mini Player dragged successfully") }
                report["nativeWindowDragging"] = true
            }
            if args.contains("--require-mini-controls") {
                if player.engineMuted { report["miniMuteButton"] = true }
                if report["miniMuteButton"] as? Bool == true, !player.engineMuted { report["miniUnmuteButton"] = true }
                if player.state == .paused { report["miniPauseButton"] = true }
                if report["miniPauseButton"] as? Bool == true, player.state == .playing { report["miniResumeButton"] = true }
                if player.selectedSubtitle < 0 { report["miniCaptionsOff"] = true }
                if report["miniCaptionsOff"] as? Bool == true, player.selectedSubtitle >= 0 { report["miniCaptionsOn"] = true }
                if model.selectedChannel?.number != miniChannel { report["miniChannelButton"] = true }
                guard !model.miniPlayerVisible else { return }
                let checks = ["miniMuteButton", "miniUnmuteButton", "miniPauseButton", "miniResumeButton", "miniCaptionsOff", "miniCaptionsOn", "miniChannelButton", "nativeWindowDragging"]
                guard checks.allSatisfy({ report[$0] as? Bool == true }), model.mainWindow?.isVisible == true else {
                    finish(error: "Mini-player returned before all button and drag checks passed"); return
                }
                report["miniReturnButton"] = true
                model.miniPlayer.show(); stage = 14; return
            }
            if args.contains("--require-drag"), report["nativeWindowDragging"] as? Bool != true { return }
            model.miniPlayer.restore(); model.stop(); stage = 9
        case 14:
            guard model.miniPlayer.window == nil, player.state == .stopped, model.mainWindow?.isVisible == true else { return }
            report["miniCloseButton"] = true; stage = 9
        case 15:
            guard model.isFullScreen, player.state == .playing, holdsDisplayAwake else { return }
            report["displayAwakeInFullScreen"] = true
            player.togglePause(); stage = 16
        case 16:
            guard player.state == .paused, !holdsDisplayAwake else { return }
            report["displaySleepsWhenPaused"] = true
            player.togglePause(); stage = 17
        case 17:
            guard player.state == .playing, holdsDisplayAwake else { return }
            model.toggleFullScreen(); stage = 18
        case 18:
            guard !model.isFullScreen, !holdsDisplayAwake else { return }
            report["displaySleepsOutsideFullScreen"] = true; stage = 8
        case 19:
            guard drawsPicture else { return }
            report["pictureUnderGuide"] = true
            model.show(.watch); stage = 20
        case 20:
            guard drawsPicture else { return }
            report["pictureAfterGuide"] = true
            player.muted = true; player.volume = 30
            stage = 7
        case 9:
            guard player.state == .stopped else { return }
            report["stopped"] = true; finish(error: nil)
        default: break
        }
    }
    /// Whether the main window shows a picture where the video belongs, not black. The sample must not be black.
    private var drawsPicture: Bool {
        let video = model.player.videoView
        guard let window = model.mainWindow, video.window === window, video.bounds.width > 0,
              let capture = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.nominalResolution, .boundsIgnoreFraming]) else { return false }
        // Inset past the rounded corners, and above the controls that float over the picture.
        var area = video.convert(video.bounds, to: nil)
        area.origin.y = window.frame.height - area.maxY
        area = area.insetBy(dx: area.width * 0.1, dy: 0).divided(atDistance: area.height * 0.6, from: .minYEdge).slice
        let scale = CGFloat(capture.width) / window.frame.width
        guard let part = capture.cropping(to: area.applying(CGAffineTransform(scaleX: scale, y: scale))),
              let context = CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
        context.draw(part, in: CGRect(x: 0, y: 0, width: 16, height: 16))
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        return (0..<256).filter { pixels[$0] > 24 }.count > 64
    }
    /// Asks macOS whether this process is keeping the display, and so the screen saver and lock, from starting.
    private var holdsDisplayAwake: Bool {
        var result: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&result) == kIOReturnSuccess,
              let all = result?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return false }
        return (all[NSNumber(value: getpid())] ?? []).contains {
            [kIOPMAssertPreventUserIdleDisplaySleep, kIOPMAssertionTypeNoDisplaySleep].contains($0[kIOPMAssertionTypeKey] as? String ?? "")
        }
    }
    private func finish(error: String?) {
        timer?.invalidate(); timer = nil
        report["passed"] = error == nil; report["error"] = error
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            let args = ProcessInfo.processInfo.arguments
            let output: String
            if let index = args.firstIndex(of: "--report"), args.indices.contains(index + 1) { output = args[index + 1] }
            else { output = "/tmp/hdairwave-playback-check.json" }
            try? data.write(to: URL(fileURLWithPath: output))
        }
        NSApp.terminate(nil)
    }
}
