import AppKit
import SwiftUI

@main
struct HDAirwaveApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        Window("HDAirwave", id: "main") {
            ContentView(model: model)
        }
        .defaultSize(width: 1280, height: 820)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.showingSettings = true }.keyboardShortcut(",")
            }
            CommandMenu("Playback") {
                Button("Play / Pause") { model.togglePlayback() }
                Button("Stop") { model.stop() }.keyboardShortcut(".")
                Divider()
                Button("Next Channel") { model.changeChannel(1) }.keyboardShortcut(.downArrow, modifiers: [.command])
                Button("Previous Channel") { model.changeChannel(-1) }.keyboardShortcut(.upArrow, modifiers: [.command])
                Button(model.player.muted ? "Unmute" : "Mute") { model.player.muted.toggle() }
                Button(model.player.captionsPreferred ? "Turn Captions Off" : "Turn Captions On") { model.player.toggleCaptions() }
                Divider()
                Button("Full Screen") { model.toggleFullScreen() }
                Button(model.miniPlayerVisible ? "Return to Main Window" : "Open Mini Player") {
                    if model.miniPlayerVisible { model.miniPlayer.restore() } else { model.miniPlayer.show() }
                }.keyboardShortcut("p", modifiers: [.command, .shift]).disabled(model.selectedChannel == nil)
                Toggle("Keep on Top", isOn: $model.alwaysOnTop)
            }
            CommandMenu("Channels") {
                Button(model.showingGuide ? "Hide Program Guide" : "Show Program Guide") { model.toggleGuide() }.keyboardShortcut("g")
                Button("Find a Channel") {
                    model.sidebarVisible = true; model.searchFocusRequest = UUID()
                }.keyboardShortcut("f")
                Button(model.sidebarVisible ? "Hide Channel List" : "Show Channel List") { model.sidebarVisible.toggle() }.keyboardShortcut("0")
                Button("Refresh Channels") { model.refresh() }.keyboardShortcut("r").disabled(model.connecting)
                Divider()
                ForEach(ChannelFilter.allCases, id: \.self) { filter in
                    Button(filter.rawValue) { model.filter = filter; model.sidebarVisible = true }
                }
            }
            CommandGroup(replacing: .help) {
                Button("Keyboard Shortcuts") { delegate.showShortcuts() }
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var keyboardMonitor: Any?
    private var pointerMonitor: Any?
    private var playbackCheck: PlaybackCheck?
    private var screenshots: ScreenshotMaker?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                  !(NSApp.keyWindow?.firstResponder is NSTextView),
                  let keyWindow = NSApp.keyWindow,
                  (keyWindow === AppModel.shared.mainWindow || keyWindow === AppModel.shared.miniPlayer.window),
                  keyWindow.attachedSheet == nil,
                  !AppModel.shared.showingSettings else { return event }
            AppModel.shared.showControls()   // in full screen, a shortcut also shows what changed
            switch event.keyCode {
            case 125: AppModel.shared.changeChannel(1); return nil
            case 126: AppModel.shared.changeChannel(-1); return nil
            case 53 where AppModel.shared.isFullScreen: AppModel.shared.toggleFullScreen(); return nil   // Esc
            default:
                switch event.charactersIgnoringModifiers?.lowercased() {
                case " ": AppModel.shared.togglePlayback(); return nil
                case "m": AppModel.shared.player.muted.toggle(); return nil
                case "c": AppModel.shared.player.toggleCaptions(); return nil
                case "f": AppModel.shared.toggleFullScreen(); return nil
                default: return event
                }
            }
        }
        // In full screen the controls return when the pointer moves or the video is clicked.
        pointerMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel]) { event in
            if event.window === AppModel.shared.mainWindow,
               event.type != .mouseMoved || event.deltaX != 0 || event.deltaY != 0 { AppModel.shared.showControls() }
            return event
        }
        if ProcessInfo.processInfo.arguments.contains("--playback-check") {
            playbackCheck = PlaybackCheck(model: .shared)
            playbackCheck?.start()
        }
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "--screenshots"), args.indices.contains(index + 1) {
            screenshots = ScreenshotMaker(model: .shared, folder: URL(fileURLWithPath: args[index + 1]))
            screenshots?.start()
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !AppModel.shared.miniPlayerVisible }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        AppModel.shared.terminating = true
        AppModel.shared.player.shutdown { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
    func showShortcuts() {
        let alert = NSAlert()
        alert.messageText = "Keyboard Shortcuts"
        alert.informativeText = "Space   Play / pause\n↑ / ↓   Previous / next channel\nM   Mute\nC   Closed captions\nF   Full screen\n⌘⇧P   Mini Player\n⌘G   Program guide\n⌘F   Find a channel\n⌘0   Show or hide the channel list\n⌘R   Refresh channels\n⌘.   Stop\n⌘,   Settings"
        alert.addButton(withTitle: "OK"); alert.runModal()
    }
}

struct WindowReader: NSViewRepresentable {
    let model: AppModel
    func makeNSView(context: Context) -> WindowProbe { WindowProbe(model: model) }
    func updateNSView(_ nsView: WindowProbe, context: Context) {}
}

final class WindowProbe: NSView {
    let model: AppModel
    private var observers: [NSObjectProtocol] = []
    init(model: AppModel) { self.model = model; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        model.mainWindow = window
        window.level = model.alwaysOnTop ? .floating : .normal
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(Theme.background)
        window.isMovableByWindowBackground = true
        window.acceptsMouseMovedEvents = true   // full screen shows its controls on pointer movement
        window.collectionBehavior.insert(.fullScreenPrimary)
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = [
            NotificationCenter.default.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.model.isFullScreen = true }
            },
            NotificationCenter.default.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.model.isFullScreen = false }
            }
        ]
    }
    deinit { for observer in observers { NotificationCenter.default.removeObserver(observer) } }
}
