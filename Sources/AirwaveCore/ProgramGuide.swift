import Foundation

public struct GuideProgram: Codable, Identifiable, Equatable, Sendable {
    public let channelID: String
    public let start: Date
    public let end: Date
    public let title: String
    public let episodeTitle: String?
    public let episodeNumber: String?
    public let synopsis: String?
    public let artworkURL: URL?
    public let categories: [String]
    public var id: String { "\(channelID)|\(start.timeIntervalSince1970)|\(title)" }
    public init(channelID: String, start: Date, end: Date, title: String, episodeTitle: String? = nil,
                episodeNumber: String? = nil, synopsis: String? = nil, artworkURL: URL? = nil, categories: [String] = []) {
        self.channelID = channelID; self.start = start; self.end = end; self.title = title
        self.episodeTitle = episodeTitle; self.episodeNumber = episodeNumber; self.synopsis = synopsis
        self.artworkURL = artworkURL; self.categories = categories
    }
    public func isOnAir(at date: Date) -> Bool { start <= date && date < end }
    public func progress(at date: Date) -> Double {
        guard end > start else { return 0 }
        return min(1, max(0, date.timeIntervalSince(start) / end.timeIntervalSince(start)))
    }
    public func minutesRemaining(at date: Date) -> Int { max(0, Int(ceil(end.timeIntervalSince(date) / 60))) }
}

public struct GuideChannel: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let number: String?
    public let names: [String]
    public let logoURL: URL?
    public let programs: [GuideProgram]
    public var name: String { names.first ?? number ?? id }
    public init(id: String, number: String? = nil, names: [String], logoURL: URL? = nil, programs: [GuideProgram]) {
        self.id = id; self.number = number; self.names = names; self.logoURL = logoURL
        var seen = Set<String>()
        self.programs = programs.filter { $0.end > $0.start && seen.insert($0.id).inserted }.sorted { $0.start < $1.start }
    }
}

public struct ProgramGuide: Codable, Equatable, Sendable {
    public let channels: [GuideChannel]
    public let loadedAt: Date
    public init(channels: [GuideChannel], loadedAt: Date = Date()) { self.channels = channels; self.loadedAt = loadedAt }
    public func channel(for channel: Channel, mappings: [String: String] = [:]) -> GuideChannel? {
        if let override = mappings[channel.id] { return channels.first { $0.id == override } }
        let numbered = channels.filter { $0.number == channel.number || $0.id == channel.number || $0.names.contains(channel.number) }
        if numbered.count == 1 { return numbered[0] }
        let name = Self.normalized(channel.name)
        let named = channels.filter { $0.names.contains { Self.normalized($0) == name } }
        return named.count == 1 ? named[0] : nil
    }
    public func nowAndNext(for channel: Channel, at date: Date, mappings: [String: String] = [:]) -> (now: GuideProgram?, next: GuideProgram?) {
        let programs = self.channel(for: channel, mappings: mappings)?.programs ?? []
        let now = programs.first { $0.isOnAir(at: date) }
        let next = programs.first { $0.start >= (now?.end ?? date) }
        return (now, next)
    }
    private static func normalized(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .filter { $0.isLetter || $0.isNumber }
    }
}

public struct GuideWindow: Equatable, Sendable {
    public var start: Date
    public let duration: TimeInterval
    public var end: Date { start.addingTimeInterval(duration) }
    public init(containing date: Date, duration: TimeInterval = 3 * 3600) {
        start = Date(timeIntervalSince1970: floor(date.timeIntervalSince1970 / 1800) * 1800)
        self.duration = duration
    }
    public func fraction(for date: Date) -> Double { min(1, max(0, date.timeIntervalSince(start) / duration)) }
    public func includes(_ program: GuideProgram) -> Bool { program.start < end && program.end > start }
    public mutating func move(_ direction: Int) { start = start.addingTimeInterval(Double(direction) * duration) }
}

public enum GuideError: LocalizedError, Equatable {
    case noDeviceAuth, unavailable(Int), invalidData, emptyGuide, tooLarge
    public var errorDescription: String? {
        switch self {
        case .noDeviceAuth: "Connect your HDHomeRun before loading its program guide."
        case .unavailable(let status): "HDHomeRun guide is unavailable (HTTP \(status)). Check that guide access is available for your tuner and try again."
        case .invalidData: "The guide returned unreadable listings."
        case .emptyGuide: "The guide has no listings for this time range."
        case .tooLarge: "The guide response is too large to load. Try again."
        }
    }
}
