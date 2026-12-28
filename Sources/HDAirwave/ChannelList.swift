import SwiftUI
import HDAirwaveCore

/// The channel list: a glass panel that floats beside the picture, as tall as the window.
struct ChannelList: View {
    static let width: CGFloat = 312
    @ObservedObject var model: AppModel
    let now: Date

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                ChannelSearch(model: model)
                ChannelFilterPicker(model: model)
                ConnectionNotice(model: model)
            }.padding(.horizontal, 12).padding(.top, 48).padding(.bottom, 4)   // below the window's buttons
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(model.visibleChannels) { channel in ChannelRow(model: model, channel: channel, now: now).id(channel.id) }
                    }.padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 10)
                    if model.visibleChannels.isEmpty { EmptyChannels(model: model).padding(.top, 24) }
                }
                .fadesAtTop()
                .onAppear { if let id = model.selectedChannel?.id { proxy.scrollTo(id, anchor: .center) } }
                .onChange(of: model.selectedChannel?.id) { _, id in
                    if let id { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) } }
                }
            }
        }
        .frame(width: Self.width)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .glassPanel(RoundedRectangle(cornerRadius: 20, style: .continuous), shade: 0.2)
    }
}

/// Station, number and what's on. The line shows how far along the program is.
private struct ChannelRow: View {
    @ObservedObject var model: AppModel
    let channel: Channel
    let now: Date
    @State private var hovered = false

    var body: some View {
        let program = model.guide.nowAndNext(channel, at: now).now
        let selected = model.selectedChannel?.id == channel.id
        let playing = selected && model.player.state.isActive
        Button { model.watch(channel) } label: {
            HStack(spacing: 12) {
                PlayableLogo(channel: channel, url: model.guide.logoURL(channel), offersPlay: hovered && !playing)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(channel.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        Text(channel.number).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.secondary).fixedSize()
                    }
                    HStack(spacing: 6) {
                        Text(program?.title ?? (channel.isProtected ? "Copy-protected" : "No listings")).lineLimit(1)
                            .foregroundStyle(program == nil ? Theme.tertiary : Theme.secondary)
                        Spacer(minLength: 0)
                        // Good reception goes without saying. The signal panel has the readings.
                        if let signal = channel.signal, signal.level != .good {
                            SignalBars(signal: signal, size: 11)
                                .help("Signal strength \(signal.strength)%, quality \(signal.quality)%, as your tuner last measured it")
                        }
                    }.font(.system(size: 12)).padding(.trailing, 22)   // room for the star
                    if let program {
                        ProgressLine(value: program.progress(at: now), height: 2, strength: selected ? 1 : 0.5).padding(.top, 3)
                    }
                }
            }.padding(.leading, 8).padding(.trailing, 12).frame(height: 62)
                .channelSurface(selected: selected, hovered: hovered)
        }
        .buttonStyle(.plain).disabled(channel.isProtected)
        .overlay(alignment: .trailing) { FavoriteButton(model: model, channel: channel, revealed: hovered).offset(y: program == nil ? 9 : 4).padding(.trailing, 5) }
        .onHover { hovered = $0 }
        .contextMenu { ChannelMenu(model: model, channel: channel) }
        .help(channel.isProtected ? "This channel is copy-protected (DRM). Watch it in the HDHomeRun app." : "Watch \(channel.name)")
        .accessibilityLabel("Watch \(channel.name), channel \(channel.number)")
        .accessibilityValue([program?.title, channel.signal.map { "Signal quality \($0.quality) percent" }].compactMap { $0 }.joined(separator: ", "))
    }
}
