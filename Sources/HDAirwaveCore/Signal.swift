import Foundation

/// How well a channel is received, in the percentages an HDHomeRun reports.
public struct Signal: Equatable, Sendable {
    public enum Level: Sendable { case good, fair, poor }

    /// Raw power of the broadcast at the tuner.
    public let strength: Int
    /// How cleanly the broadcast can be read. This predicts a clean picture best.
    public let quality: Int
    /// How much of the data arrives without errors. Below 100 the picture breaks up.
    /// Only known while a tuner is on the channel.
    public let symbolQuality: Int?

    public init(strength: Int, quality: Int, symbolQuality: Int? = nil) {
        self.strength = min(100, max(0, strength)); self.quality = min(100, max(0, quality))
        self.symbolQuality = symbolQuality.map { min(100, max(0, $0)) }
    }

    /// Thresholds for over-the-air channels: quality under 50 or lost data is poor,
    /// quality under 70 or strength under 75 is marginal.
    public var level: Level {
        if strength < 50 || quality < 50 || (symbolQuality ?? 100) < 100 { return .poor }
        if strength < 75 || quality < 70 { return .fair }
        return .good
    }
}

/// One tuner's entry in the HDHomeRun's `/status.json`. An idle tuner has no channel.
public struct TunerStatus: Decodable, Equatable, Sendable {
    public let resource: String
    public let channelNumber: String?
    public let signal: Signal?

    enum CodingKeys: String, CodingKey {
        case resource = "Resource", channelNumber = "VctNumber"
        case strength = "SignalStrengthPercent", quality = "SignalQualityPercent", symbolQuality = "SymbolQualityPercent"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        resource = (try? c.decode(String.self, forKey: .resource)) ?? ""
        channelNumber = try? c.decode(String.self, forKey: .channelNumber)
        if let strength = try? c.decode(Int.self, forKey: .strength), let quality = try? c.decode(Int.self, forKey: .quality) {
            signal = Signal(strength: strength, quality: quality, symbolQuality: try? c.decode(Int.self, forKey: .symbolQuality))
        } else { signal = nil }
    }
}

public extension Array where Element == TunerStatus {
    /// The reception of the tuner that is on this channel, if any.
    func signal(forChannel number: String) -> Signal? {
        first { $0.channelNumber == number && $0.signal != nil }?.signal
    }
}
