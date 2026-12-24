import SwiftUI
import CapybaraTraining

/// The left/right balance after a ride (issue #495, mockup "11 · Left/right after the ride"):
/// the whole ride's split with a "balanced" chip and a split bar, the left share as 10-second
/// means around the 50 % line with the balanced band and the intervals behind it, and one
/// sentence. Shown by `RiddenRidePage` only when the pedals recorded a balance, and (issue #593)
/// on an imported ride's page when its file had one.
struct RideBalanceCard: View {
    let left: Double
    /// The left share as 10-second means.
    let trace: [Double?]
    /// The planned segments behind the chart; none for an imported ride.
    var blocks: [RideAnalysis.Block] = []
    /// The sentence under the chart.
    var sentence: String?

    init(left: Double, trace: [Double?], blocks: [RideAnalysis.Block] = [], sentence: String?) {
        self.left = left
        self.trace = trace
        self.blocks = blocks
        self.sentence = sentence
    }

    /// A ride in Capybara, with its intervals.
    init(summary: RideAnalysis.Summary, left: Double) {
        self.init(
            left: left, trace: summary.balanceTrace, blocks: summary.blocks,
            sentence: summary.balanceNote.map { note in
                RideBalanceText.sentence(note, intervals: summary.intervals, hasIntervals: summary.hasIntervals)
            }
        )
    }

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Left / Right")
                        .font(.capyCardTitle)
                        .foregroundStyle(CapyTheme.ink)
                    Spacer()
                    Text("Pedals · while pedaling only")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
                headline
                RideBalanceSplitBar(left: left)
                RideBalanceChart(trace: trace, blocks: blocks)
                if let sentence {
                    Text(sentence)
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var headline: some View {
        HStack(alignment: .center, spacing: CapyTheme.space12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Whole ride")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
                Text(verbatim: RideBalanceText.split(left))
                    .font(.capyNumL)
                    .foregroundStyle(CapyTheme.ink)
            }
            Spacer()
            // A tag (design language §6): success text on its wash, else the caution text on yellow.
            Text(RideBalanceText.verdict(left))
                .font(.capyTag)
                .foregroundStyle(RideBalance.isBalanced(left) ? CapyTheme.successText : CapyTheme.cautionText)
                .padding(.horizontal, CapyTheme.space8)
                .padding(.vertical, CapyTheme.space4)
                .capyTagBackground(
                    RideBalance.isBalanced(left) ? CapyTheme.successTint : CapyTheme.caution.opacity(0.16)
                )
        }
        .accessibilityElement(children: .combine)
    }

}

// MARK: - Wording

enum RideBalanceText {
    /// "49 / 51" — left first, whole percent, adding up to 100.
    static func split(_ left: Double) -> String {
        let rounded = Int(left.rounded())
        return "\(rounded) / \(100 - rounded)"
    }

    static func verdict(_ left: Double) -> String {
        if RideBalance.isBalanced(left) { return String(localized: "balanced") }
        return left > 50 ? String(localized: "more left") : String(localized: "more right")
    }

    /// The sentence under the chart; an interval is named as in the "Per interval" card.
    static func sentence(_ note: RideBalance.Note, intervals: [RideAnalysis.Interval], hasIntervals: Bool) -> String {
        switch note {
        case .even:
            return hasIntervals
                ? String(localized: "Almost evenly split, in every interval too.")
                : String(localized: "Almost evenly split over the whole ride.")
        case let .evenExcept(number, left):
            let shares = split(left)
            let name = intervals.indices.contains(number - 1) ? intervals[number - 1].name : ""
            let interval = name.isEmpty ? String(localized: "interval \(number)") : "“\(name)”"
            return left > 50
                ? String(localized: "Almost evenly split. In \(interval) the left leg did a bit more (\(shares)).")
                : String(localized: "Almost evenly split. In \(interval) the right leg did a bit more (\(shares)).")
        case let .uneven(left):
            return left > 50
                ? String(localized: "The left leg did a bit more over the ride. A few percent either way is common.")
                : String(localized: "The right leg did a bit more over the ride. A few percent either way is common.")
        }
    }
}

// MARK: - Split bar

/// One bar split at the left share (issue #957): left in the ride color, right quieter.
struct RideBalanceSplitBar: View {
    let left: Double

    var body: some View {
        HStack(spacing: CapyTheme.space8) {
            Text(verbatim: "L")
            GeometryReader { proxy in
                HStack(spacing: 2) {
                    Rectangle()
                        .fill(CapyTheme.ride)
                        .frame(width: max(0, proxy.size.width * CGFloat(min(max(left, 0), 100) / 100) - 1))
                    Rectangle()
                        .fill(CapyTheme.ride.opacity(0.38))
                }
            }
            .frame(height: 8)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            Text(verbatim: "R")
        }
        .font(.capyMicro)
        .foregroundStyle(CapyTheme.muted)
        .accessibilityHidden(true)
    }
}

// MARK: - Chart

/// The left share as 10-second means around the dashed 50 % line: up is more left, down more
/// right. The balanced band (48–52 %) is green, the intervals sit behind as quieter yellow
/// stripes. The scale spans at least ±5 % so a calm ride stays calm. It stands still when it
/// appears (design language §8).
struct RideBalanceChart: View {
    let trace: [Double?]
    var blocks: [RideAnalysis.Block] = []
    var height: CGFloat = 90

    /// Issue #501: the intervals stand out behind the line, yet stay quieter than the green
    /// balanced band, which is what the eye should find first.
    private static let intervalStripeOpacity = 0.12
    private static let balancedBandOpacity = 0.18

    private var totalSeconds: Int {
        max(blocks.map(\.end).max() ?? 0, trace.count * 10, 1)
    }

    /// Half the visible range around 50 %, in percent.
    private var halfRange: Double {
        let deviation = trace.compactMap { $0 }.map { abs($0 - 50) }.max() ?? 0
        return min(50, max(5, deviation.rounded(.up) + 1))
    }

    var body: some View {
        VStack(spacing: CapyTheme.space4) {
            // Issue #1094: "50 %" stands beside the chart at its dashed line, not on the curve.
            HStack(spacing: CapyTheme.space4) {
                ZStack {
                    Canvas { context, size in
                        drawBackground(context, size)
                        drawLine(context, size)
                    }
                    labels
                }
                .frame(height: height)
                .canvasReadout { fraction in readout(at: fraction) }
                middleLabel
            }
            HStack(spacing: CapyTheme.space4) {
                axis
                // Keeps the time marks under the chart, not under the label beside it.
                middleLabel.hidden()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Left share of the power over the ride"))
        .accessibilityChartDescriptor(LineChartAudioDescriptor(
            title: String(localized: "Left share of the power over the ride"),
            yTitle: String(localized: "Left share in percent"),
            series: [.init(name: String(localized: "Left"), points: LineChartAudioDescriptor.points(trace, step: 10))]
        ))
    }

    /// The 10-second mean under the finger (issue #865): the ride time, the left and right share.
    private func readout(at fraction: Double) -> ChartReadoutContent<Double>? {
        let total = Double(totalSeconds)
        guard let index = ChartReadout.sampleIndex(at: fraction * total, step: 10, count: trace.count) else {
            return nil
        }
        let second = index * 10
        var rows: [ChartReadoutRow] = []
        if let left = trace[index] {
            rows.append(ChartReadoutRow(
                String(localized: "Left"), "\(Int(left.rounded())) %", color: CapyTheme.ride,
                y: Double(y(left, 1))
            ))
            rows.append(ChartReadoutRow(
                String(localized: "Right"), "\(Int((100 - left).rounded())) %", color: CapyTheme.muted
            ))
        }
        return ChartReadoutContent(
            x: min(1, Double(second + 5) / total), title: RideFormat.clock(second), rows: rows
        )
    }

    private func x(_ second: Int, _ width: CGFloat) -> CGFloat {
        CGFloat(second) / CGFloat(totalSeconds) * width
    }

    private func y(_ left: Double, _ height: CGFloat) -> CGFloat {
        let half = halfRange
        return height * CGFloat((50 + half - left) / (2 * half))
    }

    private func drawBackground(_ context: GraphicsContext, _ size: CGSize) {
        for block in blocks where block.isInterval {
            let rect = CGRect(
                x: x(block.start, size.width), y: 0,
                width: max(1, x(block.end, size.width) - x(block.start, size.width)), height: size.height
            )
            context.fill(Path(rect), with: .color(RideZoneStyle.color(4).opacity(Self.intervalStripeOpacity)))
        }
        let band = RideBalance.balancedRange
        let top = y(band.upperBound, size.height)
        let bottom = y(band.lowerBound, size.height)
        context.fill(
            Path(CGRect(x: 0, y: top, width: size.width, height: bottom - top)),
            with: .color(CapyTheme.success.opacity(Self.balancedBandOpacity))
        )
        var middle = Path()
        middle.move(to: CGPoint(x: 0, y: y(50, size.height)))
        middle.addLine(to: CGPoint(x: size.width, y: y(50, size.height)))
        context.stroke(
            middle, with: .color(CapyTheme.muted.opacity(0.6)), style: StrokeStyle(lineWidth: 0.5, dash: [3, 3])
        )
    }

    private func drawLine(_ context: GraphicsContext, _ size: CGSize) {
        var path = Path()
        var isDrawing = false
        for (index, value) in trace.enumerated() {
            guard let value else {
                isDrawing = false
                continue
            }
            let point = CGPoint(x: x(index * 10 + 5, size.width), y: y(value, size.height))
            if isDrawing { path.addLine(to: point) } else { path.move(to: point) }
            isDrawing = true
        }
        context.stroke(
            path, with: .color(CapyTheme.ride), style: StrokeStyle(lineWidth: 2, lineJoin: .round)
        )
    }

    private var labels: some View {
        VStack(alignment: .leading) {
            Text("more left")
            Spacer()
            Text("more right")
        }
        .font(.capyMicro)
        .foregroundStyle(CapyTheme.muted)
        .frame(maxWidth: .infinity, alignment: .leading)
        .allowsHitTesting(false)
    }

    /// The dashed line's value, beside the chart and level with it (the line runs through the
    /// chart's middle).
    private var middleLabel: some View {
        Text(verbatim: "50 %")
            .font(.capyMicro)
            .foregroundStyle(CapyTheme.muted)
            .fixedSize()
    }

    /// Time marks at 0, a third, two thirds and the end, as on the trace.
    private var axis: some View {
        let total = totalSeconds
        let marks = [0, total / 3, 2 * total / 3, total]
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
