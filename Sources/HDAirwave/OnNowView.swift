import SwiftUI
import HDAirwaveCore

/// Every channel as a picture of what it's showing. The first screen after connecting.
struct OnNowView: View {
    @ObservedObject var model: AppModel
    let now: Date
    var body: some View {
        VStack(spacing: 0) {
            BrowseHeader(model: model) { EmptyView() }
            ScrollView {
                if model.visibleChannels.isEmpty { EmptyChannels(model: model).padding(.top, 90) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 244, maximum: 420), spacing: 20)], alignment: .leading, spacing: 26) {
                    ForEach(model.visibleChannels) { channel in OnNowCard(model: model, channel: channel, now: now) }
                }.padding(.horizontal, 24).padding(.top, 12).padding(.bottom, 28)
            }.fadesAtTop()
        }
    }
}

private struct OnNowCard: View {
    @ObservedObject var model: AppModel
    let channel: Channel
    let now: Date
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let program = model.guide.nowAndNext(channel, at: now).now
        let watching = model.selectedChannel?.id == channel.id && model.player.state.isActive
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Button { model.watch(channel) } label: {
            VStack(alignment: .leading, spacing: 10) {
                ProgramPicture(channel: channel, artwork: program?.artworkURL, logo: model.guide.logoURL(channel))
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay(alignment: .bottom) {
                        if let program {
                            ProgressLine(value: program.progress(at: now)).padding(12)
                                .background(LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom))
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        if watching { badge("Watching", symbol: "play.fill") }
                        else if channel.isProtected { badge("Copy-protected", symbol: "lock.fill") }
                    }
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(Color.white.opacity(watching ? 0.95 : hovered ? 0.5 : 0.1), lineWidth: watching ? 2 : 1) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(program?.title ?? channel.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 6) {
                        Text(channel.number).fontWeight(.semibold).monospacedDigit()
                        if program != nil { Text(channel.name).lineLimit(1) }
                        Spacer(minLength: 4)
                        if let program { Text(program.timeLeft(at: now)).fixedSize() }
                    }.font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }.padding(.horizontal, 2)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(channel.isProtected).opacity(channel.isProtected ? 0.55 : 1)
        .accessibilityLabel("Watch \(program.map { "\($0.title) on " } ?? "")\(channel.name), channel \(channel.number)")
        .help(channel.isProtected ? "This channel is copy-protected (DRM). Watch it in the HDHomeRun app." : "Watch \(channel.name)")
        .overlay(alignment: .topTrailing) { FavoriteButton(model: model, channel: channel, revealed: hovered).padding(6) }
        .scaleEffect(hovered && !reduceMotion && !channel.isProtected ? 1.02 : 1)
        .animation(.easeOut(duration: 0.16), value: hovered)
        .onHover { hovered = $0 }
        .contextMenu { ChannelMenu(model: model, channel: channel) }
    }

    private func badge(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.black)
            .padding(.horizontal, 9).padding(.vertical, 5).background(.white, in: Capsule()).padding(10)
    }
}

/// The star. Favorites always show it; other channels show it under the pointer.
struct FavoriteButton: View {
    @ObservedObject var model: AppModel
    let channel: Channel
    let revealed: Bool
    var body: some View {
        let favorite = model.library.isFavorite(channel)
        Button { model.toggleFavorite(channel) } label: {
            Image(systemName: favorite ? "star.fill" : "star").font(.system(size: 12, weight: .semibold))
                .shadow(color: .black.opacity(0.6), radius: 3).frame(width: 26, height: 26).contentShape(Rectangle())
        }.buttonStyle(.plain).opacity(favorite || revealed ? 1 : 0)
            .help(favorite ? "Remove from favorites" : "Add to favorites")
            .accessibilityLabel(favorite ? "Remove \(channel.name) from favorites" : "Add \(channel.name) to favorites")
    }
}

struct ChannelMenu: View {
    @ObservedObject var model: AppModel
    let channel: Channel
    var body: some View {
        Button("Watch \(channel.name)") { model.watch(channel) }.disabled(channel.isProtected)
        Button(model.library.isFavorite(channel) ? "Remove from Favorites" : "Add to Favorites") { model.toggleFavorite(channel) }
    }
}

/// Which channels to show, above On Now and the guide.
struct BrowseHeader<Trailing: View>: View {
    @ObservedObject var model: AppModel
    @ViewBuilder let trailing: Trailing
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                ChannelFilterPicker(model: model).frame(width: 240)
                ChannelSearch(model: model).frame(width: 220)
                Spacer(minLength: 0)
                trailing
            }
            ConnectionNotice(model: model)
        }.padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 8)
    }
}

/// Shown over a channel list that can no longer be refreshed from the tuner.
struct ConnectionNotice: View {
    @ObservedObject var model: AppModel
    var body: some View {
        if let error = model.connectionError, !model.channels.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                Button("Try again") { model.refresh() }.disabled(model.connecting)
            }.font(.system(size: 12)).padding(12).background(Theme.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

struct EmptyChannels: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: model.search.isEmpty ? model.filter.symbol : "magnifyingglass").font(.system(size: 26))
            Text(message).font(.system(size: 13)).multilineTextAlignment(.center).lineSpacing(3)
            if !model.search.isEmpty, model.filter != .all {
                Button("Search all channels") { model.filter = .all }.padding(.top, 4)
            }
        }.foregroundStyle(Theme.secondary).padding(20).frame(maxWidth: .infinity)
    }
    private var message: String {
        if !model.search.isEmpty {
            switch model.filter {
            case .favorites: return "No favorites match “\(model.search)”."
            case .recent: return "No recent channels match “\(model.search)”."
            case .all: return "No channels match “\(model.search)”."
            }
        }
        switch model.filter {
        case .favorites: return "No favorites yet. Point at a channel and select its star to add it."
        case .recent: return "Channels you watch will appear here."
        case .all: return "Your tuner has no channels. Scan for channels in the HDHomeRun app, then choose Refresh Channels from the Channels menu."
        }
    }
}

/// Finds channels by name or number, in every place that lists them.
struct ChannelSearch: View {
    @ObservedObject var model: AppModel
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary)
            TextField("Find a channel", text: $model.search).textFieldStyle(.plain)
                .font(.system(size: 13)).focused($focused).accessibilityLabel("Find a channel")
                .onExitCommand { model.search = ""; focused = false }
            if !model.search.isEmpty {
                Button { model.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondary) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }.padding(.horizontal, 12).frame(height: 32).glassPanel(Capsule(style: .circular), shade: 0.1).help("Find a channel (⌘F)")
            .onChange(of: model.searchFocusRequest) { focused = true }
    }
}

struct ChannelFilterPicker: View {
    @ObservedObject var model: AppModel
    @Namespace private var marker
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        HStack(spacing: 0) {
            ForEach(ChannelFilter.allCases, id: \.self) { filter in
                let selected = model.filter == filter
                Button { model.filter = filter } label: {
                    Text(filter.shortName).font(.system(size: 12, weight: .semibold)).foregroundStyle(selected ? Color.black : Theme.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background { if selected { Capsule().fill(Color.white.opacity(0.94)).matchedGeometryEffect(id: "marker", in: marker) } }
                        .contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: model.filter)
        .padding(3).frame(height: 32).glassPanel(Capsule(style: .circular), shade: 0.1)
        .accessibilityElement(children: .contain).accessibilityLabel("Channels to show")
    }
}
