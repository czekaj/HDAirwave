import SwiftUI
import HDAirwaveCore

struct Sidebar: View {
    @ObservedObject var model: AppModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            brand
            VStack(spacing: 4) {
                ForEach(ChannelFilter.allCases, id: \.self) { filter in
                    filterButton(filter)
                }
            }.padding(.horizontal, 14)
            searchField.padding(.horizontal, 18).padding(.top, 25).padding(.bottom, 14)
            channelList
            deviceFooter
        }
        .frame(width: 274).background(Theme.sidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(Theme.line).frame(width: 1) }
        .onChange(of: model.searchFocusRequest) { searchFocused = true }
    }

    private var brand: some View {
        HStack(spacing: 10) {
            HDAirwaveMark(size: 31)
            Text("HDAirwave").font(.system(size: 23, weight: .semibold, design: .rounded)).tracking(-0.9)
            Spacer()
        }.padding(.horizontal, 22).padding(.top, 48).padding(.bottom, 31)
    }

    private func filterButton(_ filter: ChannelFilter) -> some View {
        let active = model.filter == filter
        return Button {
            model.filter = filter
        } label: {
            HStack(spacing: 11) {
                Image(systemName: filter.symbol).font(.system(size: 14)).frame(width: 20)
                Text(filter.rawValue).font(.system(size: 12, weight: active ? .semibold : .medium))
                Spacer()
                if filter == .all && !model.channels.isEmpty {
                    Text("\(model.channels.count)").font(.system(size: 10, design: .monospaced))
                } else if filter == .favorites && !model.favoriteChannels.isEmpty {
                    Text("\(model.favoriteChannels.count)").font(.system(size: 10, design: .monospaced))
                }
            }.foregroundStyle(active ? Theme.accent : Theme.muted)
                .padding(.horizontal, 12).padding(.vertical, 11)
                .background(active ? Theme.accent.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.muted)
            TextField("Find a channel", text: $model.search).textFieldStyle(.plain)
                .font(.system(size: 12)).focused($searchFocused)
                .accessibilityLabel("Search channels")
            if model.search.isEmpty {
                Text("⌘ F").font(.system(size: 10)).foregroundStyle(Theme.muted.opacity(0.7))
            } else {
                Button { model.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }.padding(10).background(Color.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line) }
    }

    private var channelList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(model.visibleChannels) { channel in
                        ChannelRow(channel: channel, selected: model.selectedChannel?.id == channel.id,
                                   playing: model.player.state == .playing,
                                   favorite: model.library.isFavorite(channel),
                                   logoURL: model.guide.logoURL(channel), program: model.guide.nowAndNext(channel, at: Date()).now,
                                   watch: { model.watch(channel) }, favoriteAction: { model.toggleFavorite(channel) })
                            .id(channel.id)
                    }
                    if model.visibleChannels.isEmpty { emptyList }
                }.padding(.horizontal, 12).padding(.bottom, 16)
            }.onChange(of: model.selectedChannel?.id) { _, id in
                if let id { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) } }
            }
        }
    }

    private var emptyList: some View {
        VStack(spacing: 10) {
            Image(systemName: model.search.isEmpty ? model.filter.symbol : "magnifyingglass").font(.system(size: 22, weight: .light))
            Text(emptyMessage).font(.system(size: 12)).multilineTextAlignment(.center).lineSpacing(4)
        }.foregroundStyle(Theme.muted).padding(.horizontal, 20).padding(.top, 35).frame(maxWidth: .infinity)
    }

    private var emptyMessage: String {
        if !model.search.isEmpty { return "No channels match “\(model.search)”." }
        if model.filter == .favorites { return "No favorites yet. Select the star next to a channel to add it." }
        if model.filter == .recent { return "Channels you watch will appear here." }
        return "Connect your tuner to see your channels."
    }

    private var deviceFooter: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.04)).frame(width: 33, height: 33)
                Image(systemName: "externaldrive.connected.to.line.below").font(.system(size: 15)).foregroundStyle(Theme.muted)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(model.isDemo ? "Preview" : model.device?.name ?? "HDHomeRun").font(.system(size: 11, weight: .semibold)).lineLimit(1)
                HStack(spacing: 5) {
                    Circle().fill(model.connected ? Theme.accent : Theme.muted).frame(width: 4, height: 4)
                    Text(model.connectionLabel).font(.system(size: 10)).foregroundStyle(Theme.muted)
                }
            }
            Spacer(minLength: 0)
            IconButton(symbol: "gearshape", help: "Settings (⌘,)") { model.showingSettings = true }
        }.padding(18).background(Theme.background.opacity(0.4))
            .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

struct ChannelRow: View {
    let channel: Channel
    let selected: Bool
    let playing: Bool
    let favorite: Bool
    let logoURL: URL?
    let program: GuideProgram?
    let watch: () -> Void
    let favoriteAction: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 10) {
            Button(action: watch) {
                HStack(spacing: 11) {
                    ChannelLogo(channel: channel, url: logoURL, size: 39)
                    VStack(alignment: .leading, spacing: 5) {
                        // The number is always shown: a station logo alone doesn't say which channel it is.
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(channel.number).font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .foregroundStyle(selected ? Theme.accent : Theme.muted).fixedSize()
                            Text(channel.name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                                .foregroundStyle(selected ? Color.white : Color.white.opacity(0.80))
                        }
                        if program != nil || (selected && playing) || channel.isProtected || channel.isHD {
                          HStack(spacing: 5) {
                            if let program {
                                Text(program.title).lineLimit(1)
                            } else if selected && playing {
                                Image(systemName: "waveform").foregroundStyle(Theme.accent)
                                Text("Now playing").foregroundStyle(Theme.accent)
                            } else if channel.isProtected {
                                Image(systemName: "lock.fill")
                                Text("Copy-protected")
                            } else {
                                Text("HD")
                            }
                          }.font(.system(size: 9)).foregroundStyle(Theme.muted)
                        }
                    }
                    Spacer(minLength: 0)
                    if let signal = channel.signal {
                        SignalBars(signal: signal)
                            .help("Signal strength \(signal.strength)%, quality \(signal.quality)%, as your tuner last measured it")
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(channel.isProtected)
                .accessibilityLabel("Watch \(channel.name), channel \(channel.number)")
                .accessibilityValue(channel.signal.map { "Signal quality \($0.quality) percent" } ?? "")
                .help(channel.isProtected ? "This channel is copy-protected (DRM). Watch it in the HDHomeRun app." : "Watch \(channel.name)")
            Button(action: favoriteAction) {
                Image(systemName: favorite ? "star.fill" : "star")
                    .font(.system(size: 10)).foregroundStyle(favorite ? Theme.accent : Theme.muted)
                    .frame(width: 22, height: 30).contentShape(Rectangle())
            }.buttonStyle(.plain).opacity(favorite || hovered ? 1 : 0)
                .accessibilityLabel(favorite ? "Remove \(channel.name) from favorites" : "Add \(channel.name) to favorites")
        }.padding(.horizontal, 9).padding(.vertical, 7)
            .background(selected ? Color.white.opacity(0.055) : hovered ? Color.white.opacity(0.025) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .leading) {
                if selected { RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: 2, height: 22) }
            }
            .onHover { hovered = $0 }
            .contextMenu {
                Button("Watch channel", action: watch).disabled(channel.isProtected)
                Button(favorite ? "Remove from favorites" : "Add to favorites", action: favoriteAction)
            }
    }
}
