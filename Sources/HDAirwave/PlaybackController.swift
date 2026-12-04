import AppKit
import Combine
import VLCBridge

enum PlaybackState: Equatable {
    case idle, opening, playing, paused, stopped, failed(String)
    var isBusy: Bool { self == .opening }
    var isActive: Bool { self == .playing || self == .paused || self == .opening }
}

struct MediaTrack: Identifiable, Equatable {
    let id: Int32
    let name: String
}

// Every blocking VLC operation uses this serial worker. Its NSView stays retained
// by PlaybackController until shutdown finishes, including during window changes.
private final class VLCWorker: @unchecked Sendable {
    let queue = DispatchQueue(label: "io.github.czekaj.HDAirwave.playback", qos: .userInitiated)
    var player: OpaquePointer?
    var timer: DispatchSourceTimer?
    var generation = 0
    let lock = NSLock()
    private var requestedGeneration = 0

    func nextGeneration() -> Int {
        lock.lock(); defer { lock.unlock() }
        requestedGeneration += 1
        return requestedGeneration
    }
    func isLatest(_ token: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return token == requestedGeneration
    }
    func tracks(subtitles: Bool) -> [MediaTrack] {
        var values = [AWTrack](repeating: AWTrack(), count: 64)
        let count = aw_tracks(player, subtitles ? 1 : 0, &values, 64)
        return values.prefix(Int(count)).map { value in
            var name = value.name
            let text = withUnsafePointer(to: &name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) }
            }
            return MediaTrack(id: value.id, name: text)
        }
    }
}

@MainActor
final class PlaybackController: ObservableObject {
    @Published private(set) var state: PlaybackState = .idle
    @Published private(set) var engineError: String?
    @Published private(set) var ready = false
    @Published private(set) var resolution = ""
    /// Playback position in milliseconds. Not published: it changes on every poll and no view shows it.
    private(set) var elapsed: Int64 = 0
    @Published private(set) var audioTracks: [MediaTrack] = []
    @Published private(set) var subtitleTracks: [MediaTrack] = []
    @Published private(set) var selectedAudio: Int32 = -1
    @Published private(set) var selectedSubtitle: Int32 = -1
    @Published private(set) var captionsPreferred = false
    /// Explains missing sound on a channel whose audio can't be converted.
    @Published private(set) var audioNotice: String?
    @Published private(set) var convertedAudioStreams = -1
    private(set) var engineVolume: Int32 = -1
    private(set) var engineMuted = false
    @Published var volume: Double = 75 { didSet { updateVolume() } }
    @Published var muted = false { didSet { updateVolume() } }

    let videoView = VideoSurface()
    private let worker = VLCWorker()
    private let previewMode = ProcessInfo.processInfo.arguments.contains("--demo") || ProcessInfo.processInfo.arguments.contains("--playback-check")
    private var request = 0
    private var activeURL: URL?
    private var openedAt = Date()
    var cachingMilliseconds = 500
    var onStarted: (() -> Void)?
    private var didNotifyStarted = false
    private var captionPreferencePending = false
    private var preferredCaptionName: String?

    init() {
        volume = previewMode ? 75 : UserDefaults.standard.object(forKey: "volume") as? Double ?? 75
        captionsPreferred = previewMode ? false : UserDefaults.standard.bool(forKey: "captionsEnabled")
        preferredCaptionName = previewMode ? nil : UserDefaults.standard.string(forKey: "captionTrackName")
        startEngine()
    }

    private func startEngine() {
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Frameworks/VLC").path
        let installed = UserDefaults.standard.string(forKey: "vlcApplication") ?? "/Applications/VLC.app"
        let runtime = FileManager.default.fileExists(atPath: bundled + "/lib/libvlc.dylib") ? bundled : installed + "/Contents/MacOS"
        let view = videoView
        worker.queue.async { [worker, weak self] in
            worker.timer?.cancel(); worker.timer = nil
            var error = [CChar](repeating: 0, count: 2048)
            worker.player = aw_create(runtime, &error, 2048)
            let message = String(cString: error)
            if let player = worker.player {
                aw_set_view(player, Unmanaged.passUnretained(view).toOpaque())
            }
            let success = worker.player != nil
            Task { @MainActor [weak self] in
                self?.ready = success
                self?.engineError = success ? nil : (message.isEmpty ? "Install VLC 3 in Applications to enable playback." : message)
                self?.updateVolume()
            }
            let timer = DispatchSource.makeTimerSource(queue: worker.queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(500))
            timer.setEventHandler { [weak self, worker] in
                guard worker.player != nil, worker.generation != 0 else { return }
                let snapshot = aw_snapshot(worker.player)
                let audio = worker.tracks(subtitles: false)
                let subtitles = worker.tracks(subtitles: true)
                let generation = worker.generation
                Task { @MainActor [weak self] in self?.receive(snapshot, audio: audio, subtitles: subtitles, generation: generation) }
            }
            worker.timer = timer
            timer.resume()
        }
    }

    func chooseVLC() {
        let panel = NSOpenPanel()
        panel.title = "Choose VLC 3"; panel.message = "Select VLC.app to use its playback engine."
        panel.allowedContentTypes = [.application]; panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        UserDefaults.standard.set(url.path, forKey: "vlcApplication")
        startEngine()
    }

    func play(_ url: URL, convertAudio: Bool = false) {
        guard ready else { return }
        activeURL = url; state = .opening; openedAt = Date(); didNotifyStarted = false
        resolution = ""; elapsed = 0; audioTracks = []; subtitleTracks = []
        selectedSubtitle = -1; captionPreferencePending = true
        audioNotice = nil; convertedAudioStreams = -1
        request = worker.nextGeneration()
        let token = request, caching = cachingMilliseconds
        worker.queue.async { [worker, weak self] in
            guard worker.isLatest(token) else { return }
            worker.generation = token
            var reason = [CChar](repeating: 0, count: 256)
            let canConvert = convertAudio && aw_audio_conversion_available(&reason, 256) == 1
            if convertAudio && !canConvert {
                let message = String(cString: reason)
                Task { @MainActor [weak self] in
                    guard self?.request == token else { return }
                    self?.audioNotice = "No sound: this NextGen TV channel uses Dolby AC-4 audio. \(message)"
                }
            }
            let location = url.isFileURL ? "file://" + url.path : url.absoluteString
            let result = aw_play(worker.player, location, Int32(caching), canConvert ? 1 : 0)
            if result != 0 {
                Task { @MainActor [weak self] in
                    guard self?.request == token else { return }
                    self?.state = .failed("This channel could not start. Try another channel or reconnect your tuner.")
                }
            }
        }
        updateVolume()
    }

    func togglePause() {
        guard state == .playing || state == .paused else { return }
        let pause = state == .playing
        state = pause ? .paused : .playing
        worker.queue.async { [worker] in aw_pause(worker.player, pause ? 1 : 0) }
    }

    func stop() {
        request = worker.nextGeneration(); activeURL = nil; state = .stopped
        resolution = ""; audioTracks = []; subtitleTracks = []; elapsed = 0
        selectedSubtitle = -1; captionPreferencePending = false
        audioNotice = nil; convertedAudioStreams = -1
        let token = request
        worker.queue.async { [worker] in
            guard worker.isLatest(token) else { return }
            worker.generation = 0; aw_stop(worker.player)
        }
    }

    func retry() { if let activeURL { play(activeURL) } }

    func selectTrack(_ id: Int32, subtitles: Bool) {
        if subtitles {
            selectedSubtitle = id; captionsPreferred = id >= 0; captionPreferencePending = false
            if let track = subtitleTracks.first(where: { $0.id == id && id >= 0 }) { preferredCaptionName = track.name }
            saveCaptionPreference()
        } else { selectedAudio = id }
        worker.queue.async { [worker] in aw_track(worker.player, id, subtitles ? 1 : 0) }
    }

    func toggleCaptions() {
        setCaptionsEnabled(!captionsPreferred)
    }

    func setCaptionsEnabled(_ enabled: Bool) {
        if !enabled { selectTrack(-1, subtitles: true); return }
        captionsPreferred = true; saveCaptionPreference()
        let tracks = subtitleTracks.filter { $0.id >= 0 }
        guard let track = tracks.first(where: { $0.name == preferredCaptionName }) ?? tracks.first else {
            captionPreferencePending = true
            return
        }
        selectTrack(track.id, subtitles: true)
    }

    private func saveCaptionPreference() {
        guard !previewMode else { return }
        UserDefaults.standard.set(captionsPreferred, forKey: "captionsEnabled")
        UserDefaults.standard.set(preferredCaptionName, forKey: "captionTrackName")
    }

    private func updateVolume() {
        if !previewMode { UserDefaults.standard.set(volume, forKey: "volume") }
        let value = Int32(max(0, min(100, volume))), mute = muted
        worker.queue.async { [worker] in aw_volume(worker.player, value, mute ? 1 : 0) }
    }

    private func receive(_ snapshot: AWSnapshot, audio: [MediaTrack], subtitles: [MediaTrack], generation: Int) {
        guard generation == request, activeURL != nil else { return }
        elapsed = snapshot.time
        if snapshot.width > 0 { update(\.resolution, "\(snapshot.width) × \(snapshot.height)") }
        update(\.audioTracks, audio); update(\.subtitleTracks, subtitles)
        update(\.selectedAudio, snapshot.audioTrack); update(\.selectedSubtitle, snapshot.subtitleTrack)
        if captionPreferencePending, let first = subtitles.first(where: { $0.id >= 0 }) {
            let preferred = subtitles.first(where: { $0.id >= 0 && $0.name == preferredCaptionName }) ?? first
            selectTrack(captionsPreferred ? preferred.id : -1, subtitles: true)
        }
        engineVolume = snapshot.volume; engineMuted = snapshot.muted == 1
        if snapshot.convertedAudio != convertedAudioStreams && snapshot.convertedAudio >= 0 {
            convertedAudioStreams = Int(snapshot.convertedAudio)
            if snapshot.convertedAudio == 0 {
                audioNotice = "No sound: this channel's Dolby AC-4 audio uses a format HDAirwave can't decode yet."
            }
        }
        switch snapshot.state {
        case 3:
            update(\.state, .playing)
            if !didNotifyStarted { didNotifyStarted = true; onStarted?() }
        case 4: update(\.state, .paused)
        case 6: update(\.state, .failed("The stream ended. Reconnect to return to live TV."))
        case 7: update(\.state, .failed("This channel is unavailable. All tuners may be in use, the signal may be weak, or this broadcast may require content protection."))
        default:
            if !didNotifyStarted && Date().timeIntervalSince(openedAt) > 18 {
                state = .failed("The channel is taking too long to tune. Check your connection or try another channel.")
                worker.queue.async { [worker] in worker.generation = 0; aw_stop(worker.player) }
            }
        }
    }

    /// Publishes only real changes. The engine is polled twice a second, and every
    /// published write redraws the views that observe playback.
    private func update<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<PlaybackController, Value>, _ value: Value) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }

    func shutdown(completion: @escaping () -> Void) {
        request = worker.nextGeneration()
        worker.queue.async { [worker, videoView] in
            worker.timer?.cancel(); worker.timer = nil
            aw_destroy(worker.player); worker.player = nil
            // AppKit enters a nested run loop for terminateLater. Schedule in its
            // common modes so shutdown can reply even when quit began in a Task.
            RunLoop.main.perform(inModes: [.common]) { _ = videoView; completion() }
        }
    }
}

final class VideoSurface: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true; layer?.backgroundColor = NSColor.black.cgColor
        autoresizingMask = [.width, .height]
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var acceptsFirstResponder: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
