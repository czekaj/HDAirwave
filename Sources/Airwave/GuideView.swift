import SwiftUI
import AirwaveCore

struct GuideView: View {
    @ObservedObject var model: AppModel
    @State private var window = GuideWindow(containing: Date())
    @State private var selected: ProgramSelection?
    var body: some View {
        VStack(spacing: 0) {
            toolbar
            if let guide = model.guide.guide {
                grid(guide)
            } else { emptyGuide }
            if let error = model.guide.error, model.guide.guide != nil {
                HStack {
                    Label(error, systemImage: "exclamationmark.circle").font(.system(size: 11)).foregroundStyle(Color(hex: 0xF3BC9B))
                    Spacer()
                    Button("Try again") { model.guide.refresh(start: window.start) }.font(.system(size: 11))
                }.padding(14).background(Theme.panel)
            }
        }.background(Theme.sidebar.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line) }
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .sheet(item: $selected) { selection in ProgramDetails(model: model, selection: selection) }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Program guide").font(.system(size: 15, weight: .semibold))
                Text(model.isDemo ? "Sample listings · local preview" : "HDHomeRun · \(window.start.formatted(date: .abbreviated, time: .omitted))")
                    .font(.system(size: 10)).foregroundStyle(Theme.muted)
            }
            Spacer()
            if model.guide.loading { ProgressView().controlSize(.small) }
            Button("Now") {
                window = GuideWindow(containing: Date())
                model.guide.refresh(start: window.start)
            }.font(.system(size: 11)).buttonStyle(.plain).foregroundStyle(Theme.accent).padding(.horizontal, 7)
            IconButton(symbol: "chevron.left", help: "Previous three hours") { shift(-1) }
            IconButton(symbol: "chevron.right", help: "Next three hours") { shift(1) }
            IconButton(symbol: "arrow.clockwise", help: "Refresh guide") { model.guide.refresh(start: window.start) }.disabled(model.guide.loading)
        }.padding(18).overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
    private func shift(_ direction: Int) {
        window.move(direction)
        model.guide.refresh(start: window.start)
    }

    private func grid(_ guide: ProgramGuide) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("CHANNEL").font(.system(size: 9, weight: .medium)).tracking(1).foregroundStyle(Theme.muted)
                    .frame(width: 166, alignment: .leading).padding(.leading, 14)
                GeometryReader { geometry in
                    HStack(spacing: 0) {
                        ForEach(0..<6) { index in
                            Text(window.start.addingTimeInterval(Double(index) * 1800).formatted(date: .omitted, time: .shortened))
                                .font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(Theme.muted)
                                .frame(width: geometry.size.width / 6, alignment: .leading)
                        }
                    }.frame(maxHeight: .infinity)
                }
            }.frame(height: 39).background(Color.black.opacity(0.13))
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.visibleChannels) { channel in
                        GuideRow(channel: channel, station: guide.channel(for: channel), logoURL: model.guide.logoURL(channel),
                                 window: window, watch: { model.watch(channel) }, select: { selected = ProgramSelection(channel: channel, program: $0) })
                    }
                    if model.visibleChannels.isEmpty {
                        Text("No channels match your current filter.").font(.system(size: 12)).foregroundStyle(Theme.muted).padding(40)
                    }
                }
            }
        }
    }

    private var emptyGuide: some View {
        VStack(spacing: 16) {
            if model.guide.loading { ProgressView().tint(Theme.accent) }
            else { Image(systemName: "rectangle.split.3x3").font(.system(size: 30, weight: .light)).foregroundStyle(Theme.accent) }
            Text(model.guide.loading ? "Loading your guide…" : "Your HDHomeRun program guide")
                .font(.system(size: 21, weight: .medium)).tracking(-0.5)
            Text(model.guide.error ?? (model.channels.isEmpty ? "Connect your tuner to load listings and channel logos." : "Enable the HDHomeRun guide in Settings to see what's on now and next."))
                .font(.system(size: 12)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).lineSpacing(4).frame(maxWidth: 360)
            if !model.guide.loading {
                Button(model.connected ? "Guide settings" : "Connect tuner") { model.showingSettings = true }.buttonStyle(AccentButtonStyle())
            }
        }.padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct GuideRow: View {
    let channel: Channel
    let station: GuideChannel?
    let logoURL: URL?
    let window: GuideWindow
    let watch: () -> Void
    let select: (GuideProgram) -> Void
    var body: some View {
        HStack(spacing: 0) {
            Button(action: watch) {
                HStack(spacing: 10) {
                    ChannelLogo(channel: channel, url: logoURL, size: 33)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(channel.name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                        Text(channel.number).font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.muted)
                    }
                    Spacer(minLength: 0)
                }.padding(.horizontal, 14).frame(width: 180, height: 74).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(channel.isProtected).accessibilityLabel("Watch \(channel.name)")
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    HStack(spacing: 0) {
                        ForEach(0..<6) { _ in Rectangle().fill(Theme.line).frame(width: 1).frame(maxWidth: .infinity, alignment: .leading) }
                    }
                    let programs = station?.programs.filter { window.includes($0) } ?? []
                    if programs.isEmpty { Text("No listings").font(.system(size: 10)).foregroundStyle(Theme.muted.opacity(0.6)).padding(.leading, 10) }
                    ForEach(programs) { program in
                        let x = window.fraction(for: program.start) * geometry.size.width
                        let end = window.fraction(for: program.end) * geometry.size.width
                        GuideCell(program: program, select: { select(program) })
                            .frame(width: max(1, end - x - 3), height: 66).offset(x: x)
                    }
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        if context.date >= window.start && context.date < window.end {
                            Rectangle().fill(Theme.accent.opacity(0.65)).frame(width: 1, height: 74)
                                .offset(x: window.fraction(for: context.date) * geometry.size.width).allowsHitTesting(false)
                        }
                    }
                }.frame(height: 74).clipped()
            }.frame(height: 74)
        }.overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

private struct GuideCell: View {
    let program: GuideProgram
    let select: () -> Void
    @State private var hovered = false
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let live = program.isOnAir(at: context.date)
            Button(action: select) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(program.title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                    Text(program.episodeTitle ?? program.categories.first ?? program.start.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 9)).foregroundStyle(live ? Theme.accent.opacity(0.75) : Theme.muted).lineLimit(1)
                }.padding(.horizontal, 10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .background(live ? Theme.accent.opacity(hovered ? 0.15 : 0.085) : Color.white.opacity(hovered ? 0.075 : 0.035), in: RoundedRectangle(cornerRadius: 6))
                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(live ? Theme.accent.opacity(0.16) : Theme.line) }
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).help("\(program.title) · \(program.start.formatted(date: .omitted, time: .shortened))")
                .onHover { hovered = $0 }
        }
    }
}

private struct ProgramSelection: Identifiable {
    let channel: Channel
    let program: GuideProgram
    var id: String { program.id }
}

private struct ProgramDetails: View {
    @ObservedObject var model: AppModel
    let selection: ProgramSelection
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                ChannelLogo(channel: selection.channel, url: model.guide.logoURL(selection.channel), size: 35)
                Text("\(selection.channel.name) · \(selection.channel.number)").font(.system(size: 12)).foregroundStyle(Theme.muted)
                Spacer()
                IconButton(symbol: "xmark", help: "Close program details") { dismiss() }
            }
            if let url = selection.program.artworkURL {
                RemoteArtwork(url: url, fit: false).frame(height: 220).clipped().clipShape(RoundedRectangle(cornerRadius: 10))
            }
            Text(selection.program.title).font(.system(size: 27, weight: .medium)).tracking(-0.7)
            if let episode = selection.program.episodeTitle {
                Text([selection.program.episodeNumber, episode].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 13)).foregroundStyle(Theme.muted)
            }
            Text("\(selection.program.start.formatted(date: .abbreviated, time: .shortened)) – \(selection.program.end.formatted(date: .omitted, time: .shortened))")
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.accent)
            if let synopsis = selection.program.synopsis { Text(synopsis).font(.system(size: 13)).lineSpacing(5).fixedSize(horizontal: false, vertical: true) }
            Button {
                model.watch(selection.channel); dismiss()
            } label: {
                Label(selection.program.isOnAir(at: Date()) ? "Watch live" : "Watch channel live", systemImage: "play.fill")
            }.buttonStyle(AccentButtonStyle()).disabled(selection.channel.isProtected)
        }.padding(28).frame(width: 540).background(Theme.sidebar).foregroundStyle(.white).preferredColorScheme(.dark)
    }
}
