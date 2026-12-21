import SwiftUI
import Charts
import CapybaraTraining

/// The second of a ride the finger rests on in the curves, shared with the map (issue #593).
/// An object rather than a binding (performance review M3): only the views that read `second`
/// (the map's marker) redraw while the finger moves, not the whole page.
@Observable @MainActor final class RideSelection {
    var second: Int?
}

/// Where the finger rests in the curves. Read only by the marker and the readout, so the chart
/// itself is not rebuilt while the finger moves (performance review M3).
@Observable @MainActor final class TraceCursor {
    /// The point nearest to the finger; nil without a finger.
    private(set) var point: ActivityAnalysis.TracePoint?
    /// The raw position the chart reported, for the selection binding's getter; untracked so the
    /// chart doesn't observe it.
    @ObservationIgnored private(set) var position: Double?

    /// Moves to the point nearest `position` (nil: the finger lifted) and hands its second to the
    /// map's `selection`; the one place both are kept in step.
    func move(
        to position: Double?, on axis: ActivityAnalysis.Axis, in points: [ActivityAnalysis.TracePoint],
        selection: RideSelection
    ) {
        self.position = position
        let next = position.flatMap { ActivityAnalysis.nearest($0, on: axis, in: points) }
        if next != point { point = next }
        if selection.second != next?.second { selection.second = next?.second }
    }
}

/// "Over the ride" on an imported ride's page (issue #593, mockup "Outdoor ride"): power, heart
/// rate, cadence and speed as lines over the elevation profile, along the time or the distance.
/// Each line is scaled to its own range, so their shapes stand side by side; the numbers come
/// up where a finger rests, and that place is handed to the map (`RideSelection`). The lines
/// draw in from the left once the card scrolls into view, like a ride's curves in Capybara (not
/// with Reduce Motion). Issue #628: a ride trained in Capybara shows its planned power targets
/// behind the power line, as soft corridors in the zone's color, along the time.
struct ActivityTraceCard: View {
    let points: [ActivityAnalysis.TracePoint]
    let selection: RideSelection
    /// The ridden segments with their power targets; empty for an imported ride.
    var targets: [RideAnalysis.Block] = []
    /// For the targets' zone colors.
    var profile: PowerProfile?
    /// Whether a map shows the place the finger rests on; an indoor ride has none.
    var hasMap = true

    @State private var axis: ActivityAnalysis.Axis = .time
    @State private var shown: Set<Curve> = [.power, .heartRate]
    @State private var cursor = TraceCursor()
    @State private var drawings = TraceDrawingCache()
    @State private var progress: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Curve: String, CaseIterable, Identifiable {
        case power, heartRate, cadence, speed

        var id: String { rawValue }

        var title: String {
            switch self {
            case .power: TargetCorridor.Metric.power.title
            case .heartRate: TargetCorridor.Metric.heartRate.title
            case .cadence: TargetCorridor.Metric.cadence.title
            case .speed: String(localized: "Speed")
            }
        }

        var tint: Color {
            switch self {
            case .power: TargetCorridor.Metric.power.tint
            case .heartRate: TargetCorridor.Metric.heartRate.tint
            case .cadence: TargetCorridor.Metric.cadence.tint
            case .speed: CapyTheme.success
            }
        }

        func value(_ point: ActivityAnalysis.TracePoint) -> Double? {
            switch self {
            case .power: point.power
            case .heartRate: point.heartRate
            case .cadence: point.cadence
            case .speed: point.speed
            }
        }

        func text(_ value: Double) -> String {
            switch self {
            case .power: RideSummaryText.watts(value)
            case .heartRate: RideSummaryText.bpm(value)
            case .cadence: RideSummaryText.rpm(value)
            case .speed: value.formatted(.number.precision(.fractionLength(1))) + " km/h"
            }
        }
    }

    private var curves: [Curve] {
        Curve.allCases.filter { curve in points.contains { curve.value($0) != nil } }
    }

    private var visibleCurves: [Curve] {
        let visible = curves.filter(shown.contains)
        return visible.isEmpty ? Array(curves.prefix(1)) : visible
    }

    private var hasDistance: Bool {
        points.filter { $0.kilometers != nil }.count * 2 >= points.count
    }

    private var currentAxis: ActivityAnalysis.Axis { hasDistance ? axis : .time }

    var body: some View {
        let curves = self.curves
        let axis = currentAxis
        let drawing = drawings.drawing(
            points: points, axis: axis, curves: visibleCurves, targets: targets, profile: profile
        )
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                CapyAdaptiveStack(stackedSpacing: CapyTheme.space8) {
                    Text("Over the ride")
                        .font(.capyCardTitle)
                        .foregroundStyle(CapyTheme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if hasDistance {
                        Picker("Along", selection: $axis) {
                            Text("Time").tag(ActivityAnalysis.Axis.time)
                            Text("Distance").tag(ActivityAnalysis.Axis.distance)
                        }
                        .pickerStyle(.segmented)
                        .fixedSize()
                    }
                }
                if curves.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: CapyTheme.space8) {
                            ForEach(curves) { curve in
                                CapyFilterChip(title: curve.title, isSelected: drawing.curves.contains(curve)) {
                                    toggle(curve)
                                }
                            }
                        }
                    }
                }
                TraceChart(
                    drawing: drawing, progress: reduceMotion ? 1 : progress,
                    cursor: cursor, selection: selection
                )
                .equatable()
                .frame(height: 180)
                TraceReadout(cursor: cursor, curves: curves, hasMap: hasMap)
            }
        }
        .onChange(of: axis) { move(to: nil) }
        .onChange(of: shown) { move(to: nil) }
        // A rebuilt trace under a resting finger: the readout and the map follow the new points.
        .onChange(of: points) { move(to: cursor.position) }
        // The card usually sits below the fold, so the lines draw in once half of it is on
        // screen rather than on appear, where the reveal would run unseen.
        .onScrollVisibilityChange(threshold: 0.5) { visible in
            guard visible, progress == 0, !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.4)) { progress = 1 }
        }
    }

    private func move(to position: Double?) {
        cursor.move(to: position, on: currentAxis, in: points, selection: selection)
    }

    private func toggle(_ curve: Curve) {
        var next = Set(visibleCurves)
        if next.contains(curve) {
            next.remove(curve)
        } else {
            next.insert(curve)
        }
        guard !next.isEmpty else { return }
        shown = next
    }
}

// MARK: - Drawing

/// Keeps the last drawing and builds a new one only when what it is drawn from changed, so a
/// redraw of the page (the comparisons arriving, another zone tab) costs one comparison of the
/// points instead of scaling every point again. Not observed: it only remembers.
@MainActor private final class TraceDrawingCache {
    private struct Key: Equatable {
        var points: [ActivityAnalysis.TracePoint]
        var axis: ActivityAnalysis.Axis
        var curves: [ActivityTraceCard.Curve]
        var targets: [RideAnalysis.Block]
        var profile: PowerProfile?
    }

    private var last: (key: Key, drawing: TraceDrawing)?

    func drawing(
        points: [ActivityAnalysis.TracePoint], axis: ActivityAnalysis.Axis, curves: [ActivityTraceCard.Curve],
        targets: [RideAnalysis.Block], profile: PowerProfile?
    ) -> TraceDrawing {
        let key = Key(points: points, axis: axis, curves: curves, targets: targets, profile: profile)
        if let last, last.key == key { return last.drawing }
        let drawing = TraceDrawing(points: points, axis: axis, curves: curves, targets: targets, profile: profile)
        last = (key, drawing)
        return drawing
    }
}

/// Everything the chart draws, worked out once per axis and curve choice (performance review M3:
/// not again on every movement of the finger).
private struct TraceDrawing: Equatable {
    /// One drawn value, already scaled into the chart's 0–1 height.
    struct Plot: Identifiable, Equatable {
        let id: Int
        /// The line's series name; counts up at every pause, so the line breaks there instead of
        /// bridging it.
        let series: String
        let tint: Color
        let position: Double
        let height: Double
    }

    /// One planned power target, already scaled into the chart's 0–1 height.
    struct TargetPlot: Identifiable, Equatable {
        let id: Int
        let start: Double
        let end: Double
        let low: Double
        let high: Double
        let color: Color
        let isInterval: Bool
    }

    struct Scale: Equatable {
        let low: Double
        let high: Double

        func scaled(_ value: Double) -> Double {
            TraceDrawing.lineFloor + (value - low) / (high - low) * (1 - TraceDrawing.lineFloor)
        }
    }

    /// Lines use the upper part, the elevation the lower part of the height.
    static let lineFloor = 0.12
    static let elevationTop = 0.45
    /// A target of one wattage (a free ride, a plan with fixed watts) still shows as a thin band.
    static let minimumTargetHeight = 0.025

    let points: [ActivityAnalysis.TracePoint]
    let axis: ActivityAnalysis.Axis
    let curves: [ActivityTraceCard.Curve]
    let ranges: [ActivityTraceCard.Curve: Scale]
    let lines: [Plot]
    let elevation: [Plot]
    let targets: [TargetPlot]
    let xDomain: ClosedRange<Double>

    init(
        points: [ActivityAnalysis.TracePoint], axis: ActivityAnalysis.Axis, curves: [ActivityTraceCard.Curve],
        targets: [RideAnalysis.Block], profile: PowerProfile?
    ) {
        self.points = points
        self.axis = axis
        self.curves = curves
        var ranges: [ActivityTraceCard.Curve: Scale] = [:]
        for curve in curves {
            ranges[curve] = Self.range(of: Self.scaleValues(curve, points: points, axis: axis, targets: targets))
        }
        self.ranges = ranges
        lines = Self.makeLines(points: points, axis: axis, curves: curves, ranges: ranges)
        elevation = Self.makeElevation(points: points, axis: axis)
        let powerRange = ranges[.power]
        self.targets = axis == .time && curves.contains(.power)
            ? Self.targetPlots(targets, range: powerRange, profile: profile)
            : []
        let positions = points.compactMap { $0.position(on: axis) }
        let low = positions.min() ?? 0
        let high = positions.max() ?? 1
        xDomain = low < high ? low...high : low...(low + 1)
    }

    /// The drawn height of `value` on `curve`, for the marker at the finger.
    func height(_ value: Double, for curve: ActivityTraceCard.Curve) -> Double? {
        ranges[curve]?.scaled(value)
    }

    /// The range each curve is scaled to, a little wider than its values.
    private static func range(of values: [Double]) -> Scale? {
        guard let low = values.min(), let high = values.max() else { return nil }
        return high > low ? Scale(low: low, high: high) : Scale(low: low - 1, high: high + 1)
    }

    /// The values `curve` is scaled to: its own, and for power on the time axis the planned
    /// targets too, so the line and its corridors share one scale.
    private static func scaleValues(
        _ curve: ActivityTraceCard.Curve, points: [ActivityAnalysis.TracePoint], axis: ActivityAnalysis.Axis,
        targets: [RideAnalysis.Block]
    ) -> [Double] {
        let values = points.compactMap(curve.value)
        guard curve == .power, axis == .time, !values.isEmpty else { return values }
        return values + targets.compactMap(\.power).flatMap { [$0.lower, $0.upper] }
    }

    private static func makeLines(
        points: [ActivityAnalysis.TracePoint], axis: ActivityAnalysis.Axis, curves: [ActivityTraceCard.Curve],
        ranges: [ActivityTraceCard.Curve: Scale]
    ) -> [Plot] {
        // More seconds than this between two points is a pause: three buckets, at least a minute.
        let step = points.count > 1 ? max(1, points[1].second - points[0].second) : 1
        let pauseSeconds = max(60, step * 3)
        var plots: [Plot] = []
        for curve in curves {
            guard let range = ranges[curve] else { continue }
            var stretch = 0
            var series = "\(curve.rawValue)-0"
            var previousSecond: Int?
            for point in points {
                guard let value = curve.value(point), let position = point.position(on: axis) else { continue }
                if let previousSecond, point.second - previousSecond > pauseSeconds {
                    stretch += 1
                    series = "\(curve.rawValue)-\(stretch)"
                }
                previousSecond = point.second
                plots.append(Plot(
                    id: plots.count, series: series, tint: curve.tint, position: position,
                    height: range.scaled(value)
                ))
            }
        }
        return plots
    }

    private static func makeElevation(points: [ActivityAnalysis.TracePoint], axis: ActivityAnalysis.Axis) -> [Plot] {
        guard let range = range(of: points.compactMap(\.altitude)) else { return [] }
        return points.enumerated().compactMap { index, point -> Plot? in
            guard let altitude = point.altitude, let position = point.position(on: axis) else { return nil }
            let share = (altitude - range.low) / (range.high - range.low)
            let height = 0.02 + share * (Self.elevationTop - 0.02)
            return Plot(id: index, series: "elevation", tint: CapyTheme.muted, position: position, height: height)
        }
    }

    private static func targetPlots(
        _ targets: [RideAnalysis.Block], range: Scale?, profile: PowerProfile?
    ) -> [TargetPlot] {
        guard let range else { return [] }
        return targets.compactMap { block -> TargetPlot? in
            guard let power = block.power, block.end > block.start else { return nil }
            let zone = TrainingZones.powerZone(for: (power.lower + power.upper) / 2, profile: profile)?.number ?? 3
            var low = range.scaled(power.lower)
            var high = range.scaled(power.upper)
            if high - low < Self.minimumTargetHeight {
                let middle = (low + high) / 2
                low = middle - Self.minimumTargetHeight / 2
                high = middle + Self.minimumTargetHeight / 2
            }
            return TargetPlot(
                id: block.index, start: Double(block.start) / 60, end: Double(block.end) / 60,
                low: low, high: high, color: RideZoneStyle.color(zone), isInterval: block.isInterval
            )
        }
    }
}

// MARK: - Chart

/// The lines, corridors and elevation. Equatable on what it draws, so a redraw of the card (the
/// readout, the page) never rebuilds its marks; the finger's place is drawn by
/// `TraceSelectionMarker` on top.
private struct TraceChart: View, Equatable {
    let drawing: TraceDrawing
    let progress: CGFloat
    let cursor: TraceCursor
    let selection: RideSelection

    /// SwiftUI compares views on the main thread. Should it ever compare off it, the charts count
    /// as different and are drawn again, rather than the assumption stopping the app (review L14).
    nonisolated static func == (lhs: TraceChart, rhs: TraceChart) -> Bool {
        guard Thread.isMainThread else { return false }
        return MainActor.assumeIsolated {
            lhs.drawing == rhs.drawing && lhs.progress == rhs.progress && lhs.cursor === rhs.cursor
                && lhs.selection === rhs.selection
        }
    }

    var body: some View {
        let axis = drawing.axis
        Chart {
            ForEach(drawing.targets) { target in
                RectangleMark(
                    xStart: .value("Start", target.start), xEnd: .value("End", target.end),
                    yStart: .value("Low", target.low), yEnd: .value("High", target.high)
                )
                .foregroundStyle(target.color.opacity(target.isInterval ? 0.22 : 0.12))
            }
            ForEach(drawing.elevation) { plot in
                AreaMark(
                    x: .value("Position", plot.position),
                    yStart: .value("Bottom", 0),
                    yEnd: .value("Elevation", plot.height)
                )
                .foregroundStyle(CapyTheme.muted.opacity(0.18))
            }
            ForEach(drawing.lines) { plot in
                LineMark(
                    x: .value("Position", plot.position),
                    y: .value("Value", plot.height),
                    series: .value("Curve", plot.series)
                )
                .foregroundStyle(plot.tint)
                .lineStyle(StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            }
        }
        .chartYScale(domain: 0...1.04)
        .chartYAxis(.hidden)
        .chartXScale(domain: drawing.xDomain)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                // Issue #957: solid hairline grid, labels small and muted.
                AxisGridLine(stroke: StrokeStyle(lineWidth: CapyTheme.hairlineWidth))
                    .foregroundStyle(CapyTheme.separator)
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(verbatim: Self.axisLabel(number, axis))
                            .font(.capyMicro)
                            .foregroundStyle(CapyTheme.muted)
                    }
                }
            }
        }
        .chartXSelection(value: Binding(
            get: { cursor.position },
            set: { cursor.move(to: $0, on: axis, in: drawing.points, selection: selection) }
        ))
        .chartOverlay { proxy in
            GeometryReader { geometry in
                // Not over the part still drawing in, which the plot's mask hides.
                if progress >= 1 {
                    TraceSelectionMarker(
                        cursor: cursor, drawing: drawing, proxy: proxy,
                        plotFrame: proxy.plotFrame.map { geometry[$0] } ?? .zero
                    )
                }
            }
            .allowsHitTesting(false)
        }
        // Only the plot is masked, so the axis labels stand from the start.
        .chartPlotStyle { plot in
            plot.mask(alignment: .leading) {
                GeometryReader { proxy in
                    Rectangle().frame(width: proxy.size.width * progress)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accessibilitySummary))
    }

    private static func axisLabel(_ value: Double, _ axis: ActivityAnalysis.Axis) -> String {
        switch axis {
        case .time:
            let minutes = Int(value.rounded())
            return minutes >= 60 ? String(format: "%d:%02d h", minutes / 60, minutes % 60) : "\(minutes)′"
        case .distance:
            let whole = value.rounded()
            return abs(value - whole) < 0.001
                ? "\(Int(whole)) km"
                : value.formatted(.number.precision(.fractionLength(1))) + " km"
        }
    }

    private var accessibilitySummary: String {
        let names = drawing.curves.map(\.title).joined(separator: ", ")
        return String(localized: "\(names) over the ride")
    }
}

/// The rule and the dots at the finger, drawn over the chart. The only part that redraws while
/// the finger moves.
private struct TraceSelectionMarker: View {
    let cursor: TraceCursor
    let drawing: TraceDrawing
    let proxy: ChartProxy
    let plotFrame: CGRect

    var body: some View {
        if let point = cursor.point, let position = point.position(on: drawing.axis),
           let x = proxy.position(forX: position) {
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(CapyTheme.ink)
                    .frame(width: 1, height: plotFrame.height)
                    .offset(x: plotFrame.minX + x - 0.5, y: plotFrame.minY)
                ForEach(drawing.curves) { curve in
                    if let value = curve.value(point), let height = drawing.height(value, for: curve),
                       let y = proxy.position(forY: height) {
                        // Design language §6: a 4.5 pt dot with a `surface` ring.
                        Circle()
                            .fill(curve.tint)
                            .overlay(Circle().strokeBorder(CapyTheme.surface, lineWidth: 1.5))
                            .frame(width: 7, height: 7)
                            .offset(x: plotFrame.minX + x - 3.5, y: plotFrame.minY + y - 3.5)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

// MARK: - Readout

/// Under the chart: the values at the finger, else room for them.
private struct TraceReadout: View {
    let cursor: TraceCursor
    let curves: [ActivityTraceCard.Curve]
    let hasMap: Bool

    var body: some View {
        if let point = cursor.point {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: place(point))
                    .font(.capyLabel.weight(.semibold))
                    .foregroundStyle(CapyTheme.ink)
                Text(verbatim: values(point))
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
        } else {
            // #1009: no hint, reading a chart by finger works the same everywhere. The empty
            // lines keep the readout's height, so the card doesn't jump under the finger.
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: " ")
                    .font(.capyLabel.weight(.semibold))
                Text(verbatim: " ")
                    .font(.capyCaption)
            }
            .hidden()
            .accessibilityHidden(true)
        }
    }

    /// "km 41.3 · 1:39:58 · 512 m"
    private func place(_ point: ActivityAnalysis.TracePoint) -> String {
        var parts: [String] = []
        if let kilometers = point.kilometers {
            parts.append("km " + kilometers.formatted(.number.precision(.fractionLength(1))))
        }
        parts.append(RideFormat.clock(point.second))
        if let altitude = point.altitude {
            parts.append("\(Int(altitude.rounded())) m")
        }
        return parts.joined(separator: " · ")
    }

    /// "262 W · 151 bpm · 88 rpm · 31.2 km/h"
    private func values(_ point: ActivityAnalysis.TracePoint) -> String {
        let parts = curves.compactMap { curve in curve.value(point).map(curve.text) }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }
}
