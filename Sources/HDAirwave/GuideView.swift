import SwiftUI
import HDAirwaveCore

/// Every channel's programs over three hours. The time now is marked above, and each
/// program that's on is filled as far as it has run.
struct GuideView: View {
    @ObservedObject var model: AppModel
    let now: Date
    @State private var window = GuideWindow(containing: Date())
    private var atNow: Bool { window == GuideWindow(containing: now) }

    var body: some View {
        VStack(spacing: 0) {
            if let guide = model.guide.guide {
                BrowseHeader(model: model) { timeControls }
                if let error = model.guide.error {
                    HStack {
                        Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                        Spacer()
                        Button("Try again") { model.guide.refresh(start: window.start) }
                    }.font(.system(size: 12)).padding(.horizontal, 24).padding(.bottom, 10)
                }
                timeline
                rows(guide)
            } else { emptyGuide }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: now) { before, now in
                // A guide left open on what's on now stays there.
                if window == GuideWindow(containing: before) { window = GuideWindow(containing: now) }
            }
    }

    private var timeControls: some View {
        HStack(spacing: 10) {
            if model.guide.loading { ProgressView().controlSize(.small) }
            HStack(spacing: 0) {
                step("chevron.left", help: "Three hours earlier") { shift(-1) }
                Button { window = GuideWindow(containing: Date()); model.guide.refresh(start: window.start) } label: {
                    Text("Now").font(.system(size: 12, weight: .semibold)).foregroundStyle(atNow ? Color.black : .white)
                        .padding(.horizontal, 14).frame(maxHeight: .infinity)
                        .background { if atNow { Capsule().fill(Color.white.opacity(0.94)) } }.contentShape(Capsule())
                }.buttonStyle(.plain).help("Go to what's on now").accessibilityAddTraits(atNow ? .isSelected : [])
                step("chevron.right", help: "Three hours later") { shift(1) }
            }.padding(3).frame(height: 32).glassPanel(Capsule(style: .circular), shade: 0.1)
        }
    }
    private func step(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).frame(width: 34).frame(maxHeight: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
    private func shift(_ direction: Int) {
        window.move(direction)
        model.guide.refresh(start: window.start)
    }

    /// The date, the half hours, and the time now.
    private var timeline: some View {
        HStack(spacing: 0) {
            Text(window.start.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                .font(.system(size: 13, weight: .semibold)).lineLimit(1).frame(width: GuideRow.channelWidth, alignment: .leading)
            GeometryReader { geometry in
                let showsNow = now >= window.start && now < window.end, markerWidth: CGFloat = 70
                let x = window.fraction(for: now) * geometry.size.width
                let marker = min(max(x - markerWidth / 2, 0), geometry.size.width - markerWidth)
                ForEach(0..<6) { index in
                    let position = geometry.size.width / 6 * Double(index)
                    Text(time(window.start.addingTimeInterval(Double(index) * 1800)))
                        .font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(Theme.secondary)
                        .frame(maxHeight: .infinity).offset(x: position)
                        .opacity(showsNow && position < marker + markerWidth + 6 && position + 60 > marker ? 0 : 1)
                }
                if showsNow {
                    Text(time(now)).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(.black)
                        .frame(width: markerWidth, height: 22).background(.white, in: Capsule())
                        .frame(maxHeight: .infinity).offset(x: marker).accessibilityLabel("Now, \(time(now))")
                }
            }
        }.frame(height: 30).padding(.horizontal, 24)
    }
    private func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    private func rows(_ guide: ProgramGuide) -> some View {
        ScrollView {
            LazyVStack(spacing: GuideRow.gap) {
                ForEach(model.visibleChannels) { channel in
                    GuideRow(model: model, channel: channel, station: guide.channel(for: channel), window: window, now: now)
                }
            }.padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 24)
            if model.visibleChannels.isEmpty { EmptyChannels(model: model).padding(.top, 60) }
        }.fadesAtTop(8)
    }

    private var emptyGuide: some View {
        VStack(spacing: 14) {
            if model.guide.loading { ProgressView() }
            Text(model.guide.loading ? "Loading the program guide…" : model.guide.enabled ? "No listings" : "The program guide is off").font(Theme.display(24))
            if !model.guide.loading {
                Text(model.guide.error ?? (model.guide.enabled ? "Load the listings again to see what's on now and next." : "Turn it on in Settings to see what's on now and next."))
                    .font(.system(size: 13)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center).lineSpacing(3).frame(maxWidth: 380)
                Group {
                    if model.guide.enabled { Button("Try again") { model.guide.refresh(start: window.start) } }
                    else { Button("Open Settings") { model.showingSettings = true } }
                }.buttonStyle(PrimaryButtonStyle()).padding(.top, 8)
            }
        }.padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct GuideRow: View {
    static let channelWidth: CGFloat = 220, height: CGFloat = 62, gap: CGFloat = 6
    @ObservedObject var model: AppModel
    let channel: Channel
    let station: GuideChannel?
    let window: GuideWindow
    let now: Date
    @State private var hovered = false

    var body: some View {
        let selected = model.selectedChannel?.id == channel.id && model.player.state.isActive
        HStack(spacing: 0) {
            Button { model.watch(channel) } label: {
                HStack(spacing: 12) {
                    PlayableLogo(channel: channel, url: model.guide.logoURL(channel), offersPlay: hovered && !selected)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(channel.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        Text(channel.number).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.secondary)
                    }
                    Spacer(minLength: 24)   // room for the star
                }.padding(.horizontal, 8).frame(width: Self.channelWidth - 6, height: Self.height)
                    .channelSurface(selected: selected, hovered: hovered)
            }
            .buttonStyle(.plain).disabled(channel.isProtected)
            .overlay(alignment: .trailing) { FavoriteButton(model: model, channel: channel, revealed: hovered).padding(.trailing, 5) }
            .onHover { hovered = $0 }
            .contextMenu { ChannelMenu(model: model, channel: channel) }
            .help(channel.isProtected ? "This channel is copy-protected (DRM). Watch it in the HDHomeRun app." : "Watch \(channel.name)")
            .accessibilityLabel("Watch \(channel.name), channel \(channel.number)")
            .padding(.leading, -8).frame(width: Self.channelWidth, alignment: .leading)
            GeometryReader { geometry in
                let programs = station?.programs.filter { window.includes($0) } ?? []
                ZStack(alignment: .topLeading) {
                    if programs.isEmpty {
                        Text("No listings").font(.system(size: 12)).foregroundStyle(Theme.tertiary).padding(.leading, 14)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                            .background(Theme.fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    ForEach(programs) { program in
                        let x = window.fraction(for: program.start) * geometry.size.width
                        let end = window.fraction(for: program.end) * geometry.size.width
                        GuideCell(model: model, channel: channel, program: program, window: window, now: now, watching: selected,
                                  width: max(1, end - x - Self.gap), elapsed: window.fraction(for: now) * geometry.size.width - x)
                            .offset(x: x)
                    }
                }
            }.frame(height: Self.height)
        }
    }
}

private struct GuideCell: View {
    @ObservedObject var model: AppModel
    let channel: Channel
    let program: GuideProgram
    let window: GuideWindow
    let now: Date
    let watching: Bool
    let width: CGFloat
    /// How far across the cell the time now is.
    let elapsed: CGFloat
    @State private var hovered = false
    @State private var showingDetails = false

    var body: some View {
        let live = program.isOnAir(at: now), before = program.start < window.start, after = program.end > window.end
        // An end that runs past the hours shown is cut square.
        let left: CGFloat = before ? 3 : 12, right: CGFloat = after ? 3 : 12
        let shape = UnevenRoundedRectangle(topLeadingRadius: left, bottomLeadingRadius: left, bottomTrailingRadius: right, topTrailingRadius: right, style: .continuous)
        Button { showingDetails = true } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    if before { Image(systemName: "chevron.left").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.secondary).accessibilityLabel("Started earlier") }
                    Text(program.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                }
                HStack(spacing: 5) {
                    if let genre = Genre(program.categories) { Image(systemName: genre.symbol).font(.system(size: 10)).foregroundStyle(genre.color) }
                    Text(program.episodeTitle ?? program.categories.first ?? program.start.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1)
                }
            }
            .padding(.horizontal, width < 60 ? 6 : 14).opacity(width < 34 ? 0 : 1)
            .frame(width: width, height: GuideRow.height, alignment: .leading)
            .background {
                ZStack(alignment: .leading) {
                    Color.white.opacity((live ? 0.12 : 0.07) + (hovered || showingDetails ? 0.08 : 0))
                    if live { Color.white.opacity(0.15).frame(width: min(width, max(0, elapsed))) }
                }
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(Color.white.opacity(watching && live ? 0.9 : 0), lineWidth: 2) }
            .contentShape(shape)
        }
        .buttonStyle(.plain).onHover { hovered = $0 }
        .help("\(program.title), \(program.start.formatted(date: .omitted, time: .shortened)) to \(program.end.formatted(date: .omitted, time: .shortened))")
        .accessibilityValue(live ? "On now, \(program.timeLeft(at: now))" : "")
        .popover(isPresented: $showingDetails, arrowEdge: .bottom) {
            ProgramDetails(model: model, channel: channel, program: program, now: now) { showingDetails = false }
        }
    }
}

/// Opens beside the program in the guide.
struct ProgramDetails: View {
    @ObservedObject var model: AppModel
    let channel: Channel
    let program: GuideProgram
    let now: Date
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ProgramPicture(channel: channel, artwork: program.artworkURL, logo: model.guide.logoURL(channel)).frame(height: 202)
            VStack(alignment: .leading, spacing: 8) {
                Text(program.title).font(Theme.display(20)).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    Text("\(channel.number) \(channel.name)").fontWeight(.semibold)
                    Text("\(program.start.formatted(.dateTime.weekday(.abbreviated).hour().minute())) to \(program.end.formatted(date: .omitted, time: .shortened))")
                }.font(.system(size: 12)).monospacedDigit().lineLimit(1)
                if program.isOnAir(at: now) {
                    HStack(spacing: 10) {
                        ProgressLine(value: program.progress(at: now))
                        Text(program.timeLeft(at: now)).font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize()
                    }
                }
                if let episode = program.episodeTitle {
                    Text([program.episodeNumber, episode].compactMap { $0 }.joined(separator: " ")).font(.system(size: 13, weight: .medium))
                }
                if let synopsis = program.synopsis {
                    Text(synopsis).font(.system(size: 13)).foregroundStyle(Theme.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                }
                Button { close(); model.watch(channel) } label: { Label("Watch \(channel.name)", systemImage: "play.fill").lineLimit(1).frame(maxWidth: .infinity) }
                    .buttonStyle(PrimaryButtonStyle()).disabled(channel.isProtected).padding(.top, 8)
            }.padding(18)
        }.frame(width: 360).foregroundStyle(.white).tint(.white).preferredColorScheme(.dark)
    }
}
