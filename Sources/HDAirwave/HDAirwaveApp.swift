import AppKit
import SwiftUI

struct HDAirwaveApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("HDAirwave", id: "main") {
            ContentView(model: model)
        }
        .defaultSize(width: 1280, height: 820)
        .windowToolbarStyle(.unified(showsTitle: false))
        .onChange(of: model.isDemo, initial: true) { model.openMainWindow = { openWindow(id: "main") } }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.showingSettings = true }.keyboardShortcut(",")
            }
            CommandMenu("Playback") {
                Button(model.player.state == .playing ? "Pause" : "Play") { model.togglePlayback() }.disabled(model.selectedChannel == nil)
                Button("Stop") { model.stop() }.keyboardShortcut(".")
                Divider()
                Button("Next Channel") { model.changeChannel(1) }.keyboardShortcut(.downArrow, modifiers: [.command])
                Button("Previous Channel") { model.changeChannel(-1) }.keyboardShortcut(.upArrow, modifiers: [.command])
                Button(model.player.muted ? "Unmute" : "Mute") { model.player.muted.toggle() }
                Button(model.player.captionsPreferred ? "Turn Captions Off" : "Turn Captions On") { model.player.toggleCaptions() }
            }
            // macOS adds Enter Full Screen to the View menu itself.
            CommandGroup(replacing: .toolbar) {}
            CommandGroup(replacing: .sidebar) {
                ForEach(Array(Screen.allCases.enumerated()), id: \.element) { index, screen in
                    Button(screen.rawValue) { model.show(screen) }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)"))).disabled(model.channels.isEmpty)
                }
                Divider()
                Button(model.sidebarVisible ? "Hide Channel List" : "Show Channel List") { model.sidebarVisible.toggle() }
                    .keyboardShortcut("0").disabled(model.screen != .watch)
                Button(model.miniPlayerVisible ? "Return to Main Window" : "Open Mini Player") {
                    if model.miniPlayerVisible { model.miniPlayer.restore() } else { model.miniPlayer.show() }
                }.keyboardShortcut("p", modifiers: [.command, .shift]).disabled(model.selectedChannel == nil)
                Toggle("Keep on Top", isOn: $model.alwaysOnTop)
            }
            CommandMenu("Channels") {
                Button("Find a Channel") { model.findChannel() }.keyboardShortcut("f").disabled(model.channels.isEmpty)
                if let channel = model.selectedChannel {
                    Button(model.library.isFavorite(channel) ? "Remove \(channel.name) from Favorites" : "Add \(channel.name) to Favorites") { model.toggleFavorite(channel) }
                }
                Button("Refresh Channels") { model.refresh() }.keyboardShortcut("r").disabled(model.connecting)
                Divider()
                ForEach(ChannelFilter.allCases, id: \.self) { filter in
                    Button(filter.rawValue) { model.filter = filter; if model.screen == .watch { model.sidebarVisible = true } }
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
        // Quitting while the Mini Player is up makes macOS remember the main window as closed,
        // and the next launch would open with no window at all.
        DispatchQueue.main.async { if AppModel.shared.mainWindow == nil { AppModel.shared.openMainWindow?() } }
        keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let keyWindow = NSApp.keyWindow,
                  (keyWindow === AppModel.shared.mainWindow || keyWindow === AppModel.shared.miniPlayer.window),
                  keyWindow.attachedSheet == nil,
                  !AppModel.shared.showingSettings else { return event }
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            // Goes to the guide and back. The View menu shows the guide's own shortcut.
            if modifiers == .command, event.charactersIgnoringModifiers == "g" { AppModel.shared.toggleGuide(); return nil }
            guard modifiers.subtracting(.shift).isEmpty, !(keyWindow.firstResponder is NSTextView) else { return event }
            AppModel.shared.showControls()   // a shortcut also shows what changed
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
        // In full screen the controls return when the pointer moves anywhere or the picture is clicked.
        pointerMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel]) { event in
            if AppModel.shared.isFullScreen, event.window === AppModel.shared.mainWindow,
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
        alert.informativeText = "Space   Play / pause\n↑ / ↓   Previous / next channel\nM   Mute\nC   Closed captions\nF   Full screen\n⌘1, ⌘2, ⌘3   On Now, Guide, Watch\n⌘G   Go to the guide and back\n⌘⇧P   Mini Player\n⌘F   Find a channel\n⌘0   Show or hide the channel list\n⌘R   Refresh channels\n⌘.   Stop\n⌘,   Settings"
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
    private var clearedFocus = false
    init(model: AppModel) { self.model = model; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        model.mainWindow = window
        window.level = model.alwaysOnTop ? .floating : .normal
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = .black
        window.isMovableByWindowBackground = true
        window.acceptsMouseMovedEvents = true   // the controls appear when the pointer moves
        window.collectionBehavior.insert(.fullScreenPrimary)
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = [
            // macOS hands the keyboard to the search field when the window first opens. There
            // it would swallow Space and the arrow keys.
            NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, !self.clearedFocus else { return }
                    self.clearedFocus = true; self.window?.makeFirstResponder(nil)
                }
            },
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
