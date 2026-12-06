import SwiftUI
import HDAirwaveCore

struct ContentView: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 0) {
            if model.sidebarVisible && !model.isFullScreen { Sidebar(model: model) }
            VStack(spacing: 0) {
                if !model.isFullScreen { header }
                VStack(spacing: 0) {
                    if model.showingGuide && !model.isFullScreen {
                        GuideView(model: model)
                    } else { playerPanel }
                    if !model.isFullScreen && !model.showingGuide {
                        quickTune.padding(.top, 23)
                        bottomBar.padding(.top, 20)
                    }
                }.padding(model.isFullScreen ? 0 : 28).padding(.top, model.isFullScreen ? 0 : 1)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background).foregroundStyle(.white)
            .preferredColorScheme(.dark).ignoresSafeArea(.container)
            .frame(minWidth: 920, minHeight: 650)
            .sheet(isPresented: $model.showingSettings) { SettingsView(model: model) }
            .background(WindowReader(model: model))
            .onAppear { model.openMainWindow = { openWindow(id: "main") } }
    }

    private var header: some View {
        NowPlayingHeader(model: model).padding(.horizontal, 30).padding(.top, 43).padding(.bottom, 22)
    }

    private var playerPanel: some View {
        // In a window the controls sit under the video. In full screen the video
        // fills the screen and the controls lie over it while the pointer is in use.
        ZStack(alignment: .bottom) {
            videoArea
            if model.isFullScreen, model.selectedChannel != nil, model.controlsVisible {
                PlayerControls(model: model).onHover { model.pointerOverControls = $0 }.transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: model.controlsVisible)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: model.isFullScreen ? 0 : 16))
        .overlay { if !model.isFullScreen { RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.line) } }
    }

    private var videoArea: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                VideoView(surface: model.player.videoView, active: !model.miniPlayerVisible)
                if model.miniPlayerVisible {
                    VStack(spacing: 16) {
                        Image(systemName: "pip").font(.system(size: 34, weight: .light)).foregroundStyle(Theme.accent)
                        Text("Playing in Mini Player").font(.system(size: 20, weight: .medium))
                        Button("Return to main window") { model.miniPlayer.restore() }.buttonStyle(AccentButtonStyle())
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.background)
                } else if model.selectedChannel == nil || model.player.state == .stopped {
                    welcome
                } else {
                    playbackOverlay
                    if let notice = model.player.audioNotice, model.player.state.isActive {
                        VStack {
                            Label(notice, systemImage: "speaker.slash")
                                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.9))
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(.black.opacity(0.72), in: Capsule())
                                .padding(.top, 14)
                            Spacer()
                        }.allowsHitTesting(false)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { model.toggleFullScreen() }
            if model.selectedChannel != nil, !model.isFullScreen { PlayerControls(model: model) }
        }
    }

    private var welcome: some View {
        ZStack {
            WelcomeBackdrop()
            VStack(spacing: 0) {
                ZStack {
                    Circle().strokeBorder(Theme.accent.opacity(0.1), lineWidth: 1).frame(width: 88, height: 88)
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 31, weight: .ultraLight)).foregroundStyle(Theme.accent)
                }.padding(.bottom, 24)
                Text(model.channels.isEmpty ? "Connect your HDHomeRun" : model.selectedChannel == nil ? "Choose a channel" : "Playback stopped")
                    .font(.system(size: 29, weight: .medium)).tracking(-1.0)
                if model.channels.isEmpty {
                    Text("Enter your tuner's address to load your channels.")
                        .font(.system(size: 12)).foregroundStyle(Theme.muted).padding(.top, 11)
                }
                if model.channels.isEmpty { connectionForm.padding(.top, 28) }
                else if model.player.state == .stopped, let channel = model.selectedChannel {
                    Button { model.watch(channel) } label: { Label("Watch \(channel.name)", systemImage: "play.fill") }
                        .buttonStyle(AccentButtonStyle()).padding(.top, 28)
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.left")
                        Text("Select one in the channel list, or press ⌘F to find one")
                    }.font(.system(size: 11)).foregroundStyle(Theme.accent.opacity(0.7)).padding(.top, 28)
                }
            }.padding(30).frame(maxWidth: 650)
        }
    }

    private var connectionForm: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 9) {
                    Image(systemName: "network").foregroundStyle(Theme.muted)
                    TextField("Tuner address", text: $model.address).textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced)).accessibilityLabel("Tuner IP address or hostname")
                        .onSubmit { model.connect() }
                }.padding(12).background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
                    .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line) }
                Button { model.connect() } label: {
                    HStack(spacing: 6) {
                        Text(model.connecting ? "Connecting…" : "Connect tuner")
                        if !model.connecting { Image(systemName: "arrow.right") }
                    }
                }.buttonStyle(AccentButtonStyle()).disabled(model.connecting)
            }.frame(maxWidth: 405)
            if let error = model.connectionError {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.system(size: 11)).foregroundStyle(Color(hex: 0xF3BC9B)).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 420)
            }
            if let error = model.player.engineError {
                Text("HDAirwave needs VLC 3 to play video. Choose it in Settings.").font(.system(size: 11)).foregroundStyle(Theme.muted).help(error)
                Button("Open Settings") { model.showingSettings = true }.buttonStyle(.plain).foregroundStyle(Theme.accent)
            }
        }
    }

    @ViewBuilder private var playbackOverlay: some View {
        switch model.player.state {
        case .opening:
            VStack(spacing: 18) {
                ProgressView().controlSize(.large).tint(Theme.accent)
                Text("Tuning \(model.selectedChannel?.name ?? "channel")…").font(.system(size: 13)).foregroundStyle(Theme.muted)
            }.padding(30).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 14))
        case .failed(let message):
            VStack(spacing: 15) {
                Image(systemName: "antenna.radiowaves.left.and.right.slash").font(.system(size: 27, weight: .light)).foregroundStyle(Theme.muted)
                Text("Can't play this channel").font(.system(size: 23, weight: .medium)).tracking(-0.5)
                Text(message).font(.system(size: 12)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).lineSpacing(4).frame(maxWidth: 340)
                Button { model.player.retry() } label: { Label("Try again", systemImage: "arrow.clockwise") }.buttonStyle(AccentButtonStyle())
            }.padding(35).frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.background.opacity(0.97))
        case .paused:
            Button { model.player.togglePause() } label: {
                Image(systemName: "play.fill").font(.system(size: 26)).foregroundStyle(.white)
                    .frame(width: 78, height: 78).background(.black.opacity(0.6), in: Circle())
            }.buttonStyle(.plain).accessibilityLabel("Resume playback")
        default: EmptyView()
        }
    }

    private var quickTune: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("FAVORITES").font(.system(size: 9, weight: .semibold)).tracking(1.6).foregroundStyle(Theme.muted)
                Spacer()
                if !model.favoriteChannels.isEmpty {
                    Button { model.filter = .favorites; model.sidebarVisible = true } label: {
                        HStack(spacing: 5) { Text("All favorites"); Image(systemName: "arrow.up.right").font(.system(size: 9)) }
                    }.font(.system(size: 10)).foregroundStyle(Theme.muted).buttonStyle(.plain)
                }
            }
            if model.favoriteChannels.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "star").font(.system(size: 16, weight: .light)).foregroundStyle(Theme.accent.opacity(0.65))
                    Text("No favorites yet").font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.7))
                    Spacer()
                    Text("Select the star next to a channel to add it").font(.system(size: 10)).foregroundStyle(Theme.muted)
                }.padding(18).frame(height: 67).background(Color.white.opacity(0.025), in: RoundedRectangle(cornerRadius: 10))
            } else {
                HStack(spacing: 10) {
                    ForEach(Array(model.favoriteChannels.prefix(4))) { channel in
                        QuickChannel(channel: channel, logoURL: model.guide.logoURL(channel), selected: model.selectedChannel?.id == channel.id) { model.watch(channel) }
                    }
                }.frame(height: 67)
            }
        }
    }

    private var bottomBar: some View {
        Text("SPACE  Play / pause     ↑ ↓  Channels     F  Full screen").font(.system(size: 9, design: .monospaced))
            .foregroundStyle(Theme.muted.opacity(0.7)).frame(maxWidth: .infinity, alignment: .trailing)
    }
}

private struct QuickChannel: View {
    let channel: Channel
    let logoURL: URL?
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                ChannelLogo(channel: channel, url: logoURL, size: 34)
                VStack(alignment: .leading, spacing: 5) {
                    Text(channel.name).font(.system(size: 11, weight: .medium)).lineLimit(1)
                    Text(channel.isProtected ? "Copy-protected" : channel.number).font(.system(size: 9)).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
                Image(systemName: selected ? "waveform" : "play.fill").font(.system(size: 10)).foregroundStyle(selected ? Theme.accent : Theme.muted)
            }.padding(.horizontal, 16).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white.opacity(hovered ? 0.065 : 0.035), in: RoundedRectangle(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Theme.accent.opacity(0.25) : Theme.line) }
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(channel.isProtected).onHover { hovered = $0 }
    }
}

private struct WelcomeBackdrop: View {
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color(hex: 0x101817)
                RadialGradient(colors: [Color(hex: 0x21382E).opacity(0.7), Color(hex: 0x0D1112)], center: .init(x: 0.5, y: 0.4), startRadius: 5, endRadius: geometry.size.width * 0.65)
                ForEach(0..<5) { index in
                    Circle().strokeBorder(Theme.accent.opacity(0.018 + Double(4 - index) * 0.004), lineWidth: 1)
                        .frame(width: CGFloat(260 + index * 150), height: CGFloat(260 + index * 150))
                }
            }.frame(width: geometry.size.width, height: geometry.size.height).clipped()
        }.accessibilityHidden(true)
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
    func update(surface: VideoSurface, active: Bool) {
        self.surface = surface
        if active {
            if surface.superview !== self { surface.removeFromSuperview(); addSubview(surface) }
            surface.frame = bounds
        } else { detach() }
    }
    func detach() { if surface?.superview === self { surface?.removeFromSuperview() } }
    override func layout() { super.layout(); if surface?.superview === self { surface?.frame = bounds } }
}
