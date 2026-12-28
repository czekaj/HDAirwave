import AppKit
import HDAirwaveCore
import Combine

enum ChannelFilter: String, CaseIterable {
    case all = "All channels", favorites = "Favorites", recent = "Recently watched"
    /// The name on the filter control, where space is short.
    var shortName: String {
        switch self { case .all: "All"; case .favorites: "Favorites"; case .recent: "Recent" }
    }
    var symbol: String {
        switch self { case .all: "tv"; case .favorites: "star"; case .recent: "clock" }
    }
}

/// The three screens: every channel's picture, the timeline, and the player.
enum Screen: String, CaseIterable {
    case onNow = "On Now", guide = "Guide", watch = "Watch"
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()
    let player = PlaybackController()
    let guide: GuideController
    let signal = SignalMonitor()
    lazy var miniPlayer = MiniPlayerWindowController(model: self)
    weak var mainWindow: NSWindow?
    var openMainWindow: (() -> Void)?
    var terminating = false
    @Published var miniPlayerVisible = false
    @Published var screen = Screen.onNow { didSet { if screen != oldValue { screenChanged() } } }
    @Published var address: String
    @Published private(set) var channels: [Channel] = []
    @Published private(set) var device: TunerDevice?
    @Published private(set) var connecting = false
    @Published private(set) var connectionError: String?
    @Published private(set) var connectedURL: URL?
    @Published private(set) var library = ChannelLibrary()
    @Published var selectedChannel: Channel?
    @Published var search = ""
    @Published var filter: ChannelFilter = .all
    @Published var showingSettings = false
    @Published var showingSignal = false
    @Published var sidebarVisible = true
    @Published var alwaysOnTop = false { didSet { mainWindow?.level = alwaysOnTop ? .floating : .normal } }
    @Published var isFullScreen = false { didSet { if isFullScreen != oldValue { fullScreenChanged() } } }
    /// The controls sit over the picture. They hide while a channel plays and come
    /// back when the pointer moves over it or a shortcut key is pressed.
    @Published private(set) var controlsVisible = true
    var pointerOverControls = false
    private var displayAwake: NSObjectProtocol?
    private var playbackObservation: AnyCancellable?
    private var lastActivity = Date()
    private var controlsTimer: Timer?
    @Published var searchFocusRequest = UUID()
    @Published var buffering: Int = 500 {
        didSet { player.cachingMilliseconds = buffering; UserDefaults.standard.set(buffering, forKey: "buffering") }
    }
    let isDemo: Bool
    private let demoURL: URL?
    private let streamDuration: Int?
    private var loadTask: Task<Void, Never>?
    private var connectionID = UUID()
    private var playerObservation: AnyCancellable?
    private var guideObservation: AnyCancellable?
    private var didRestore = false

    init() {
        let args = ProcessInfo.processInfo.arguments
        isDemo = args.contains("--demo") || args.contains("--playback-check") || args.contains("--screenshots")
        guide = GuideController(isPreview: isDemo)
        if let index = args.firstIndex(of: "--stream-duration"), args.indices.contains(index + 1),
           let seconds = Int(args[index + 1]), (1...60).contains(seconds) { streamDuration = seconds }
        else { streamDuration = nil }
        if let i = args.firstIndex(of: "--sample"), args.indices.contains(i + 1) {
            demoURL = URL(fileURLWithPath: args[i + 1])
        } else { demoURL = nil }
        // Demo mode never shows the saved tuner address, so screenshots and demos stay generic.
        address = isDemo ? TunerClient.defaultAddress : UserDefaults.standard.string(forKey: "tunerAddress") ?? TunerClient.defaultAddress
        let storedBuffer = UserDefaults.standard.integer(forKey: "buffering")
        buffering = [250, 500, 1000, 1500].contains(storedBuffer) ? storedBuffer : 500
        player.cachingMilliseconds = buffering
        playerObservation = player.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        guideObservation = guide.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        playbackObservation = player.$state.removeDuplicates().sink { [weak self] state in self?.playbackChanged(to: state) }
        player.onStarted = { [weak self] in
            guard let self, let channel = self.selectedChannel else { return }
            self.library.didPlay(channel); self.persistLibrary()
        }
        if isDemo {
            let sample = demoURL ?? URL(fileURLWithPath: "/tmp/hdairwave-preview-not-loaded.ts")
            let entries = [("2.1", "Channel Two"), ("4.1", "City News 4"), ("5.1", "Bay Five"), ("7.1", "Seven Live"), ("9.1", "Public Nine"), ("11.1", "Metro 11"), ("20.1", "Local 20"), ("44.1", "Classic 44")]
            // --ac4 marks the sample as an ATSC 3.0 recording whose AC-4 audio needs conversion.
            let audio = args.contains("--ac4") ? "AC4" : nil
            let signals = [(100, 98), (95, 92), (88, 82), (100, 100), (83, 66), (75, 72), (69, 51), (100, 98)]
            // --sample can also name a folder with one file per channel ("4.1.ts"); other channels play its first file.
            let folderFiles = ((try? FileManager.default.contentsOfDirectory(at: sample, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "ts" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            func file(for number: String) -> URL { folderFiles.first { $0.deletingPathExtension().lastPathComponent == number } ?? folderFiles.first ?? sample }
            channels = zip(entries, signals).map { Channel(number: $0.0, name: $0.1, streamURL: file(for: $0.0), isHD: true, audioCodec: audio, signal: Signal(strength: $1.0, quality: $1.1)) }
            library.toggleFavorite(channels[0]); library.toggleFavorite(channels[4])
            device = TunerDevice(name: "Preview", model: "Local sample")
            // The folder can also hold a picture per channel ("4.1.jpg") for the program that's on.
            guide.loadPreview(channels: channels, pictures: sample)
        }
        signal.start { [weak self] in
            guard let self, let channel = self.selectedChannel, self.player.state == .playing || self.player.state == .paused,
                  self.isDemo || self.connectedURL != nil else { return nil }
            return SignalMonitor.Source(channel: channel, tuner: self.isDemo ? nil : self.connectedURL)
        }
    }

    var visibleChannels: [Channel] {
        let source: [Channel]
        switch filter {
        case .all: source = channels
        case .favorites: source = channels.filter { library.isFavorite($0) }
        case .recent: source = library.recentChannels(from: channels)
        }
        return source.filter { $0.matches(search) }
    }

    var favoriteChannels: [Channel] { channels.filter { library.isFavorite($0) } }
    var connected: Bool { connectedURL != nil && connectionError == nil }
    var connectionLabel: String {
        if isDemo { return "Sample channels" }
        if connecting { return "Connecting…" }
        if connectionError != nil { return "Can't connect" }
        return connected ? "Connected" : "Not connected"
    }

    func connect() {
        guard !isDemo else { return }
        let base: URL
        do { base = try TunerClient.baseURL(for: address) }
        catch { connectionError = error.localizedDescription; return }
        loadTask?.cancel()
        let id = UUID(); connectionID = id; connecting = true; connectionError = nil
        if connectedURL != nil && connectedURL != base {
            player.stop(); selectedChannel = nil; channels = []; device = nil; didRestore = false
        }
        loadTask = Task { [weak self] in
            do {
                let result = try await TunerClient().load(from: base)
                guard !Task.isCancelled, let self, self.connectionID == id else { return }
                self.connectedURL = base; self.device = result.device; self.channels = result.channels
                self.connecting = false; self.address = base.absoluteString
                UserDefaults.standard.set(base.absoluteString, forKey: "tunerAddress")
                self.restoreLibrary()
                self.guide.connect(device: result.device, at: base)
                self.showingSettings = false
            } catch {
                guard !Task.isCancelled, let self, self.connectionID == id else { return }
                self.connecting = false
                if let error = error as? URLError, [.notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .timedOut].contains(error.code) {
                    self.connectionError = "Can't reach your tuner. Check that your Mac and HDHomeRun are on the same network, then try again."
                } else { self.connectionError = error.localizedDescription }
            }
        }
    }

    func refresh() {
        guard !isDemo else { return }
        if let connectedURL { address = connectedURL.absoluteString }
        connect()
    }

    func watch(_ channel: Channel) {
        guard !channel.isProtected else { return }
        guard !isDemo || demoURL != nil else { return }
        selectedChannel = channel
        var url = channel.streamURL
        if let streamDuration, !url.isFileURL, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            var query = (components.queryItems ?? []).filter { $0.name != "duration" }
            query.append(URLQueryItem(name: "duration", value: String(streamDuration)))
            components.queryItems = query
            url = components.url ?? url
        }
        player.play(url, convertAudio: channel.needsAudioConversion)
        screen = .watch
    }

    func toggleFavorite(_ channel: Channel) { library.toggleFavorite(channel); persistLibrary() }

    func changeChannel(_ offset: Int) {
        let playable = channels.filter { !$0.isProtected }
        guard !playable.isEmpty else { return }
        let current = playable.firstIndex { $0.id == selectedChannel?.id } ?? (offset > 0 ? -1 : 0)
        watch(playable[(current + offset + playable.count) % playable.count])
    }

    /// Shows the controls over the picture and restarts the wait before they hide.
    func showControls() {
        lastActivity = Date()
        if !controlsVisible { controlsVisible = true }
        guard controlsTimer == nil else { return }
        controlsTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.hideControlsWhenIdle() }
        }
    }

    /// In the window, moving off the picture hides the controls without the wait.
    func pointerLeftPicture() {
        pointerOverControls = false
        if !isFullScreen, controlsCanHide { hideControls() }
    }

    // Controls stay while the pointer rests on them, while a panel is open,
    // while nothing is playing, and for VoiceOver, which reads them in place.
    private var controlsCanHide: Bool {
        player.state == .playing && !pointerOverControls && !showingSignal && !showingSettings
            && !NSWorkspace.shared.isVoiceOverEnabled
    }

    private func hideControlsWhenIdle() {
        guard controlsVisible, controlsCanHide, Date().timeIntervalSince(lastActivity) >= Self.controlsDelay else { return }
        hideControls()
        if isFullScreen, let window = mainWindow, window.isKeyWindow, window.frame.contains(NSEvent.mouseLocation) {
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }

    func hideControls() {
        controlsTimer?.invalidate(); controlsTimer = nil
        controlsVisible = false
    }

    private func playbackChanged(to state: PlaybackState) {
        keepDisplayAwake(state: state)
        showControls()
    }

    /// While a channel plays in full screen the display stays on, so the screen saver
    /// and screen lock don't start. macOS resumes its usual idle countdown afterwards.
    private func keepDisplayAwake(state: PlaybackState) {
        let watching = isFullScreen && (state == .playing || state == .opening)
        if watching, displayAwake == nil {
            displayAwake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled],
                                                                 reason: "Playing live TV in full screen")
        } else if !watching, let activity = displayAwake {
            ProcessInfo.processInfo.endActivity(activity); displayAwake = nil
        }
    }

    private func fullScreenChanged() {
        keepDisplayAwake(state: player.state)
        pointerOverControls = false
        showControls()
    }

    private func screenChanged() {
        pointerOverControls = false; showingSignal = false
        showControls()
        // Changing screens can hand the keyboard to a search field, which would
        // swallow Space and the arrow keys.
        DispatchQueue.main.async { [weak self] in self?.mainWindow?.makeFirstResponder(nil) }
    }
    static let controlsDelay: TimeInterval = 3

    func toggleFullScreen() {
        if miniPlayerVisible { miniPlayer.restore() }
        mainWindow?.toggleFullScreen(nil)
    }

    func toggleGuide() {
        if miniPlayerVisible { miniPlayer.restore(); screen = .guide }
        else if screen == .guide { screen = selectedChannel == nil ? .onNow : .watch }
        else { screen = .guide }
    }

    func show(_ screen: Screen) {
        if miniPlayerVisible { miniPlayer.restore() }
        self.screen = screen
    }

    /// Puts the keyboard in the search field on the current screen.
    func findChannel() {
        if miniPlayerVisible { miniPlayer.restore() }
        if screen == .watch { sidebarVisible = true }
        DispatchQueue.main.async { [weak self] in self?.searchFocusRequest = UUID() }
    }

    func stop() { player.stop() }

    func togglePlayback() {
        switch player.state {
        case .stopped, .idle:
            if let selectedChannel { watch(selectedChannel) }
        case .failed: player.retry()
        default: player.togglePause()
        }
    }

    func clearRecent() {
        library.clearRecent()
        persistLibrary()
    }

    private var libraryKey: String { "library.\(connectedURL?.absoluteString ?? "preview")" }
    private func restoreLibrary() {
        guard !didRestore else { return }
        library = UserDefaults.standard.data(forKey: libraryKey).flatMap { try? JSONDecoder().decode(ChannelLibrary.self, from: $0) } ?? ChannelLibrary()
        didRestore = true
    }
    private func persistLibrary() {
        guard !isDemo, let data = try? JSONEncoder().encode(library) else { return }
        UserDefaults.standard.set(data, forKey: libraryKey)
    }
}
