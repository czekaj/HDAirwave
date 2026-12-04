import Foundation
import HDAirwaveCore

struct SignalSample: Identifiable, Equatable {
    let date: Date
    let signal: Signal
    var id: Date { date }
}

/// Reads the playing channel's reception from the tuner every two seconds and keeps
/// the last half hour for the signal chart. Views observe it directly, so a new
/// reading redraws the signal display and nothing else.
@MainActor
final class SignalMonitor: ObservableObject {
    struct Source { let channel: Channel; let tuner: URL? }   // no tuner: sample readings for demo mode

    @Published private(set) var current: Signal?
    @Published private(set) var history: [SignalSample] = []
    private var channelID: String?
    private var task: Task<Void, Never>?
    private let client = TunerClient()
    private static let historyLimit = 900

    /// `source` returns the channel being played, or nil when nothing is streaming.
    func start(source: @escaping @MainActor () -> Source?) {
        task?.cancel()
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if let playing = source() {
                    if playing.channel.id != self.channelID {
                        self.channelID = playing.channel.id; self.current = nil
                        // Demo mode starts with a few minutes of sample readings so the chart has something to show.
                        self.history = playing.tuner == nil ? stride(from: -360.0, to: 0, by: 2).map { SignalSample(date: Date().addingTimeInterval($0), signal: Self.sample(at: Date().addingTimeInterval($0))) } : []
                    }
                    let reading = await self.read(playing)
                    if Task.isCancelled { return }
                    if source()?.channel.id == playing.channel.id { self.record(reading) }
                } else if self.current != nil { self.current = nil }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func read(_ source: Source) async -> Signal? {
        guard let tuner = source.tuner else { return Self.sample(at: Date()) }
        return (try? await client.status(from: tuner))?.signal(forChannel: source.channel.number)
    }

    private static func sample(at date: Date) -> Signal {
        let time = date.timeIntervalSinceReferenceDate
        return Signal(strength: 91 + Int(4 * sin(time / 40)), quality: 80 + Int(7 * sin(time / 55) + 3 * sin(time / 9)), symbolQuality: 100)
    }

    private func record(_ signal: Signal?) {
        if current != signal { current = signal }
        guard let signal else { return }
        history.append(SignalSample(date: Date(), signal: signal))
        if history.count > Self.historyLimit { history.removeFirst(history.count - Self.historyLimit) }
    }
}
