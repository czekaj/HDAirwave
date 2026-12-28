import SwiftUI
import CoreImage
import HDAirwaveCore

/// The color a program casts on the window: its artwork, blurred until only light
/// is left. Worked out once per picture, so it costs nothing while video plays.
struct RoomLight: View {
    let channel: Channel?
    let artwork: URL?
    /// Turned down behind screens that are mostly text.
    var dimmed = false
    @State private var light: NSImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Color.black
            LinearGradient(colors: [Theme.station(channel).opacity(0.75), Theme.station(channel).opacity(0.15)], startPoint: .top, endPoint: .bottom)
            Color.clear.overlay { if let light { Image(nsImage: light).resizable().interpolation(.high).scaledToFill().transition(.opacity) } }
            LinearGradient(colors: [.black.opacity(dimmed ? 0.55 : 0.3), .black.opacity(dimmed ? 0.78 : 0.62)], startPoint: .top, endPoint: .bottom)
        }
        .clipped().accessibilityHidden(true)
        .task(id: artwork) {
            var next: NSImage?
            if let artwork, let image = await ArtworkCache.shared.image(at: artwork) { next = Self.blurred(image) }
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.7)) { light = next }
        }
    }

    private static let context = CIContext()
    private static func blurred(_ image: NSImage) -> NSImage? {
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil), source.width > 0 else { return nil }
        let scale = 96 / CGFloat(source.width)
        let small = CIImage(cgImage: source).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let result = small.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 11])
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.35]).cropped(to: small.extent)
        return context.createCGImage(result, from: small.extent).map { NSImage(cgImage: $0, size: small.extent.size) }
    }
}

/// A program's picture. Without one, the channel's number on its color.
struct ProgramPicture: View {
    let channel: Channel
    let artwork: URL?
    let logo: URL?
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                LinearGradient(colors: [Theme.station(channel), Theme.station(channel).opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .background(Color.black)
                if let logo, artwork == nil {
                    ChannelLogo(channel: channel, url: logo, size: geometry.size.height * 0.46)
                } else {
                    Text(channel.number).font(Theme.display(geometry.size.height * 0.4, .bold)).minimumScaleFactor(0.5).lineLimit(1).padding(.horizontal, 12)
                }
                if let artwork { RemoteArtwork(url: artwork, fit: false).frame(width: geometry.size.width, height: geometry.size.height).clipped() }
            }.frame(width: geometry.size.width, height: geometry.size.height)
        }.accessibilityHidden(true)
    }
}
