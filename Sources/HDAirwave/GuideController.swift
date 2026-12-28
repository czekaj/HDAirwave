import Foundation
import HDAirwaveCore

@MainActor
final class GuideController: ObservableObject {
    @Published private(set) var guide: ProgramGuide?
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    @Published var enabled: Bool {
        didSet {
            guard !isPreview else { return }
            UserDefaults.standard.set(enabled, forKey: "hdhomerunGuideEnabled")
            if enabled { refresh() }
            else { task?.cancel(); generation = UUID(); loading = false; guide = nil; liveGuide = nil; error = nil }
        }
    }
    let isPreview: Bool
    private var liveGuide: ProgramGuide?
    private var auth: String?
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private var deviceKey: URL?
    private var lastAttempt = Date.distantPast

    init(isPreview: Bool) {
        self.isPreview = isPreview
        enabled = isPreview || (UserDefaults.standard.object(forKey: "hdhomerunGuideEnabled") as? Bool ?? true)
    }

    func connect(device: TunerDevice, at url: URL) {
        task?.cancel(); generation = UUID(); loading = false; error = nil
        if deviceKey != url { guide = nil; liveGuide = nil }
        deviceKey = url; auth = device.deviceAuth
        if enabled { refresh() }
    }

    func refreshIfNeeded(at date: Date = Date()) {
        guard !isPreview, enabled, auth != nil, !loading,
              date.timeIntervalSince(lastAttempt) > 300,
              date.timeIntervalSince(liveGuide?.loadedAt ?? .distantPast) > 1800 else { return }
        refresh()
    }

    func refresh(start: Date = Date()) {
        guard !isPreview, enabled else { return }
        guard let auth, !auth.isEmpty else { error = GuideError.noDeviceAuth.localizedDescription; return }
        task?.cancel()
        let token = UUID(); generation = token; loading = true; error = nil
        lastAttempt = Date()
        task = Task { [weak self] in
            do {
                let loaded = try await GuideClient().load(deviceAuth: auth, start: start)
                guard !Task.isCancelled, let self, self.generation == token else { return }
                self.guide = loaded
                if start <= Date(), start.addingTimeInterval(4 * 3600) > Date() { self.liveGuide = loaded }
                self.loading = false
            } catch {
                guard !Task.isCancelled, let self, self.generation == token else { return }
                self.loading = false
                self.error = (error as? GuideError)?.localizedDescription ?? "Couldn't load the program guide. Check your connection and try again."
            }
        }
    }

    func nowAndNext(_ channel: Channel, at date: Date) -> (now: GuideProgram?, next: GuideProgram?) {
        let current = liveGuide?.nowAndNext(for: channel, at: date) ?? (now: nil, next: nil)
        if current.now != nil { return current }
        return guide?.nowAndNext(for: channel, at: date) ?? current
    }

    func logoURL(_ channel: Channel) -> URL? {
        guide?.channel(for: channel)?.logoURL ?? liveGuide?.channel(for: channel)?.logoURL ?? channel.logoURL
    }

    /// Sample listings. The second program of each channel is the one that's on.
    func loadPreview(channels: [Channel], pictures: URL) {
        guard isPreview else { return }
        ArtworkCache.shared.allowsFiles = true
        let base = GuideWindow(containing: Date()).start.addingTimeInterval(-1800)
        let listings: [(category: String, programs: [(title: String, minutes: Double)])] = [
            ("News", [("Bay Area Today", 30), ("The Morning Report", 60), ("Local Stories", 30), ("News at Noon", 60), ("Around the Bay", 30), ("Afternoon Update", 60)]),
            ("Lifestyle", [("City Life", 30), ("In the Kitchen", 30), ("Coast to Coast", 60), ("Bay Area Living", 30), ("The Interview", 60), ("On the Record", 60)]),
            ("Drama", [("Second Chances", 30), ("Harbor Lights", 60), ("Harbor Lights", 60), ("The Long Way Home", 90)]),
            ("Sports", [("Pregame", 30), ("Saturday Soccer", 120), ("Scoreboard", 30), ("Game Recap", 60)]),
            ("Documentary", [("History Hour", 30), ("Wild Places", 60), ("Science Now", 30), ("Family Roots", 60), ("How It Works", 30), ("The Great Outdoors", 60)]),
            ("Game show", [("Quick Thinking", 30), ("Beat the Clock", 30), ("Name That Place", 30), ("Quick Thinking", 30), ("The Big Question", 60), ("Beat the Clock", 60)]),
            ("Talk", [("Good Neighbors", 30), ("The Daily Conversation", 60), ("Ask the Doctor", 60), ("Money Matters", 30), ("Good Neighbors", 60)]),
            ("Movies", [("Movie Preview", 30), ("The Last Train West", 120), ("Moonlight Over Monterey", 120)])
        ]
        let stations = channels.enumerated().map { index, channel in
            let listing = listings[index % listings.count]
            var start = base
            let programs = listing.programs.enumerated().map { slot, entry in
                defer { start += entry.minutes * 60 }
                let picture = pictures.appendingPathComponent("\(channel.number).jpg")
                return GuideProgram(channelID: channel.id, start: start, end: start + entry.minutes * 60, title: entry.title,
                                    synopsis: "Sample listing. Connect your HDHomeRun to see real programs and station logos.",
                                    artworkURL: slot == 1 && FileManager.default.fileExists(atPath: picture.path) ? picture : nil,
                                    categories: [listing.category])
            }
            return GuideChannel(id: channel.id, number: channel.number, names: [channel.name], programs: programs)
        }
        guide = ProgramGuide(channels: stations); liveGuide = guide
    }
}
