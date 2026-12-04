import SwiftUI

enum Theme {
    static let background = Color(hex: 0x111315)
    static let sidebar = Color(hex: 0x191C1F)
    static let panel = Color(hex: 0x202428)
    static let line = Color.white.opacity(0.07)
    static let muted = Color(hex: 0x8D969C)
    static let accent = Color(hex: 0xB4F4C8)
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 255) / 255,
                  green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255, opacity: 1)
    }
}

struct QuietButtonStyle: ButtonStyle {
    var active = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(active ? Theme.accent : Color.white.opacity(0.72))
            .padding(8)
            .background(active ? Theme.accent.opacity(0.12) : Color.white.opacity(configuration.isPressed ? 0.12 : 0.001), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
    }
}

struct AccentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color(hex: 0x15271B)).padding(.horizontal, 20).padding(.vertical, 12)
            .background(Theme.accent.opacity(configuration.isPressed ? 0.75 : 1), in: RoundedRectangle(cornerRadius: 9))
    }
}

struct HDAirwaveMark: View {
    var size: CGFloat = 34
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.27).fill(Theme.accent)
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: size * 0.52, weight: .semibold)).foregroundStyle(Color(hex: 0x163121))
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct StatusPill: View {
    let text: String
    var color: Color = Theme.accent
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(text).font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.1)
        }.foregroundStyle(color).padding(.horizontal, 9).padding(.vertical, 5)
            .background(color.opacity(0.09), in: Capsule())
    }
}

struct IconButton: View {
    let symbol: String
    let help: String
    var active = false
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 14)).frame(width: 17, height: 17) }
            .buttonStyle(QuietButtonStyle(active: active)).help(help).accessibilityLabel(help)
    }
}
