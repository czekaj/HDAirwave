import SwiftUI
import AppKit
import HDAirwaveCore

@MainActor
final class ArtworkCache {
    static let shared = ArtworkCache()
    private let images = NSCache<NSURL, NSImage>()
    private var requests: [URL: Task<NSImage?, Never>] = [:]
    private let session: URLSession
    /// Only for sample listings. Real listings come from the network and may not name local files.
    var allowsFiles = false
    init() {
        images.totalCostLimit = 96 * 1024 * 1024   // a full screen of program pictures
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(memoryCapacity: 8 * 1024 * 1024, diskCapacity: 64 * 1024 * 1024)
        session = URLSession(configuration: configuration)
    }
    func image(at url: URL) async -> NSImage? {
        if allowsFiles, url.isFileURL { return NSImage(contentsOf: url) }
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

/// A station's logo in a list. Under the pointer it offers to play the channel.
struct PlayableLogo: View {
    let channel: Channel
    let url: URL?
    let offersPlay: Bool
    var size: CGFloat = 44
    var body: some View {
        ChannelLogo(channel: channel, url: url, size: size).overlay {
            if channel.isProtected || offersPlay {
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).fill(.black.opacity(0.55))
                    .overlay { Image(systemName: channel.isProtected ? "lock.fill" : "play.fill").font(.system(size: size * 0.36)).foregroundStyle(.white) }
            }
        }
    }
}

struct ChannelLogo: View {
    let channel: Channel
    let url: URL?
    var size: CGFloat = 42
    @State private var image: NSImage?
    @State private var lightBackground = false
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(image == nil ? Theme.station(channel) : lightBackground ? Color.white.opacity(0.93) : Theme.panel)
            if let image {
                Image(nsImage: image).resizable().scaledToFit().padding(size * 0.09)
            } else {
                // Without a logo, show the station's short name. The channel number is always shown beside it.
                Text(channel.monogram).font(.system(size: size * (channel.monogram.count > 3 ? 0.25 : 0.3), weight: .semibold, design: .rounded))
                    .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
            .task(id: url) {
                image = nil
                if let url {
                    let loaded = await ArtworkCache.shared.image(at: url)
                    if !Task.isCancelled {
                        lightBackground = loaded.map(Self.needsLightBackground) ?? false
                        image = loaded
                    }
                }
            }
    }

    // Ignore transparent pixels: many station marks are white artwork with no
    // background. Averaging the whole image would misclassify those as dark.
    private static func needsLightBackground(_ image: NSImage) -> Bool {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 24, pixelsHigh: 24,
                                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return false }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.clear(CGRect(x: 0, y: 0, width: 24, height: 24))
        image.draw(in: NSRect(x: 0, y: 0, width: 24, height: 24), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        var luminance = 0.0, weight = 0.0
        for x in 0..<24 {
            for y in 0..<24 {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), color.alphaComponent > 0.15 else { continue }
                let alpha = color.alphaComponent
                luminance += (color.redComponent * 0.2126 + color.greenComponent * 0.7152 + color.blueComponent * 0.0722) * alpha
                weight += alpha
            }
        }
        return weight > 0 && luminance / weight < 0.5
    }
}
