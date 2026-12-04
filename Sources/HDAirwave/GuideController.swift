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
                self.error = (error as? GuideError)?.localizedDescription ?? "Couldn't load the HDHomeRun guide. Check your connection and try again."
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

    func loadPreview(channels: [Channel]) {
        guard isPreview else { return }
        let base = GuideWindow(containing: Date()).start.addingTimeInterval(-1800)
        let titles = [
            ["Bay Area Today", "The Morning Report", "Local Stories", "The Daily Brief", "News at Noon", "Around the Bay", "Afternoon Update", "Evening News"],
            ["City Life", "In the Kitchen", "Coast to Coast", "The Interview", "Bay Area Living", "On the Record", "Today's Headlines", "The Big Picture"],
            ["Wild Places", "History Hour", "Science Now", "Family Roots", "Independent Voices", "Evening Report", "How It Works", "The Great Outdoors"]
        ]
        let stations = channels.enumerated().map { index, channel in
            let names = titles[index == 4 ? 2 : index % 2]
            let programs = names.enumerated().map { slot, title in
                GuideProgram(channelID: channel.id, start: base.addingTimeInterval(Double(slot) * 1800),
                             end: base.addingTimeInterval(Double(slot + 1) * 1800), title: title,
                             episodeTitle: slot % 2 == 0 ? "A fresh perspective" : nil,
                             synopsis: "Sample program information for the local interface preview. Connect your HDHomeRun to see real listings and station logos.",
                             categories: index == 4 ? ["Documentary"] : ["News"])
            }
            return GuideChannel(id: channel.id, number: channel.number, names: [channel.name], programs: programs)
        }
        guide = ProgramGuide(channels: stations); liveGuide = guide
    }
}
