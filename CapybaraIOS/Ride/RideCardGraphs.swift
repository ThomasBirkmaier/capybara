import SwiftUI
import CapybaraTraining

/// What a ride metric card's graph shows (issue #932): power and heart rate as columns over the
/// whole ride, cadence as the spread of the running segment. Built by the ride screens from the
/// recording and the plan through `RideCardGraph`; the views below only draw it.
enum RideCardGraphModel {
    case columns(RideColumnGraphModel)
    case spread(RideSpreadGraphModel)
    case empty

    /// What the graph adds for VoiceOver to the card's label; nil when it adds nothing.
    var accessibilityText: String? {
        switch self {
        case .columns(let model):
            guard let next = model.next else { return nil }
            let time = IOSFormat.stopwatch(TimeInterval(next.seconds))
            return String(localized: "next segment in \(time), \(RideCardGraphText.power(next.planned))")
        case .spread(let model):
            guard let share = model.spread.share else { return nil }
            return String(localized: "\(share) % on target, \(model.window)")
        case .empty:
            return nil
        }
    }
}

struct RideColumnGraphModel {
    let metric: TargetCorridor.Metric
    /// The graph's width in ridden seconds.
    let span: Int
    let columnSeconds: Int
    /// From the ride's first second; the last one is the running column.
    let columns: [Double?]
    let elapsed: Int
    /// Plan steps, drawn behind the power columns and used to dim columns off their target.
    let steps: [RideCardGraph.Step]
    let scale: ClosedRange<Double>
    /// Every zone of the metric, lowest first; empty without a profile.
    let zones: [TrainingZones.Zone]
    /// The hint at the top of the power graph; nil elsewhere.
    let next: RideCardGraph.NextSegment?

    /// Builds the model, cutting the recording into columns and choosing the scale.
    init(
        metric: TargetCorridor.Metric, values: [Int?], elapsed: Int, span: Int,
        steps: [RideCardGraph.Step], zones: [TrainingZones.Zone],
        writtenPlan: [RideSegment] = [], next: RideCardGraph.NextSegment? = nil
    ) {
        self.metric = metric
        self.span = span
        self.elapsed = elapsed
        self.steps = steps
        self.zones = zones
        self.next = next
        columnSeconds = RideCardGraph.columnSeconds(span: span)
        columns = RideCardGraph.columns(values, elapsed: elapsed, columnSeconds: columnSeconds)
        let finished = Array(columns.dropLast())
        if metric == .heartRate {
            scale = RideCardGraph.heartRateScale(
                zones: zones, targets: writtenPlan.compactMap(\.heartRate), columns: finished
            )
        } else {
            scale = RideCardGraph.powerScale(writtenPlan: writtenPlan, steps: steps, finishedColumns: finished)
        }
    }

    func zoneNumber(_ value: Double) -> Int? {
        zones.last { value >= $0.lower }?.number
    }
}

/// What a planned ride's power and heart-rate graphs share (issue #932): the width (the plan as
/// written, skips ignored), the plan steps over the ridden time with each form change and brake
/// step from its own second, and the written plan the scales start from.
struct RideGraphInputs {
    let span: Int
    let steps: [RideCardGraph.Step]
    let writtenPlan: [RideSegment]
    /// The ridden second the graphs end at.
    let second: Int
    /// Where the running segment started, for the cadence spread.
    let segmentStart: Int
    /// The hint on the power graph; none before the start.
    let next: RideCardGraph.NextSegment?

    init(
        day: TrainingDay, segments: [RideSegment], position: RideTimeline.Position, second: Int,
        isReady: Bool, rideState: String
    ) {
        self.second = second
        next = isReady ? nil : RideCardGraph.nextSegment(segments, position: position)
        segmentStart = min(Int(position.segmentStart), second)
        span = RideCardGraph.plannedSpan(plannedSeconds: segments.totalSeconds, elapsed: second)
        // Before the start the preview segments are the plan; nothing has been ridden or changed.
        guard !isReady else {
            steps = RideCardGraph.planSteps(
                planned: segments.map(\.seconds), skips: [], elapsed: 0, changes: [], segments: { _ in segments }
            )
            writtenPlan = segments
            return
        }
        steps = RideCardGraph.planSteps(
            planned: segments.map(\.seconds), skips: ActiveRideState.skips(in: rideState, forDayID: day.id),
            elapsed: TimeInterval(second),
            changes: day.rideFormChanges, segments: { day.resolvedRideSegments(changes: $0) }
        )
        writtenPlan = day.resolvedRideSegments(changes: [])
    }

    /// Power or heart rate as columns over the planned ride; the power graph carries the hint.
    func columns(_ metric: TargetCorridor.Metric, values: [Int?], zones: [TrainingZones.Zone]) -> RideCardGraphModel {
        .columns(RideColumnGraphModel(
            metric: metric, values: values, elapsed: second, span: span, steps: steps, zones: zones,
            writtenPlan: writtenPlan, next: metric == .power ? next : nil
        ))
    }

    /// The cadence spread of the running segment.
    func segmentSpread(_ values: [Int?], target: TargetCorridor.Range?, value: Double?) -> RideCardGraphModel {
        .spread(RideSpreadGraphModel(
            spread: RideCardGraph.cadenceSpread(
                values, window: segmentStart..<second, anchor: segmentStart, target: target
            ),
            target: target, value: value, window: String(localized: "this segment")
        ))
    }
}

struct RideSpreadGraphModel {
    let spread: RideCardGraph.CadenceSpread
    let target: TargetCorridor.Range?
    /// The smoothed value now; its column is drawn in the cadence colour.
    let value: Double?
    /// What the spread covers, for the share line: "this segment", "last 10 min".
    let window: String
}

enum RideCardGraphText {
    /// "250 W" for a target planned as one value, "240–260 W" for a planned range.
    static func power(_ planned: TargetCorridor.Range) -> String {
        let lower = Int(planned.lower.rounded())
        let upper = Int(planned.upper.rounded())
        return lower == upper ? "\(lower) W" : "\(lower)–\(upper) W"
    }
}

// MARK: - Columns

/// Power or heart rate over the whole ride (issue #932): finished columns in their zone's colour,
/// dimmed when they lay off a target they were wholly planned under; the power plan's steps
/// behind them (the coming ones a little stronger); a hairline at the ridden second. Finished
/// columns are drawn in one `Canvas` and never change; only the running column is a view of its
/// own, gliding to each new height over the second the values come in.
struct RideColumnGraph: View {
    let model: RideColumnGraphModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Below the scale a column still shows as a stub this tall.
    private static let stub: CGFloat = 2

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .topLeading) {
                Canvas { context, canvasSize in
                    drawBackdrop(in: &context, size: canvasSize)
                    drawFinishedColumns(in: &context, size: canvasSize)
                    let now = x(model.elapsed, canvasSize.width)
                    context.fill(
                        Path(CGRect(x: now, y: 0, width: 1, height: canvasSize.height)),
                        with: .color(RideZoneStyle.graphLine.opacity(0.6))
                    )
                }
                runningColumn(size: size)
                if let next = model.next {
                    nextHint(next)
                }
            }
            // The last column of a span that isn't a whole number of columns reaches past the edge.
            .clipped()
        }
        .accessibilityHidden(true)
    }

    private func x(_ second: Int, _ width: CGFloat) -> CGFloat {
        width * CGFloat(second) / CGFloat(max(model.span, 1))
    }

    private func y(_ value: Double, _ height: CGFloat) -> CGFloat {
        height * (1 - RideCardGraph.fraction(of: value, in: model.scale))
    }

    private func columnWidth(_ width: CGFloat) -> CGFloat {
        x(model.columnSeconds, width)
    }

    private func color(_ value: Double) -> Color {
        // Without zones the columns are grey (design language §1.3).
        model.zoneNumber(value).map(RideZoneStyle.color) ?? CapyTheme.muted
    }

    private func drawBackdrop(in context: inout GraphicsContext, size: CGSize) {
        if model.metric == .heartRate {
            for zone in model.zones {
                let top = y(min(zone.upper ?? model.scale.upperBound, model.scale.upperBound), size.height)
                let bottom = y(max(zone.lower, model.scale.lowerBound), size.height)
                guard bottom > top else { continue }
                context.fill(
                    Path(CGRect(x: 0, y: top, width: size.width, height: bottom - top)),
                    with: .color(RideZoneStyle.color(zone.number).opacity(0.05))
                )
            }
        }
        for step in model.steps {
            guard let target = step.target(model.metric) else { continue }
            let left = x(step.start, size.width)
            let right = x(step.end, size.width)
            let top = y(target.upper, size.height)
            let bottom = y(target.lower, size.height)
            let isAhead = step.end > model.elapsed
            context.fill(
                Path(CGRect(x: left, y: top, width: right - left, height: max(1, bottom - top))),
                with: .color(RideZoneStyle.corridorFill.opacity(isAhead ? 1 : 0.6))
            )
            guard isAhead else { continue }
            let from = max(left, x(model.elapsed, size.width))
            for edge in [top, bottom] {
                context.fill(
                    Path(CGRect(x: from, y: edge, width: right - from, height: 0.5)),
                    with: .color(RideZoneStyle.corridorLine.opacity(0.7))
                )
            }
        }
    }

    private func drawFinishedColumns(in context: inout GraphicsContext, size: CGSize) {
        let width = columnWidth(size.width)
        let gap = min(0.7, width * 0.25)
        for (index, value) in model.columns.dropLast().enumerated() {
            guard let value else { continue }
            let top = min(y(value, size.height), size.height - Self.stub)
            let dimmed = RideCardGraph.isDimmed(
                column: index, mean: value, columnSeconds: model.columnSeconds, steps: model.steps, metric: model.metric
            )
            let rect = CGRect(
                x: CGFloat(index) * width + gap / 2, y: top,
                width: max(1, width - gap), height: size.height - top
            )
            context.fill(
                Path(roundedRect: rect, cornerSize: CGSize(width: 1.5, height: 1.5)),
                with: .color(color(value).opacity(dimmed ? 0.4 : 0.8))
            )
        }
    }

    /// The running column: full strength, its height gliding over a second (none under Reduce
    /// Motion).
    @ViewBuilder
    private func runningColumn(size: CGSize) -> some View {
        if let last = model.columns.last, let value = last {
            let width = columnWidth(size.width)
            let gap = min(0.7, width * 0.25)
            let top = min(y(value, size.height), size.height - Self.stub)
            let index = model.columns.count - 1
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(color(value))
                .frame(width: max(1, width - gap), height: size.height - top)
                .offset(x: CGFloat(index) * width + gap / 2, y: top)
                .animation(reduceMotion ? nil : .linear(duration: 1), value: top)
                // A new column (or a new column length) is a new view, so it never slides sideways.
                .id("\(index)-\(model.columnSeconds)")
        }
    }

    private func nextHint(_ next: RideCardGraph.NextSegment) -> some View {
        let time = IOSFormat.stopwatch(TimeInterval(next.seconds))
        return Text(verbatim: "\(time) → \(RideCardGraphText.power(next.planned))")
            .font(.capyMicro)
            .foregroundStyle(CapyTheme.muted)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .topTrailing)
    }
}

// MARK: - Spread

/// The cadence spread of the running segment (issue #932): one column per rpm, strong inside the
/// target band, faint outside, the column of the cadence now in the cadence colour, and the share
/// on target above. The columns glide to new heights over a second (none under Reduce Motion).
struct RideSpreadGraph: View {
    let model: RideSpreadGraphModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Room for the share line above the columns.
    private static let headroom: CGFloat = 16

    var body: some View {
        let spread = model.spread
        GeometryReader { proxy in
            let size = proxy.size
            let width = size.width / CGFloat(max(spread.counts.count, 1))
            let height = max(0, size.height - Self.headroom)
            ZStack(alignment: .topLeading) {
                if let target = model.target {
                    let left = CGFloat(target.lower - Double(spread.lower)) * width
                    let right = CGFloat(target.upper - Double(spread.lower) + 1) * width
                    Rectangle()
                        .fill(TargetCorridor.Metric.cadence.tint.opacity(0.10))
                        .frame(width: max(0, min(size.width, right) - max(0, left)), height: height)
                        .offset(x: max(0, left), y: Self.headroom)
                }
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(spread.counts.indices, id: \.self) { index in
                        let rpm = spread.lower + index
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(columnColor(rpm: rpm))
                            .frame(height: height * CGFloat(spread.counts[index]) / CGFloat(spread.peak))
                            .padding(.horizontal, min(0.5, width * 0.15))
                            .frame(width: width, height: height, alignment: .bottom)
                    }
                }
                .offset(y: Self.headroom)
                .animation(reduceMotion ? nil : .linear(duration: 1), value: spread.counts)
                if let share = spread.share {
                    Text(verbatim: String(localized: "\(share) % on target · \(model.window)"))
                        .font(.capyMicro)
                        .foregroundStyle(CapyTheme.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func columnColor(rpm: Int) -> Color {
        // A cadence beyond the range is counted at the edge, so it is marked there too.
        if let value = model.value,
           min(max(Int(value.rounded()), model.spread.lower), model.spread.upper) == rpm {
            return TargetCorridor.Metric.cadence.tint
        }
        // Issue #957: inside the target the cadence color at 55 %, outside a raised grey.
        let inside = model.target.map { $0.contains(Double(rpm)) } ?? true
        return inside ? TargetCorridor.Metric.cadence.tint.opacity(0.55) : CapyTheme.faint.opacity(0.6)
    }
}
