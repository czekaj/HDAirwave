import SwiftUI

struct PlayerControls: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Theme.accent.opacity(model.player.state == .playing ? 0.65 : 0.15)).frame(height: 2)
            HStack(spacing: 16) {
                Button {
                    model.togglePlayback()
                } label: {
                    Image(systemName: model.player.state == .playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 15)).foregroundStyle(Theme.accent).frame(width: 32, height: 35)
                }.buttonStyle(.plain).disabled(model.player.state.isBusy)
                    .accessibilityLabel(model.player.state == .playing ? "Pause" : "Play").help("Play / pause (Space)")
                if let channel = model.selectedChannel {
                    // The header above the video names the channel; it is hidden in full screen.
                    if model.isFullScreen {
                        let program = model.guide.nowAndNext(channel, at: Date()).now
                        VStack(alignment: .leading, spacing: 5) {
                            Text(program?.title ?? channel.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            Text(program == nil ? "Channel \(channel.number)" : "\(channel.name)  ·  \(channel.number)")
                                .font(.system(size: 10)).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                    }
                    if !model.player.resolution.isEmpty {
                        Text(model.player.resolution).font(.system(size: 9)).foregroundStyle(Theme.muted)
                    }
                    Button { model.toggleFavorite(channel) } label: {
                        Image(systemName: model.library.isFavorite(channel) ? "star.fill" : "star")
                            .font(.system(size: 12)).foregroundStyle(model.library.isFavorite(channel) ? Theme.accent : Theme.muted)
                    }.buttonStyle(.plain).accessibilityLabel(model.library.isFavorite(channel) ? "Remove from favorites" : "Add to favorites")
                }
                Spacer(minLength: 5)
                if model.player.state == .paused {
                    StatusPill(text: "PAUSED", color: Theme.muted)
                } else if model.player.state == .playing {
                    StatusPill(text: model.isDemo ? "SAMPLE" : "LIVE")
                }
                if let channel = model.selectedChannel { SignalButton(monitor: model.signal, channel: channel, showing: $model.showingSignal) }
                volumeControls
                trackMenu
                CaptionMenu(player: model.player)
                IconButton(symbol: "pip", help: "Open Mini Player (⌘⇧P)", active: model.miniPlayerVisible) {
                    if model.miniPlayerVisible { model.miniPlayer.restore() } else { model.miniPlayer.show() }
                }
                IconButton(symbol: "stop.fill", help: "Stop (⌘.)") { model.stop() }
                if model.isFullScreen {
                    IconButton(symbol: "arrow.down.right.and.arrow.up.left", help: "Exit full screen (F)") { model.toggleFullScreen() }
                }
            }.padding(.horizontal, 17).padding(.vertical, 15)
        }.background(Color(hex: 0x191D20).opacity(model.isFullScreen ? 0.9 : 1))   // over the video in full screen
    }

    private var volumeControls: some View {
        HStack(spacing: 4) {
            IconButton(symbol: model.player.muted || model.player.volume == 0 ? "speaker.slash" : "speaker.wave.2",
                       help: model.player.muted ? "Unmute (M)" : "Mute (M)", active: model.player.muted) { model.player.muted.toggle() }
            Slider(value: Binding(get: { model.player.volume }, set: { model.player.volume = $0 }), in: 0...100)
                .controlSize(.mini).tint(Theme.accent).frame(width: 65)
                .accessibilityLabel("Volume")
        }
    }

    private var trackMenu: some View {
        Menu {
            Section("Audio") {
                ForEach(model.player.audioTracks) { track in
                    Button { model.player.selectTrack(track.id, subtitles: false) } label: {
                        if track.id == model.player.selectedAudio { Label(track.name, systemImage: "checkmark") }
                        else { Text(track.name) }
                    }
                }
                if model.player.audioTracks.isEmpty { Text("No audio tracks available") }
            }
        } label: { Image(systemName: "headphones").font(.system(size: 15)).foregroundStyle(Theme.muted) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(width: 25)
            .accessibilityLabel("Audio tracks").help("Audio tracks")
    }
}
