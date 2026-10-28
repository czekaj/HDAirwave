import AppKit

// An explicitly requested, entirely offline integration check. No tuner endpoints
// are used: AppModel supplies only the --sample file URL in this launch mode.
@MainActor
final class PlaybackCheck {
    let model: AppModel
    private var timer: Timer?
    private var stage = 0
    private var ticks = 0
    private var initialTime: Int64 = 0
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
        if ticks > 70 { finish(error: "Offline playback check timed out at stage \(stage)"); return }
        let player = model.player
        if let error = player.engineError { finish(error: error); return }
        switch stage {
        case 0:
            guard player.ready, let channel = model.channels.first else { return }
            model.watch(channel); stage = 1
        case 1:
            guard player.state == .playing, !player.resolution.isEmpty, player.elapsed > 1000 else { return }
            let audioCount = player.audioTracks.filter { $0.id >= 0 }.count
            guard audioCount > 0 else { return }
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
            report["floatingMiniPlayer"] = true
            model.miniPlayer.restore(); stage = 5
        case 5:
            guard !model.miniPlayerVisible, player.videoView.window === model.mainWindow,
                  player.elapsed > initialTime + 1000 else { return }
            report["restoredWithoutRetuning"] = true
            report["guidePrograms"] = model.guide.guide?.channels.first?.programs.count ?? 0
            model.changeChannel(1); stage = 6
        case 6:
            guard player.state == .playing, player.elapsed > 500 else { return }
            report["channelSwitch"] = model.selectedChannel?.number
            player.muted = true; player.volume = 30
            stage = 7
        case 7:
            guard player.engineVolume == 30, player.engineMuted else { return }
            report["muteAndVolume"] = true
            player.muted = false; stage = 8
        case 8:
            guard !player.engineMuted else { return }
            report["unmuted"] = true
            model.stop(); stage = 9
        case 9:
            guard player.state == .stopped else { return }
            report["stopped"] = true; finish(error: nil)
        default: break
        }
    }
    private func finish(error: String?) {
        timer?.invalidate(); timer = nil
        report["passed"] = error == nil; report["error"] = error
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            let args = ProcessInfo.processInfo.arguments
            let output: String
            if let index = args.firstIndex(of: "--report"), args.indices.contains(index + 1) { output = args[index + 1] }
            else { output = "/tmp/airwave-playback-check.json" }
            try? data.write(to: URL(fileURLWithPath: output))
        }
        NSApp.terminate(nil)
    }
}
