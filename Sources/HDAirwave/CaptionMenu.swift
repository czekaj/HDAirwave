import SwiftUI

/// Captions and sound choices for the channel, in one menu.
struct CaptionMenu: View {
    @ObservedObject var player: PlaybackController
    var body: some View {
        let captions = player.subtitleTracks.filter { $0.id >= 0 }
        let sound = player.audioTracks.filter { $0.id >= 0 }
        Menu {
            Section("Captions") {
                Toggle("Closed captions", isOn: Binding(get: { player.captionsPreferred }, set: { player.setCaptionsEnabled($0) }))
                ForEach(captions) { track in
                    choice(track.name, selected: player.selectedSubtitle == track.id) { player.selectTrack(track.id, subtitles: true) }
                }
                if captions.isEmpty { Text("This channel hasn't sent captions yet") }
            }
            if !sound.isEmpty {
                Section("Audio") {
                    ForEach(sound) { track in
                        choice(track.name, selected: player.selectedAudio == track.id) { player.selectTrack(track.id, subtitles: false) }
                    }
                }
            }
        } label: {
            Image(systemName: player.captionsPreferred ? "captions.bubble.fill" : "captions.bubble").font(.system(size: 15, weight: .medium)).frame(width: 18, height: 18)
        }.menuStyle(.button).buttonStyle(QuietButtonStyle(active: player.captionsPreferred)).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Captions and audio").accessibilityValue(player.captionsPreferred ? "Captions on" : "Captions off")
            .help(player.captionsPreferred ? "Captions and audio. Captions are on (C)" : "Captions and audio. Captions are off (C)")
    }

    @ViewBuilder private func choice(_ name: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if selected { Label(name, systemImage: "checkmark") } else { Text(name) }
        }
    }
}
