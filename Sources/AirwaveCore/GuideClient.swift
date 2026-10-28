import Foundation

public struct GuideClient: Sendable {
    private let session: URLSession
    public init(session: URLSession? = nil) { self.session = session ?? URLSession(configuration: .ephemeral) }
    public func load(deviceAuth: String, start: Date = Date()) async throws -> ProgramGuide {
        guard !deviceAuth.isEmpty else { throw GuideError.noDeviceAuth }
        var components = URLComponents(string: "https://api.hdhomerun.com/api/guide")!
        components.queryItems = [URLQueryItem(name: "DeviceAuth", value: deviceAuth),
                                 URLQueryItem(name: "Start", value: String(Int64(start.timeIntervalSince1970))),
                                 URLQueryItem(name: "Duration", value: "4")]
        var request = URLRequest(url: components.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw GuideError.invalidData }
        guard response.statusCode == 200 else { throw GuideError.unavailable(response.statusCode) }
        return try Self.decode(data)
    }
    public static func decode(_ data: Data) throws -> ProgramGuide {
        guard data.count <= 25_000_000 else { throw GuideError.tooLarge }
        guard let decoded = try? JSONDecoder().decode([Entry].self, from: data) else { throw GuideError.invalidData }
        var ids = Set<String>()
        let channels = decoded.filter { ids.insert($0.GuideNumber).inserted }.map { entry in
            GuideChannel(id: entry.GuideNumber, number: entry.GuideNumber, names: [entry.GuideName ?? entry.GuideNumber],
                         logoURL: entry.ImageURL, programs: (entry.Guide ?? []).map { p in
                GuideProgram(channelID: entry.GuideNumber, start: Date(timeIntervalSince1970: p.StartTime),
                             end: Date(timeIntervalSince1970: p.EndTime), title: p.Title, episodeTitle: p.EpisodeTitle,
                             episodeNumber: p.EpisodeNumber, synopsis: p.Synopsis, artworkURL: p.ImageURL, categories: p.Filter ?? [])
            })
        }
        guard !channels.isEmpty else { throw GuideError.emptyGuide }
        return ProgramGuide(channels: channels)
    }
    private struct Entry: Decodable {
        let GuideNumber: String
        let GuideName: String?
        let ImageURL: URL?
        let Guide: [Airing]?
    }
    private struct Airing: Decodable {
        let StartTime: Double
        let EndTime: Double
        let Title: String
        let EpisodeTitle: String?
        let EpisodeNumber: String?
        let Synopsis: String?
        let ImageURL: URL?
        let Filter: [String]?
    }
}
