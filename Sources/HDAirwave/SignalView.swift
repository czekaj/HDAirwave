import SwiftUI
import Charts
import HDAirwaveCore

extension Signal.Level {
    // Status colors, kept apart from the chart's series colors.
    var color: Color {
        switch self { case .good: .white; case .fair: Color(hex: 0xFBB315); case .poor: Color(hex: 0xF18A59) }
    }
    var summary: String {
        switch self {
        case .good: "Reception is good."
        case .fair: "Reception is marginal. The picture may break up at times."
        case .poor: "Reception is weak. Expect the picture to break up."
        }
    }
}

/// Bars filled by signal quality, tinted when reception is marginal or weak.
struct SignalBars: View {
    let signal: Signal
    var size: CGFloat = 10
    var body: some View {
        Image(systemName: "cellularbars", variableValue: Double(signal.quality) / 100)
            .font(.system(size: size)).foregroundStyle(signal.level.color)
    }
}

/// The signal button in the player controls. Opens the readings and the chart.
struct SignalButton: View {
    @ObservedObject var monitor: SignalMonitor
    let channel: Channel
    let resolution: String
    @Binding var showing: Bool
    var body: some View {
        if let signal = monitor.current {
            Button { showing.toggle() } label: { SignalBars(signal: signal, size: 15).frame(width: 18, height: 18) }
                .buttonStyle(QuietButtonStyle(active: showing))
                .help("Signal: strength \(signal.strength)%, quality \(signal.quality)%")
                .accessibilityLabel("Signal").accessibilityValue("Strength \(signal.strength) percent, quality \(signal.quality) percent")
                .popover(isPresented: $showing, arrowEdge: .top) { SignalPanel(monitor: monitor, channel: channel, resolution: resolution) }
        }
    }
}

private struct SignalMeasure: Identifiable {
    let name: String
    let color: Color
    let value: (Signal) -> Int?
    var id: String { name }
    // Colors checked for color-blind separation and contrast on the panel background.
    static let all = [
        SignalMeasure(name: "Signal strength", color: Color(hex: 0x338CED)) { $0.strength },
        SignalMeasure(name: "Signal quality", color: Color(hex: 0xE76624)) { $0.quality },
        SignalMeasure(name: "Symbol quality", color: Color(hex: 0x00A888)) { $0.symbolQuality },
    ]
}

struct SignalPanel: View {
    @ObservedObject var monitor: SignalMonitor
    let channel: Channel
    let resolution: String
    @State private var hovered: SignalSample?

    var body: some View {
        let shown = hovered ?? monitor.history.last
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Signal").font(.system(size: 15, weight: .semibold))
                Spacer()
                Text(hovered.map { $0.date.formatted(date: .omitted, time: .standard) } ?? "\(channel.number) \(channel.name)")
                    .font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            // These rows are also the chart's legend.
            VStack(spacing: 7) {
                ForEach(SignalMeasure.all) { measure in
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 1).fill(measure.color).frame(width: 12, height: 2)
                        Text(measure.name).font(.system(size: 13))
                        Spacer()
                        Text(shown.flatMap { measure.value($0.signal) }.map { "\($0)%" } ?? "–")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    }
                }
            }
            chart.frame(height: 120)
            if !resolution.isEmpty {
                HStack {
                    Text("Picture size")
                    Spacer()
                    Text(resolution).fontWeight(.semibold).monospacedDigit()
                }.font(.system(size: 11))
            }
            if let signal = monitor.current {
                Text(signal.level.summary + " Signal quality predicts a clean picture best; symbol quality below 100% means data is being lost.")
                    .font(.system(size: 11)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(18).frame(width: 330).background(Theme.panel).foregroundStyle(.white).preferredColorScheme(.dark)
    }

    @ViewBuilder private var chart: some View {
        let history = monitor.history
        if history.count < 2 {
            Text("Collecting signal readings…").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            // A short history keeps a two-minute window, so the first readings don't stretch across the chart.
            let start = history[0].date, end = max(history[history.count - 1].date, start.addingTimeInterval(120))
            Chart {
                ForEach(SignalMeasure.all) { measure in
                    ForEach(history) { sample in
                        if let value = measure.value(sample.signal) {
                            LineMark(x: .value("Time", sample.date), y: .value("Percent", value), series: .value("Measure", measure.name))
                                .foregroundStyle(measure.color).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        }
                    }
                }
                if let hovered {
                    RuleMark(x: .value("Time", hovered.date)).foregroundStyle(Color.white.opacity(0.35)).lineStyle(StrokeStyle(lineWidth: 1))
                }
            }
            .chartXScale(domain: start...end).chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 50, 100]) { value in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.09))
                    AxisValueLabel { if let percent = value.as(Int.self) { Text("\(percent)%").font(.system(size: 11)).foregroundStyle(Theme.secondary) } }
                }
            }
            .chartXAxis {
                // Whole minutes, spaced so each label is a different time.
                AxisMarks(preset: .aligned, values: .stride(by: .minute, count: max(1, Int(end.timeIntervalSince(start) / 180)))) { _ in
                    AxisValueLabel(format: .dateTime.hour().minute()).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                }
            }
            .chartLegend(.hidden)
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { phase in
                        guard case .active(let point) = phase, let frame = proxy.plotFrame,
                              let date: Date = proxy.value(atX: point.x - geometry[frame].origin.x) else { hovered = nil; return }
                        hovered = history.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
                    }
                }
            }
            .accessibilityLabel("Signal over time")
        }
    }
}
