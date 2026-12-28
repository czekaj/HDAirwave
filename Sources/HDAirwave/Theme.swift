import SwiftUI
import HDAirwaveCore

// The program lights the room: color comes from what's on air, and everything
// around it is white on glass. The mint of the app icon appears only in the icon.
enum Theme {
    static let secondary = Color.white.opacity(0.68)
    static let tertiary = Color.white.opacity(0.45)
    static let line = Color.white.opacity(0.1)
    static let fill = Color.white.opacity(0.07)
    static let fillStrong = Color.white.opacity(0.16)
    static let panel = Color(hex: 0x1C1D21)
    static let warning = Color(hex: 0xFFC46B)

    /// Titles and channel numbers.
    static func display(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight).width(.expanded)
    }

    /// A channel without artwork takes one of the colors of a TV color bar pattern,
    /// always the same one for the same channel number.
    static func station(_ channel: Channel?) -> Color {
        guard let channel, let major = Int(channel.number.prefix { $0.isNumber }) else { return bars[6] }
        return bars[major % bars.count]
    }
    private static let bars = [0x4A5160, 0x94661A, 0x14717C, 0x2B7045, 0x7E3070, 0x99392E, 0x2F4C9E].map { Color(hex: $0) }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 255) / 255,
                  green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255, opacity: 1)
    }
}

extension View {
    /// Liquid Glass where macOS has it, and the standard blurred material before that.
    /// The glass lies behind the content, so live video inside a panel keeps drawing.
    /// `shade` darkens it where white text lies over a bright picture.
    func glassPanel<S: InsettableShape>(_ shape: S, shade: Double = 0.35) -> some View {
        background { GlassSurface(shape: shape, shade: shade) }
    }

    /// A channel in a list: lit while it's the one playing, and faintly under the pointer.
    func channelSurface(selected: Bool, hovered: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return background { shape.fill(Color.white.opacity(selected ? 0.17 : hovered ? 0.08 : 0)) }
            .overlay { shape.strokeBorder(Color.white.opacity(selected ? 0.16 : 0)) }
            .contentShape(shape)
    }

    /// Lets a scrolling list fade out under what's above it.
    func fadesAtTop(_ height: CGFloat = 12) -> some View {
        mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: height)
                Color.black
            }.ignoresSafeArea()
        }
    }
}

private struct GlassSurface<S: InsettableShape>: View {
    let shape: S
    let shade: Double
    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { Color.clear.glassEffect(.regular.tint(.black.opacity(shade)), in: shape) } else { material }
        #else
        material
        #endif
    }
    private var material: some View {
        shape.fill(.ultraThinMaterial).overlay { shape.fill(Color.black.opacity(shade)) }.overlay { shape.strokeBorder(Theme.line) }
    }
}

/// The kinds of program people scan a guide for. The rest go without a symbol.
struct Genre {
    let symbol: String
    let color: Color
    init?(_ categories: [String]) {
        let names = categories.joined(separator: " ").lowercased()
        if names.contains("news") { symbol = "newspaper.fill"; color = Color(hex: 0x9CC2FF) }
        else if names.contains("sport") { symbol = "trophy.fill"; color = Color(hex: 0x9BE3AE) }
        else if names.contains("movie") || names.contains("film") { symbol = "film.fill"; color = Color(hex: 0xE2B0FF) }
        else if names.contains("kid") || names.contains("child") { symbol = "teddybear.fill"; color = Color(hex: 0xFFD58A) }
        else { return nil }
    }
}

/// A plain icon or word that lights up under the pointer, and stays lit while active.
struct QuietButtonStyle: ButtonStyle {
    var active = false
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, active: active) }

    private struct Face: View {
        let configuration: Configuration
        let active: Bool
        @State private var hovered = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label.foregroundStyle(.white.opacity(enabled ? 0.92 : 0.35))
                .padding(8)
                .background(Color.white.opacity(!enabled ? 0 : configuration.isPressed ? 0.28 : active ? 0.2 : hovered ? 0.13 : 0), in: Capsule())
                .contentShape(Capsule()).onHover { hovered = $0 }
        }
    }
}

/// The main action on a screen.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14, weight: .semibold)).foregroundStyle(.black)
            .padding(.horizontal, 20).padding(.vertical, 11)
            .background(Color.white.opacity(configuration.isPressed ? 0.75 : 1), in: Capsule()).contentShape(Capsule())
    }
}

struct IconButton: View {
    let symbol: String
    let help: String
    var active = false
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(width: 18, height: 18) }
            .buttonStyle(QuietButtonStyle(active: active)).help(help).accessibilityLabel(help)
    }
}

struct HDAirwaveMark: View {
    var size: CGFloat = 34
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(Color(hex: 0xB4F4C8))
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: size * 0.52, weight: .semibold)).foregroundStyle(Color(hex: 0x163121))
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

extension GuideProgram {
    /// "18 min left", or "1 hr 49 min left" for a long program.
    func timeLeft(at date: Date) -> String {
        let minutes = minutesRemaining(at: date)
        guard minutes >= 60 else { return "\(minutes) min left" }
        return minutes % 60 == 0 ? "\(minutes / 60) hr left" : "\(minutes / 60) hr \(minutes % 60) min left"
    }
}

/// How far the current program has run.
struct ProgressLine: View {
    let value: Double
    var height: CGFloat = 3
    var strength = 1.0
    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(Color.white.opacity(0.24 * strength))
            Capsule().fill(Color.white.opacity(strength)).frame(width: geometry.size.width * min(1, max(0, value)))
        }.frame(height: height).accessibilityHidden(true)
    }
}
