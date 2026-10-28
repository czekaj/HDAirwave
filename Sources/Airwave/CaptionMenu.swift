import SwiftUI

struct CaptionMenu: View {
    @ObservedObject var player: PlaybackController
    var body: some View {
        Menu {
            Toggle("Closed captions", isOn: Binding(get: { player.captionsPreferred }, set: { player.setCaptionsEnabled($0) }))
            Divider()
            ForEach(player.subtitleTracks.filter { $0.id >= 0 }) { track in
                Button { player.selectTrack(track.id, subtitles: true) } label: {
                    if player.selectedSubtitle == track.id { Label(track.name, systemImage: "checkmark") }
                    else { Text(track.name) }
                }
            }
            if player.subtitleTracks.allSatisfy({ $0.id < 0 }) {
                Text("No caption data detected from this channel yet")
            }
        } label: {
            Text("CC").font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(player.captionsPreferred ? Theme.accent : Theme.muted)
                .frame(width: 29, height: 27)
                .background(player.captionsPreferred ? Theme.accent.opacity(0.12) : Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Closed captions and subtitles")
            .help(player.captionsPreferred ? "Closed captions on (C)" : "Closed captions off (C)")
    }
}
