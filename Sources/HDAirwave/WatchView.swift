import SwiftUI
import HDAirwaveCore

/// The picture, as large as the window allows, with the program's details below it.
/// In full screen it is only the picture.
struct WatchView: View {
    @ObservedObject var model: AppModel
    let now: Date
    private static let infoHeight: CGFloat = 116, margin: CGFloat = 24, gap: CGFloat = 20

    var body: some View {
        GeometryReader { space in
            let size = pictureSize(in: space.size), radius: CGFloat = model.isFullScreen ? 0 : 18
            VStack(alignment: .leading, spacing: Self.gap) {
                picture.frame(width: size.width, height: size.height)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .background { if !model.isFullScreen { RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.black).shadow(color: .black.opacity(0.5), radius: 30, y: 14) } }
                if !model.isFullScreen, let channel = model.selectedChannel {
                    ProgramInfo(model: model, channel: channel, now: now).frame(width: size.width, height: Self.infoHeight, alignment: .topLeading)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func pictureSize(in space: CGSize) -> CGSize {
        guard !model.isFullScreen else { return space }
        let below = model.selectedChannel == nil ? 0 : Self.infoHeight + Self.gap
        let width = max(320, min(space.width - Self.margin * 2, (space.height - below - Self.margin) * 16 / 9))
        return CGSize(width: width, height: width * 9 / 16)
    }

    private var picture: some View {
        ZStack {
            Color.black
            VideoView(surface: model.player.videoView, active: !model.miniPlayerVisible)
            status
        }
        .overlay(alignment: .bottom) {
            if model.controlsVisible, model.player.state.isActive || model.isFullScreen, !model.miniPlayerVisible, let channel = model.selectedChannel {
                PlayerControls(model: model, channel: channel, now: now)
                    .onHover { model.pointerOverControls = $0 }.transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.controlsVisible)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.toggleFullScreen() }
        .onContinuousHover { phase in
            if case .active = phase { model.showControls() } else { model.pointerLeftPicture() }
        }
    }

    @ViewBuilder private var status: some View {
        if model.miniPlayerVisible {
            message("Playing in Mini Player", symbol: "pip") {
                Button("Return to main window") { model.miniPlayer.restore() }.buttonStyle(PrimaryButtonStyle())
            }
        } else if let channel = model.selectedChannel {
            switch model.player.state {
            case .idle, .stopped:
                message("Playback stopped") {
                    Button { model.watch(channel) } label: { Label("Watch \(channel.name)", systemImage: "play.fill") }.buttonStyle(PrimaryButtonStyle())
                }
            case .opening:
                ZStack {
                    RoomLight(channel: channel, artwork: model.guide.nowAndNext(channel, at: now).now?.artworkURL)
                    VStack(spacing: 16) {
                        ProgressView().controlSize(.large)
                        Text("Tuning \(channel.number) \(channel.name)").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.secondary)
                    }
                }
            case .failed(let reason):
                message("Can't play this channel", symbol: "antenna.radiowaves.left.and.right.slash", detail: reason) {
                    Button { model.player.retry() } label: { Label("Try again", systemImage: "arrow.clockwise") }.buttonStyle(PrimaryButtonStyle())
                }
            case .playing, .paused:
                if let notice = model.player.audioNotice {
                    Label(notice, systemImage: "speaker.slash.fill").font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 14).padding(.vertical, 8).glassPanel(Capsule(style: .circular))
                        .padding(16).frame(maxHeight: .infinity, alignment: .top).allowsHitTesting(false)
                }
            }
        } else {
            message("Choose a channel", detail: model.sidebarVisible ? "Pick one from the list, or see what every channel is showing." : nil) {
                Button("See what's on now") { model.screen = .onNow }.buttonStyle(PrimaryButtonStyle())
            }
        }
    }

    private func message<Action: View>(_ title: String, symbol: String? = nil, detail: String? = nil, @ViewBuilder action: () -> Action) -> some View {
        ZStack {
            RoomLight(channel: model.selectedChannel, artwork: nil)
            VStack(spacing: 14) {
                if let symbol { Image(systemName: symbol).font(.system(size: 30)) }
                Text(title).font(Theme.display(24))
                if let detail { Text(detail).font(.system(size: 13)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center).lineSpacing(3).frame(maxWidth: 380) }
                action().padding(.top, 8)
            }.padding(24)
        }
    }
}

/// What's on, below the picture: this program on the left, the next one on the right.
private struct ProgramInfo: View {
    @ObservedObject var model: AppModel
    let channel: Channel
    let now: Date
    var body: some View {
        let programs = model.guide.nowAndNext(channel, at: now)
        HStack(alignment: .top, spacing: 16) {
            ChannelLogo(channel: channel, url: model.guide.logoURL(channel), size: 56)
            VStack(alignment: .leading, spacing: 7) {
                Text(programs.now?.title ?? channel.name).font(Theme.display(24)).lineLimit(1)
                HStack(spacing: 14) {
                    Text(programs.now == nil ? "Channel \(channel.number)" : "\(channel.number) \(channel.name)").fontWeight(.semibold).lineLimit(1)
                    if let program = programs.now {
                        HStack(spacing: 8) {
                            Text(time(program.start))
                            ProgressLine(value: program.progress(at: now)).frame(width: 110)
                            Text(time(program.end))
                        }.fixedSize().accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(time(program.start)) to \(time(program.end)), \(program.timeLeft(at: now))")
                    } else if model.guide.loading { Text("Loading program information…").foregroundStyle(Theme.secondary) }
                }.font(.system(size: 13)).monospacedDigit()
                if let summary = summary(programs.now) {
                    Text(summary).font(.system(size: 13)).foregroundStyle(Theme.secondary).lineSpacing(2).lineLimit(2).frame(maxWidth: 620, alignment: .leading)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if let next = programs.next {
                VStack(alignment: .trailing, spacing: 4) {
                    Text("Next at \(time(next.start))").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    Text(next.title).font(.system(size: 14, weight: .semibold)).lineLimit(2).multilineTextAlignment(.trailing)
                }.frame(maxWidth: 190, alignment: .trailing).padding(.top, 6)
            }
        }
    }
    private func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
    private func summary(_ program: GuideProgram?) -> String? {
        let parts = [program?.episodeTitle, program?.synopsis].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.map { ".!?".contains($0.last ?? " ") ? $0 : $0 + "." }.joined(separator: " ")
    }
}

struct VideoView: NSViewRepresentable {
    let surface: VideoSurface
    var active = true
    func makeNSView(context: Context) -> VideoHost { VideoHost() }
    func updateNSView(_ nsView: VideoHost, context: Context) { nsView.update(surface: surface, active: active) }
    static func dismantleNSView(_ nsView: VideoHost, coordinator: ()) { nsView.detach() }
}

final class VideoHost: NSView {
    private weak var surface: VideoSurface?
    // The playback engine only draws here. Let the surrounding SwiftUI player
    // receive pointer events, including controls layered over the video.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    private var active = false
    func update(surface: VideoSurface, active: Bool) {
        self.surface = surface; self.active = active
        if active { attach() } else { detach() }
    }
    func detach() { active = false; if surface?.superview === self { surface?.removeFromSuperview() } }
    override func layout() { super.layout(); attach() }
    /// VLC stops drawing for good in a view that has had no size, and a new host has
    /// none until its first layout. Take the picture over only once there is room for it.
    private func attach() {
        guard active, let surface, bounds.width >= 1, bounds.height >= 1 else { return }
        surface.frame = bounds
        if surface.superview !== self { addSubview(surface) }
    }
}
