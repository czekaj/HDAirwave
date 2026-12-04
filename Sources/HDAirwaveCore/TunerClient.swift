import Foundation

public enum TunerError: LocalizedError, Equatable {
    case invalidAddress, invalidResponse, http(Int), invalidStream, emptyLineup
    public var errorDescription: String? {
        switch self {
        case .invalidAddress: return "Enter your tuner's IP address or hostname."
        case .invalidResponse: return "Couldn't read the tuner's channel list. Check the address and try again."
        case .http(let status): return "The tuner responded with an error (HTTP \(status)). Check the address and try again."
        case .invalidStream: return "The channel list points to a different device. Check the tuner address."
        case .emptyLineup: return "Your tuner has no channels. Scan for channels in the HDHomeRun app, then refresh."
        }
    }
}

public struct TunerLineup: Sendable {
    public let device: TunerDevice
    public let channels: [Channel]
}

public struct TunerClient: Sendable {
    /// HDHomeRun tuners answer to this name on most home networks.
    public static let defaultAddress = "hdhomerun.local"

    let session: URLSession
    public init(session: URLSession? = nil) { self.session = session ?? URLSession(configuration: .ephemeral) }

    public static func baseURL(for address: String) throws -> URL {
        let input = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, !input.contains(where: { $0.isWhitespace }),
              var parts = URLComponents(string: input.contains("://") ? input : "http://\(input)"),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil,
              ["", "/", "/lineup.html", "/lineup.json", "/discover.json"].contains(parts.path),
              parts.port == nil || (1...65535).contains(parts.port!) else { throw TunerError.invalidAddress }
        parts.path = ""; parts.scheme = parts.scheme?.lowercased()
        guard let url = parts.url else { throw TunerError.invalidAddress }
        return url
    }

    public func load(from baseURL: URL) async throws -> TunerLineup {
        async let device = deviceInfo(from: baseURL)
        let data = try await fetch(baseURL.appendingPathComponent("lineup.json"))
        guard let decoded = try? JSONDecoder().decode([Channel].self, from: data) else { throw TunerError.invalidResponse }
        guard !decoded.isEmpty else { throw TunerError.emptyLineup }
        var ids = Set<String>()
        let channels = decoded.filter { ids.insert($0.id).inserted }
        // Streams must come from this tuner: the address entered, or the address the
        // tuner reports for itself when it was reached by name (hdhomerun.local).
        let info = await device
        let hosts = Set([baseURL.host, info.baseURL?.host].compactMap { $0?.lowercased() })
        guard channels.allSatisfy({
            hosts.contains($0.streamURL.host?.lowercased() ?? "") &&
            ["http", "https"].contains($0.streamURL.scheme ?? "") &&
            $0.streamURL.user == nil && $0.streamURL.password == nil
        }) else { throw TunerError.invalidStream }
        return TunerLineup(device: info, channels: Channel.sorted(channels))
    }

    /// What each tuner is doing right now, including the signal of channels being watched.
    public func status(from baseURL: URL) async throws -> [TunerStatus] {
        let data = try await fetch(baseURL.appendingPathComponent("status.json"))
        guard let decoded = try? JSONDecoder().decode([TunerStatus].self, from: data) else { throw TunerError.invalidResponse }
        return decoded
    }

    private func deviceInfo(from baseURL: URL) async -> TunerDevice {
        if let data = try? await fetch(baseURL.appendingPathComponent("discover.json")),
           let info = try? JSONDecoder().decode(TunerDevice.self, from: data) { return info }
        return TunerDevice(name: "HDHomeRun")
    }

    private func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw TunerError.invalidResponse }
        guard (200..<300).contains(response.statusCode) else { throw TunerError.http(response.statusCode) }
        guard data.count < 4_000_000 else { throw TunerError.invalidResponse }
        return data
    }
}
