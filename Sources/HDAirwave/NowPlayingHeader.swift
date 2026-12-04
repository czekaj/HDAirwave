import SwiftUI
import HDAirwaveCore

struct NowPlayingHeader: View {
    @ObservedObject var model: AppModel
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            HStack(alignment: .center, spacing: 16) {
                if let channel = model.selectedChannel {
                    ChannelLogo(channel: channel, url: model.guide.logoURL(channel), size: 46)
                    programInfo(channel: channel, now: context.date)
                } else {
                    Text(model.channels.isEmpty ? "Not connected" : "No channel selected")
                        .font(.system(size: 25, weight: .medium)).tracking(-0.7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                controls
            }.frame(minHeight: 88).onChange(of: context.date) { _, date in model.guide.refreshIfNeeded(at: date) }
        }
    }

    private func programInfo(channel: Channel, now: Date) -> some View {
        let programs = model.guide.nowAndNext(channel, at: now)
        return VStack(alignment: .leading, spacing: 8) {
            // Without a listing the station name is the title, so the line above it is just the number.
            Text(programs.now == nil ? "Channel \(channel.number)" : "\(channel.name)  ·  \(channel.number)")
                .font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.muted)
            Text(programs.now?.title ?? channel.name).font(.system(size: 25, weight: .medium)).tracking(-0.7).lineLimit(1)
            if let program = programs.now {
                HStack(spacing: 9) {
                    Text("\(program.start.formatted(date: .omitted, time: .shortened)) – \(program.end.formatted(date: .omitted, time: .shortened))")
                    ProgressView(value: program.progress(at: now)).tint(Theme.accent).frame(width: 90)
                    Text("\(program.minutesRemaining(at: now)) min left").monospacedDigit()
                }.font(.system(size: 10)).foregroundStyle(Theme.muted)
            } else {
                Text(model.guide.loading ? "Loading program information…" : model.guide.enabled ? "No program information" : "Program guide is off")
                    .font(.system(size: 10)).foregroundStyle(Theme.muted)
            }
            if let next = programs.next {
                Text("Next · \(next.start.formatted(date: .omitted, time: .shortened)) · \(next.title)")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var controls: some View {
        HStack(spacing: 4) {
            Button { model.toggleGuide() } label: {
                Label(model.showingGuide ? "Player" : "Guide", systemImage: model.showingGuide ? "play.rectangle" : "rectangle.split.3x3")
                    .font(.system(size: 11, weight: .medium))
            }.buttonStyle(QuietButtonStyle(active: model.showingGuide)).help("Program guide (⌘G)")
            IconButton(symbol: "pip", help: model.miniPlayerVisible ? "Return to main window" : "Open Mini Player (⌘⇧P)", active: model.miniPlayerVisible) {
                if model.miniPlayerVisible { model.miniPlayer.restore() } else { model.miniPlayer.show() }
            }.disabled(model.selectedChannel == nil)
            IconButton(symbol: "sidebar.left", help: "Show or hide the channel list (⌘0)") { model.sidebarVisible.toggle() }
            IconButton(symbol: "pin", help: "Keep main window on top", active: model.alwaysOnTop) { model.alwaysOnTop.toggle() }
            IconButton(symbol: "arrow.up.left.and.arrow.down.right", help: "Enter full screen (F)") { model.toggleFullScreen() }
        }
    }
}
