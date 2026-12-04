import Foundation

public struct Channel: Codable, Identifiable, Equatable, Sendable {
    public let number: String
    public let name: String
    public let streamURL: URL
    public let isHD: Bool
    public let isProtected: Bool
    public let tunerFavorite: Bool
    public let logoURL: URL?
    /// The tuner's audio codec name, such as "AC3", or "AC4" for ATSC 3.0 (NextGen TV).
    public let audioCodec: String?
    public var id: String { number }
    /// AC-4 audio needs conversion before the playback engine can play it.
    public var needsAudioConversion: Bool { audioCodec?.uppercased() == "AC4" }

    public init(number: String, name: String, streamURL: URL, isHD: Bool = false,
                isProtected: Bool = false, tunerFavorite: Bool = false, logoURL: URL? = nil, audioCodec: String? = nil) {
        self.number = number; self.name = name; self.streamURL = streamURL
        self.isHD = isHD; self.isProtected = isProtected; self.tunerFavorite = tunerFavorite
        self.logoURL = logoURL; self.audioCodec = audioCodec
    }

    enum CodingKeys: String, CodingKey { case number = "GuideNumber", name = "GuideName", streamURL = "URL", hd = "HD", drm = "DRM", favorite = "Favorite", tags = "Tags", logo = "ImageURL", audio = "AudioCodec" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        number = try c.decode(String.self, forKey: .number)
        name = try c.decode(String.self, forKey: .name)
        streamURL = try c.decode(URL.self, forKey: .streamURL)
        let tags = (try? c.decode(String.self, forKey: .tags))?.lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } ?? []
        func flag(_ key: CodingKeys) -> Bool {
            if let v = try? c.decode(Bool.self, forKey: key) { return v }
            if let v = try? c.decode(Int.self, forKey: key) { return v != 0 }
            return false
        }
        isHD = flag(.hd)
        isProtected = flag(.drm) || tags.contains("drm")
        tunerFavorite = flag(.favorite) || tags.contains("favorite")
        logoURL = try? c.decode(URL.self, forKey: .logo)
        audioCodec = try? c.decode(String.self, forKey: .audio)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(number, forKey: .number); try c.encode(name, forKey: .name)
        try c.encode(streamURL, forKey: .streamURL); try c.encode(isHD, forKey: .hd)
        try c.encode(isProtected, forKey: .drm); try c.encode(tunerFavorite, forKey: .favorite)
        try c.encodeIfPresent(logoURL, forKey: .logo); try c.encodeIfPresent(audioCodec, forKey: .audio)
    }

    public func matches(_ query: String) -> Bool {
        query.isEmpty || "\(number) \(name)".localizedStandardContains(query)
    }

    public static func sorted(_ channels: [Channel]) -> [Channel] {
        channels.sorted { $0.number.compare($1.number, options: .numeric) == .orderedAscending }
    }
}

public struct TunerDevice: Decodable, Equatable, Sendable {
    public let name: String
    public let model: String?
    public let firmware: String?
    public let tunerCount: Int?
    public let deviceAuth: String?
    /// The address the tuner reports for itself, such as `http://192.168.1.50`.
    public let baseURL: URL?
    enum CodingKeys: String, CodingKey {
        case name = "FriendlyName", model = "ModelNumber", firmware = "FirmwareVersion", tunerCount = "TunerCount", deviceAuth = "DeviceAuth", baseURL = "BaseURL"
    }
    public init(name: String, model: String? = nil, firmware: String? = nil, tunerCount: Int? = nil, deviceAuth: String? = nil, baseURL: URL? = nil) {
        self.name = name; self.model = model; self.firmware = firmware; self.tunerCount = tunerCount
        self.deviceAuth = deviceAuth; self.baseURL = baseURL
    }
}
