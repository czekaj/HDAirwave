import Foundation

public struct ChannelLibrary: Codable, Equatable, Sendable {
    public private(set) var favorites: Set<String> = []
    public private(set) var recent: [String] = []
    private var favoriteOverrides: [String: Bool] = [:]
    public init() {}

    public func isFavorite(_ channel: Channel) -> Bool {
        favoriteOverrides[channel.id] ?? (favorites.contains(channel.id) || channel.tunerFavorite)
    }
    public mutating func toggleFavorite(_ channel: Channel) {
        let enabled = !isFavorite(channel)
        favoriteOverrides[channel.id] = enabled
        if enabled { favorites.insert(channel.id) } else { favorites.remove(channel.id) }
    }
    public mutating func didPlay(_ channel: Channel) {
        recent.removeAll { $0 == channel.id }
        recent.insert(channel.id, at: 0)
        recent = Array(recent.prefix(20))
    }
    public mutating func clearRecent() { recent = [] }
    public func recentChannels(from channels: [Channel]) -> [Channel] {
        let byID = Dictionary(channels.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return recent.compactMap { byID[$0] }
    }
}
