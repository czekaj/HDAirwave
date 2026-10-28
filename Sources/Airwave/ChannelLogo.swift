import SwiftUI
import AirwaveCore

@MainActor
private final class ArtworkCache {
    static let shared = ArtworkCache()
    private let images = NSCache<NSURL, NSImage>()
    private var requests: [URL: Task<NSImage?, Never>] = [:]
    private let session: URLSession
    init() {
        images.totalCostLimit = 24 * 1024 * 1024
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(memoryCapacity: 8 * 1024 * 1024, diskCapacity: 64 * 1024 * 1024)
        session = URLSession(configuration: configuration)
    }
    func image(at url: URL) async -> NSImage? {
        guard ["https", "http"].contains(url.scheme ?? ""), url.user == nil, url.password == nil else { return nil }
        if let cached = images.object(forKey: url as NSURL) { return cached }
        if let existing = requests[url] { return await existing.value }
        let request = Task { [session] () -> NSImage? in
            do {
                let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 10)
                let (data, response) = try await session.data(for: request)
                guard let response = response as? HTTPURLResponse, response.statusCode == 200,
                      data.count <= 4_000_000, response.mimeType?.hasPrefix("image/") == true else { return nil }
                return NSImage(data: data)
            } catch { return nil }
        }
        requests[url] = request
        let image = await request.value
        requests[url] = nil
        if let image { images.setObject(image, forKey: url as NSURL, cost: Int(image.size.width * image.size.height * 4)) }
        return image
    }
}

struct RemoteArtwork: View {
    let url: URL
    var fit = true
    @State private var image: NSImage?
    var body: some View {
        Group {
            if let image {
                if fit { Image(nsImage: image).resizable().scaledToFit() }
                else { Image(nsImage: image).resizable().scaledToFill() }
            } else { Color.clear }
        }.task(id: url) {
            image = nil
            let loaded = await ArtworkCache.shared.image(at: url)
            if !Task.isCancelled { image = loaded }
        }
    }
}

struct ChannelLogo: View {
    let channel: Channel
    let url: URL?
    var size: CGFloat = 42
    @State private var image: NSImage?
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.2).fill(image == nil ? Theme.accent.opacity(0.055) : Color.white.opacity(0.93))
            if let image {
                Image(nsImage: image).resizable().scaledToFit().padding(size * 0.09)
            } else {
                Text(channel.number).font(.system(size: size * 0.3, weight: .semibold, design: .rounded)).foregroundStyle(Theme.accent)
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
            .task(id: url) {
                image = nil
                if let url {
                    let loaded = await ArtworkCache.shared.image(at: url)
                    if !Task.isCancelled { image = loaded }
                }
            }
    }
}
