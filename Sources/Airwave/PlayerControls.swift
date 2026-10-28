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
                    VStack(alignment: .leading, spacing: 5) {
                        Text(channel.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        HStack(spacing: 7) {
                            Text("Channel \(channel.number)")
                            if !model.player.resolution.isEmpty { Text("·"); Text(model.player.resolution) }
                        }.font(.system(size: 9)).foregroundStyle(Theme.muted)
                    }
                    Button { model.toggleFavorite(channel) } label: {
                        Image(systemName: model.library.isFavorite(channel) ? "star.fill" : "star")
                            .font(.system(size: 12)).foregroundStyle(model.library.isFavorite(channel) ? Theme.accent : Theme.muted)
                    }.buttonStyle(.plain).accessibilityLabel("Toggle favorite")
                }
                Spacer(minLength: 5)
                if model.player.state == .paused {
                    StatusPill(text: "PAUSED", color: Theme.muted)
                } else if model.player.state == .playing {
                    StatusPill(text: model.isDemo ? "SAMPLE" : "LIVE")
                }
                volumeControls
                trackMenu
                IconButton(symbol: "pip", help: "Floating mini-player (⌘⇧P)", active: model.miniPlayerVisible) {
                    if model.miniPlayerVisible { model.miniPlayer.restore() } else { model.miniPlayer.show() }
                }
                IconButton(symbol: "stop.fill", help: "Stop and release tuner (⌘.)") { model.stop() }
                if model.isFullScreen {
                    IconButton(symbol: "arrow.down.right.and.arrow.up.left", help: "Exit full screen (F)") { model.toggleFullScreen() }
                }
            }.padding(.horizontal, 17).padding(.vertical, 15)
        }.background(Color(hex: 0x191D20))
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
            Section("Subtitles & closed captions") {
                ForEach(model.player.subtitleTracks) { track in
                    Button { model.player.selectTrack(track.id, subtitles: true) } label: {
                        if track.id == model.player.selectedSubtitle { Label(track.name, systemImage: "checkmark") }
                        else { Text(track.name) }
                    }
                }
                if model.player.subtitleTracks.isEmpty { Text("No captions in this stream") }
            }
        } label: { Image(systemName: "captions.bubble").font(.system(size: 15)).foregroundStyle(Theme.muted) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(width: 25)
            .accessibilityLabel("Audio and captions").help("Audio and captions")
    }
}
