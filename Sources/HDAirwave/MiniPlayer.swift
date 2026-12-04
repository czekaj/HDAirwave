import AppKit
import SwiftUI

@MainActor
final class MiniPlayerWindowController: NSObject, NSWindowDelegate {
    private weak var model: AppModel?
    private(set) var window: NSPanel?
    private var fullScreenObserver: NSObjectProtocol?
    init(model: AppModel) { self.model = model }

    func show() {
        guard let model, model.selectedChannel != nil else { return }
        if model.isFullScreen {
            guard fullScreenObserver == nil, let main = model.mainWindow else { return }
            fullScreenObserver = NotificationCenter.default.addObserver(forName: NSWindow.didExitFullScreenNotification, object: main, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    if let observer = self.fullScreenObserver { NotificationCenter.default.removeObserver(observer) }
                    self.fullScreenObserver = nil
                    self.model?.isFullScreen = false
                    self.show()
                }
            }
            main.toggleFullScreen(nil)
            return
        }
        if window == nil {
            // 16:9 video (448 x 252) above the 73-point control strip, so the picture fills the window.
            let size = NSSize(width: 448, height: 325)
            let screen = model.mainWindow?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
            let frame = NSRect(x: screen.maxX - size.width - 24, y: screen.minY + 24, width: size.width, height: size.height)
            let panel = FloatingPlayerPanel(contentRect: frame, styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.title = "HDAirwave Mini Player"; panel.identifier = NSUserInterfaceItemIdentifier("HDAirwaveMiniPlayer")
            panel.level = .floating; panel.isFloatingPanel = true; panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.titleVisibility = .hidden; panel.titlebarAppearsTransparent = true
            panel.isMovableByWindowBackground = false; panel.isReleasedWhenClosed = false
            panel.backgroundColor = .black; panel.hasShadow = true; panel.minSize = NSSize(width: 320, height: 253)
            panel.contentAspectRatio = size
            panel.standardWindowButton(.closeButton)?.isHidden = true
            panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
            panel.standardWindowButton(.zoomButton)?.isHidden = true
            panel.delegate = self
            window = panel
            panel.contentView = NSHostingView(rootView: MiniPlayerView(model: model))
            if !model.isDemo { panel.setFrameAutosaveName("HDAirwaveMiniPlayer") }
        }
        model.miniPlayerVisible = true
        window?.makeKeyAndOrderFront(nil)
        model.mainWindow?.orderOut(nil)
    }

    func restore() {
        guard let model else { return }
        model.showingGuide = false; model.miniPlayerVisible = false
        window?.orderOut(nil)
        if model.mainWindow == nil { model.openMainWindow?() }
        model.mainWindow?.deminiaturize(nil); model.mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() { window?.close() }
    func windowWillClose(_ notification: Notification) {
        model?.miniPlayerVisible = false; model?.player.stop(); window = nil
        if model?.terminating == false { restore() }
    }
}

private final class FloatingPlayerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// Drag surfaces sit below the video controls and beside the footer buttons.
// Event routing stays native, so dragging never intercepts a button or menu.
private struct MiniPlayerDragRegion: NSViewRepresentable {
    var onHover: ((Bool) -> Void)? = nil
    let onDoubleClick: () -> Void
    func makeNSView(context: Context) -> MiniPlayerDragView {
        let view = MiniPlayerDragView()
        view.onDoubleClick = onDoubleClick
        view.onHover = onHover
        return view
    }
    func updateNSView(_ view: MiniPlayerDragView, context: Context) {
        view.onDoubleClick = onDoubleClick; view.onHover = onHover
    }
}

private final class MiniPlayerDragView: NSView {
    var onDoubleClick: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    private var hoverArea: NSTrackingArea?
    private var dragStart: (mouse: NSPoint, window: NSPoint)?
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area); hoverArea = area
        super.updateTrackingAreas()
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
    override func hitTest(_ point: NSPoint) -> NSView? {
        // Leave the native resize border to AppKit.
        if let window, let content = window.contentView,
           !content.bounds.insetBy(dx: 6, dy: 6).contains(content.convert(convert(point, from: superview), from: self)) { return nil }
        return super.hitTest(point)
    }
    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        onHover?(true)
        if event.clickCount == 2 { onDoubleClick?() }
        else { dragStart = (window.convertPoint(toScreen: event.locationInWindow), window.frame.origin) }
    }
    override func mouseDragged(with event: NSEvent) {
        guard let window, let start = dragStart else { return }
        let mouse = window.convertPoint(toScreen: event.locationInWindow)
        window.setFrameOrigin(NSPoint(x: start.window.x + mouse.x - start.mouse.x,
                                      y: start.window.y + mouse.y - start.mouse.y))
    }
    override func mouseUp(with event: NSEvent) { dragStart = nil }
}

struct MiniPlayerView: View {
    @ObservedObject var model: AppModel
    @State private var hovered = false
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                VideoView(surface: model.player.videoView, active: model.miniPlayerVisible)
                if model.player.state.isBusy { ProgressView().tint(Theme.accent).controlSize(.small) }
                MiniPlayerDragRegion(onHover: { hovered = $0 }) { model.miniPlayer.restore() }
                if case .failed = model.player.state {
                    VStack(spacing: 10) {
                        Image(systemName: "antenna.radiowaves.left.and.right.slash")
                        Button("Reconnect") { model.player.retry() }.buttonStyle(.plain)
                    }.font(.system(size: 12)).foregroundStyle(Theme.accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.85))
                }
                if hovered {
                    VStack {
                        HStack {
                            miniButton("xmark", label: "Close and stop playback") { model.miniPlayer.close() }
                            Spacer()
                            miniButton("arrow.up.left.and.arrow.down.right", label: "Return to main window") { model.miniPlayer.restore() }
                        }
                        Spacer()
                        HStack(spacing: 20) {
                            miniButton("backward.end.fill", label: "Previous channel") { model.changeChannel(-1) }
                            miniButton(model.player.state == .playing ? "pause.fill" : "play.fill", label: "Play or pause") { model.togglePlayback() }
                            miniButton("forward.end.fill", label: "Next channel") { model.changeChannel(1) }
                            miniButton(model.player.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", label: model.player.muted ? "Unmute (M)" : "Mute (M)", action: { model.player.muted.toggle() })
                        }.padding(.bottom, 10)
                    }.padding(12).background(LinearGradient(colors: [.black.opacity(0.6), .clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom))
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            miniInfo
        }.background(Theme.sidebar).foregroundStyle(.white).preferredColorScheme(.dark).ignoresSafeArea()
            .frame(minWidth: 320, minHeight: 224)
    }
    private var miniInfo: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            if let channel = model.selectedChannel {
                let program = model.guide.nowAndNext(channel, at: context.date)
                VStack(spacing: 0) {
                    if let current = program.now { ProgressView(value: current.progress(at: context.date)).tint(Theme.accent).scaleEffect(y: 0.5) }
                    HStack(spacing: 9) {
                        HStack(spacing: 9) {
                            ChannelLogo(channel: channel, url: model.guide.logoURL(channel), size: 28)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(program.now?.title ?? channel.name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                                Text(program.next.map { "Next · \($0.title)" } ?? "Channel \(channel.number) · \(channel.name)")
                                    .font(.system(size: 9)).foregroundStyle(Theme.muted).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Text(program.now.map { "\($0.minutesRemaining(at: context.date)) min left" } ?? "LIVE")
                                .font(.system(size: 9, design: .monospaced)).foregroundStyle(Theme.accent)
                        }.frame(maxWidth: .infinity)
                            .overlay { MiniPlayerDragRegion { model.miniPlayer.restore() } }
                        CaptionMenu(player: model.player)
                        IconButton(symbol: model.player.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                                   help: model.player.muted ? "Unmute (M)" : "Mute (M)", active: model.player.muted) { model.player.muted.toggle() }
                        IconButton(symbol: "arrow.up.left.and.arrow.down.right", help: "Return to main window") { model.miniPlayer.restore() }
                    }.padding(.horizontal, 12).padding(.vertical, 11)
                }.onChange(of: context.date) { _, date in model.guide.refreshIfNeeded(at: date) }
            }
        }
    }
    private func miniButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .medium)).frame(width: 30, height: 30)
                .background(.black.opacity(0.55), in: Circle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}
