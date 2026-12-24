import SwiftUI
import CapybaraTraining

// The pieces of the ride overview (issue #473, mockup "7 · After the ride: summary")
// shared by the screen and the share image: the wording, the trace and the zone bar.

// MARK: - Wording

enum RideSummaryText {
    /// The one sentence at the top.
    static func headline(_ headline: RideAnalysis.Headline) -> String {
        switch headline {
        // One interval, like a 20-minute test: "All 1 intervals" is no sentence.
        case .allInTarget(1, true):
            return String(localized: "The interval was in target, and your best efficiency on this ride so far.")
        case .allInTarget(1, false):
            return String(localized: "The interval was in target.")
        case .someInTarget(_, 1):
            return String(localized: "The interval was not in target.")
        case let .allInTarget(count, best):
            return best
                ? String(localized: "All \(count) intervals in target, and your best efficiency on this ride so far.")
                : String(localized: "All \(count) intervals in target.")
        case let .someInTarget(inTarget, count):
            return String(localized: "\(inTarget) of \(count) intervals in target.")
        case .bestEfficiency:
            return String(localized: "Your best efficiency on this ride so far.")
        case let .steady(share):
            guard let share else { return String(localized: "Ride saved.") }
            return String(localized: "\(percent(share)) of the time in target.")
        case .logged:
            return String(localized: "Logged by hand, so there is no recording to look at.")
        }
    }

    /// "7 · hard"
    static func rpe(_ value: Int) -> String {
        "\(value) · \(rpeWord(value))"
    }

    static func rpeWord(_ value: Int) -> String {
        switch value {
        case ...2: return String(localized: "very easy")
        case 3...4: return String(localized: "easy")
        case 5...6: return String(localized: "moderate")
        case 7...8: return String(localized: "hard")
        case 9: return String(localized: "very hard")
        default: return String(localized: "all out")
        }
    }

    static func percent(_ share: Double) -> String {
        "\(Int((share * 100).rounded())) %"
    }

    static func watts(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded())) W" } ?? "—"
    }

    static func bpm(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded())) bpm" } ?? "—"
    }

    static func rpm(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded())) rpm" } ?? "—"
    }

    /// "1.42 W/beat"
    static func efficiency(_ value: Double?) -> String {
        value.map { String(format: "%.2f", locale: .current, $0) + " " + String(localized: "W/beat") } ?? "—"
    }

    /// "3.1 %"
    static func decoupling(_ value: Double?) -> String {
        value.map { String(format: "%.1f %%", locale: .current, $0) } ?? "—"
    }

    static func kilojoules(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded())) kJ" } ?? "—"
    }

    /// "31.4 km" from meters (issue #479).
    static func kilometers(_ meters: Double?) -> String {
        meters.map { ($0 / 1_000).formatted(.number.precision(.fractionLength(1))) + " km" } ?? "—"
    }
}

// MARK: - Trace

/// Power (yellow) and heart rate (red) over the whole ride, in front of the segments' target
/// blocks as soft zone areas with hairlines, above a time axis in minutes.
struct RideTraceView: View {
    let summary: RideAnalysis.Summary
    let profile: PowerProfile?
    var height: CGFloat = 120

    private var totalSeconds: Int {
        max(summary.blocks.map(\.end).max() ?? 0, summary.powerTrace.count * 10, 1)
    }

    private var powerTop: Double {
        let values = summary.powerTrace.compactMap { $0 }.map(Double.init)
            + summary.targetBlocks.compactMap { $0.power?.upper }
        return max(values.max() ?? 0, 100) * 1.1
    }

    var body: some View {
        VStack(spacing: CapyTheme.space4) {
            Canvas { context, size in
                drawBlocks(context, size)
                drawLine(context, size, values: summary.powerTrace, scale: (bottom: 0, top: powerTop),
                         color: TargetCorridor.Metric.power.tint)
                let heartRates = summary.heartRateTrace.compactMap { $0 }
                if let low = heartRates.min(), let high = heartRates.max() {
                    drawLine(context, size, values: summary.heartRateTrace,
                             scale: (bottom: Double(max(0, low - 10)), top: Double(high + 5)),
                             color: TargetCorridor.Metric.heartRate.tint)
                }
            }
            .frame(height: height)
            axis
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Power and heart rate over the ride"))
        .accessibilityChartDescriptor(LineChartAudioDescriptor(
            title: String(localized: "Power and heart rate over the ride"),
            yTitle: String(localized: "Watts and beats per minute"),
            series: [
                .init(
                    name: String(localized: "Power"),
                    points: LineChartAudioDescriptor.points(summary.powerTrace, step: 10)
                ),
                .init(
                    name: String(localized: "Heart rate"),
                    points: LineChartAudioDescriptor.points(summary.heartRateTrace, step: 10)
                )
            ]
        ))
    }

    private func x(_ second: Int, _ width: CGFloat) -> CGFloat {
        CGFloat(second) / CGFloat(totalSeconds) * width
    }

    private func drawBlocks(_ context: GraphicsContext, _ size: CGSize) {
        for block in summary.targetBlocks {
            guard let power = block.power else { continue }
            let mid = (power.lower + power.upper) / 2
            let zone = TrainingZones.powerZone(for: mid, profile: profile)?.number ?? 3
            let color = RideZoneStyle.color(zone)
            let top = size.height * (1 - CGFloat(power.upper / powerTop))
            let rect = CGRect(
                x: x(block.start, size.width), y: top,
                width: max(1, x(block.end, size.width) - x(block.start, size.width)), height: size.height - top
            )
            context.fill(Path(rect), with: .color(color.opacity(block.isInterval ? 0.16 : 0.08)))
            var line = Path()
            line.move(to: CGPoint(x: rect.minX, y: top))
            line.addLine(to: CGPoint(x: rect.maxX, y: top))
            context.stroke(line, with: .color(color.opacity(0.6)), lineWidth: 0.5)
        }
    }

    /// `scale` maps `bottom` to the canvas's lower edge and `top` to its upper edge.
    private func drawLine(
        _ context: GraphicsContext, _ size: CGSize, values: [Int?], scale: (bottom: Double, top: Double),
        color: Color
    ) {
        let (bottom, top) = scale
        guard top > bottom else { return }
        var path = Path()
        var isDrawing = false
        for (index, value) in values.enumerated() {
            guard let value else {
                isDrawing = false
                continue
            }
            let point = CGPoint(
                x: x(index * 10 + 5, size.width),
                y: size.height * (1 - CGFloat((Double(value) - bottom) / (top - bottom)))
            )
            if isDrawing { path.addLine(to: point) } else { path.move(to: point) }
            isDrawing = true
        }
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
    }

    /// Time marks at 0, a third, two thirds and the end.
    private var axis: some View {
        let total = totalSeconds
        let marks = [0, total / 3, 2 * total / 3, total]
        // Under 10 minutes whole minutes repeat ("0′ 0′ 1′ 2′"), so the marks show m:ss.
        let label: (Int) -> String = total < 600 ? { RideFormat.clock($0) } : { "\($0 / 60)′" }
        return HStack {
            ForEach(Array(marks.enumerated()), id: \.offset) { index, mark in
                if index > 0 { Spacer(minLength: 0) }
                Text(verbatim: label(mark))
            }
        }
        .font(.capyMicro)
        .foregroundStyle(CapyTheme.muted)
    }
}

// MARK: - Zone bar

/// The time in zones as one bar in the zone colours, the minutes per zone below.
struct RideZoneBar: View {
    let seconds: [Int]

    private var total: Int { max(seconds.reduce(0, +), 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            GeometryReader { proxy in
                HStack(spacing: 1) {
                    ForEach(Array(seconds.enumerated()), id: \.offset) { index, value in
                        if value > 0 {
                            Rectangle()
                                .fill(RideZoneStyle.color(index + 1))
                                .frame(width: max(2, proxy.size.width * CGFloat(value) / CGFloat(total) - 1))
                        }
                    }
                }
                .frame(width: proxy.size.width, alignment: .leading)
            }
            .frame(height: 14)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            HStack(spacing: 0) {
                ForEach(Array(seconds.enumerated()), id: \.offset) { index, value in
                    VStack(spacing: 2) {
                        Text(verbatim: "Z\(index + 1)")
                            .font(.capyMicro)
                            .foregroundStyle(CapyTheme.muted)
                        Text(verbatim: "\(Int((Double(value) / 60).rounded()))′")
                            .font(.capyCaption)
                            .foregroundStyle(value > 0 ? CapyTheme.ink : CapyTheme.muted)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("Zone \(index + 1): \(Int((Double(value) / 60).rounded())) minutes"))
                }
            }
        }
    }
}

// MARK: - RPE scale (issue #1094)

/// The RPE as a row of 1 to 10 (two rows at the accessibility sizes): a tap picks a value, a tap
/// on the picked one clears it. Used where the RPE is given, at "Finish ride", and on a ridden
/// page after "Edit" (#831). Each value is a button of its own with the pressed look every control
/// has (`.capyPress`, design language §8), so a row of a `Form` doesn't fire all ten at once.
struct RideRPEScale: View {
    let value: Int?
    let onSelect: (Int?) -> Void

    var body: some View {
        CapyScaleRow {
            ForEach(1...10, id: \.self) { number in
                let isSelected = value == number
                Button {
                    onSelect(isSelected ? nil : number)
                } label: {
                    Text(verbatim: "\(number)")
                        .font(.capyLabel.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? CapyTheme.accentText : CapyTheme.ink)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(
                            RoundedRectangle(cornerRadius: CapyTheme.radiusSegment, style: .continuous)
                                .fill(isSelected ? CapyTheme.tint : CapyTheme.surfaceRaised)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.capyPress)
                .accessibilityLabel(Text(verbatim: RideSummaryText.rpe(number)))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}
