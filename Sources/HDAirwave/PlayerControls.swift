import SwiftUI
import HDAirwaveCore

/// The controls that lie over the picture while the pointer is in use, the same in
/// the window and in full screen. Full screen adds the program's name.
struct PlayerControls: View {
    @ObservedObject var model: AppModel
    let channel: Channel
    let now: Date

    var body: some View {
        HStack(spacing: 6) {
            // A stopped or failed channel has its own button in the middle of the picture.
            if model.player.state.isActive { PlayButton(model: model) }
            VolumeControl(player: model.player)
            if model.isFullScreen { ProgramName(model: model, channel: channel, now: now).padding(.leading, 12) }
            Spacer(minLength: 12)
            SignalButton(monitor: model.signal, channel: channel, resolution: model.player.resolution, showing: $model.showingSignal)
            CaptionMenu(player: model.player)
            IconButton(symbol: "pip.enter", help: "Open Mini Player (⌘⇧P)") { model.miniPlayer.show() }
            IconButton(symbol: model.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                       help: model.isFullScreen ? "Exit full screen (F)" : "Full screen (F)") { model.toggleFullScreen() }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .glassPanel(Capsule(style: .circular))
        .frame(maxWidth: model.isFullScreen ? 900 : 480)
        .padding(model.isFullScreen ? 32 : 16)
        .frame(maxWidth: .infinity)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
    }
}

/// Below On Now and the guide: the picture goes on here, small. Selecting it
/// returns to it.
struct NowPlayingBar: View {
    @ObservedObject var model: AppModel
    let channel: Channel
    let now: Date
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        HStack(spacing: 14) {
            Button { model.screen = .watch } label: {
                HStack(spacing: 14) {
                    VideoView(surface: model.player.videoView, active: !model.miniPlayerVisible)
                        .frame(width: 114, height: 64).background(Color.black)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    ProgramName(model: model, channel: channel, now: now)
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Go to the picture (⌘3)").accessibilityLabel("Go to the picture")
            PlayButton(model: model)
            VolumeControl(player: model.player)
        }
        .padding(.leading, 9).padding(.trailing, 14).padding(.vertical, 9)
        .glassPanel(shape)
        .frame(maxWidth: 680).padding(.horizontal, 24).padding(.vertical, 14)
    }
}

private struct ProgramName: View {
    @ObservedObject var model: AppModel
    let channel: Channel
    let now: Date
    var body: some View {
        let program = model.guide.nowAndNext(channel, at: now).now
        VStack(alignment: .leading, spacing: 3) {
            Text(program?.title ?? channel.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            HStack(spacing: 10) {
                Text(program == nil ? "Channel \(channel.number)" : "\(channel.number) \(channel.name)").lineLimit(1)
                if let program { Text(program.timeLeft(at: now)).fixedSize() }
            }.font(.system(size: 12)).foregroundStyle(Theme.secondary)
        }.accessibilityElement(children: .combine)
    }
}

private struct PlayButton: View {
    @ObservedObject var model: AppModel
    var body: some View {
        let playing = model.player.state == .playing
        IconButton(symbol: playing ? "pause.fill" : "play.fill", help: playing ? "Pause (Space)" : "Play (Space)") { model.togglePlayback() }
            .disabled(model.player.state.isBusy)
    }
}

private struct VolumeControl: View {
    @ObservedObject var player: PlaybackController
    var body: some View {
        HStack(spacing: 4) {
            IconButton(symbol: player.muted || player.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                       help: player.muted ? "Unmute (M)" : "Mute (M)", active: player.muted) { player.muted.toggle() }
            Slider(value: $player.volume, in: 0...100).controlSize(.mini).frame(width: 84).accessibilityLabel("Volume")
        }
    }
}
