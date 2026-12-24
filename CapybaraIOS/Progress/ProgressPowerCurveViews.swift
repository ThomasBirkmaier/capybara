import SwiftUI
import Charts
import CapybaraTraining

// Issue #726: the "Power curve" card on the Progress tab's bike page — the best power from 15 s to
// 60 min of a week, month or year against all time, as a radar — and, since issue #987 on the same
// page, the classic curve of the same period, read under the finger. Every number comes from
// `PowerCurve` in the package; the views only draw and page.

/// The radar card. The bike page holds the period and the tapped spoke, so the curve under it
/// follows both.
struct ProgressPowerCurveCard: View {
    let overview: PowerCurve.Overview
    @Binding var scale: TrainingTime.Scale
    /// The tapped spoke, an index of `PowerCurve.durations`.
    let selected: Int?
    let onSelect: (Int) -> Void
    let page: (Int) -> Void

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                HStack(alignment: .firstTextBaseline) {
                    StatsCardTitle("Power curve")
                    Spacer(minLength: CapyTheme.space8)
                    Text(verbatim: PowerCurveText.ridesCount(overview.period.rides))
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                ProgressScaleSegmented(scale: $scale)
                PowerCurvePager(overview: overview, page: page)
                PowerCurveRadar(overview: overview, selected: selected, onSelect: onSelect)
                PowerCurveAreaLegend()
                PowerCurveLegend(overview: overview, showsPrevious: false)
            }
            .contentShape(Rectangle())
            .simultaneousGesture(PowerCurvePaging.swipe(overview, page: page))
        }
    }
}

/// The period's curve under the radar: duration on a logarithmic axis, the period before dashed.
/// Holding a finger on it reads a duration (issue #987, in place of the former table); it has no
/// paging swipe of its own, so a drag across it only reads.
struct ProgressPowerCurveLineCard: View {
    let overview: PowerCurve.Overview
    /// The spoke tapped on the radar, drawn as a larger point.
    let selected: Int?

    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 240

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                HStack(spacing: 0) {
                    StatsCardTitle("Power curve as a line")
                    CapyInfoButton(
                        "How the curve is worked out",
                        lines: """
                            The best average power over each duration, from every ride with power: trained \
                            in Capybara and imported. A second without power counts as 0 W. Touch and hold \
                            the curve to read a duration.
                            """
                    )
                }
                PowerCurveChart(overview: overview, selected: selected)
                    .frame(height: chartHeight)
                PowerCurveLegend(overview: overview, showsPrevious: true)
            }
        }
    }
}

// MARK: - Controls

private struct PowerCurvePager: View {
    let overview: PowerCurve.Overview
    let page: (Int) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack {
            ProgressPageButton(symbol: "chevron.left", label: "Earlier", enabled: overview.canGoBack) { page(-1) }
            Spacer()
            Text(verbatim: TimeText.periodTitle(overview.scale, overview.interval))
                .font(.capyCardTitle)
                .foregroundStyle(CapyTheme.ink)
                .monospacedDigit()
                .multilineTextAlignment(.center)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                .minimumScaleFactor(0.7)
            Spacer()
            ProgressPageButton(symbol: "chevron.right", label: "Later", enabled: overview.canGoForward) { page(1) }
        }
    }
}

private enum PowerCurvePaging {
    /// Paging by swiping across the card, like "Training time".
    static func swipe(_ overview: PowerCurve.Overview, page: @escaping (Int) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 30).onEnded { value in
            guard abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
            if value.translation.width < 0, overview.canGoForward {
                page(1)
            } else if value.translation.width > 0, overview.canGoBack {
                page(-1)
            }
        }
    }
}

private struct PowerCurveLegend: View {
    let overview: PowerCurve.Overview
    let showsPrevious: Bool

    var body: some View {
        StatsLegendRow {
            StatsLegendEntry(
                color: PowerCurveStyle.periodLine, label: TimeText.shortPeriodTitle(overview.scale, overview.interval)
            )
            StatsLegendEntry(color: PowerCurveStyle.allTimeLine, label: String(localized: "All time"))
            if showsPrevious, overview.previous.rides > 0 {
                StatsLegendEntry(
                    color: PowerCurveStyle.previousLine,
                    label: TimeText.shortPeriodTitle(overview.scale, overview.previousInterval)
                )
            }
        }
    }
}

/// What the three arcs on the radar's rim stand for, each key drawn as a piece of its arc. Issue
/// #1101: as dots, the zone colors of the areas read like the period's dot below them; the ride
/// color of every scheme lies close to one of the zones (Sprint's red beside Lavender's pink).
private struct PowerCurveAreaLegend: View {
    var body: some View {
        StatsLegendRow {
            ForEach(PowerCurve.Area.allCases, id: \.self) { area in
                HStack(spacing: 4) {
                    PowerCurveArcKey(color: PowerCurveStyle.color(area))
                    Text(PowerCurveStyle.name(area))
                        .font(.capyLegend)
                        .foregroundStyle(CapyTheme.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
    }
}

/// A short arc in an area's color, curved like the rim it marks and as thick.
private struct PowerCurveArcKey: View {
    let color: Color

    var body: some View {
        Canvas { context, size in
            var arc = Path()
            arc.addArc(
                center: CGPoint(x: size.width / 2, y: size.height * 1.6),
                radius: size.height * 1.3,
                startAngle: .degrees(-122), endAngle: .degrees(-58), clockwise: false
            )
            context.stroke(arc, with: .color(color.opacity(0.85)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
        .frame(width: 16, height: 10)
        .accessibilityHidden(true)
    }
}

// MARK: - Radar

/// Ride data in the ride color (#957): the period strong, all time pale, the period before a
/// dashed grey line; the grid in hairline grey; the three areas on the rim in zone colors.
private enum PowerCurveStyle {
    static let periodLine = CapyTheme.ride
    static let periodFill = CapyTheme.ride.opacity(0.38)
    static let allTimeFill = CapyTheme.ride.opacity(0.12)
    static let allTimeLine = CapyTheme.ride.opacity(0.45)
    static let previousLine = CapyTheme.muted
    static let grid = CapyTheme.separator

    static func color(_ area: PowerCurve.Area) -> Color {
        switch area {
        case .sprint: RideZoneStyle.color(6)
        case .vo2max: RideZoneStyle.color(5)
        case .endurance: RideZoneStyle.color(2)
        }
    }

    static func name(_ area: PowerCurve.Area) -> String {
        switch area {
        case .sprint: String(localized: "Sprint")
        case .vo2max: String(localized: "VO2max")
        case .endurance: String(localized: "Endurance")
        }
    }
}

/// Twelve spokes clockwise from 15 s at the top; period and all time on one square-root scale in
/// watts (`PowerCurve.radarRadius`), the period's watts at the spokes' ends, the three areas on
/// the rim. A tap picks the nearest spoke.
private struct PowerCurveRadar: View {
    let overview: PowerCurve.Overview
    let selected: Int?
    let onSelect: (Int) -> Void

    /// Room for the labels outside the rim: three lines on the tapped spoke (issue #987).
    @ScaledMetric(relativeTo: .caption) private var labelRoom: CGFloat = 58

    private static let count = PowerCurve.durations.count
    private static let step = 2 * Double.pi / Double(count)

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            // The labels stop growing at xxxLarge (see `label`), and so does the room kept for them:
            // beyond that they would overlap and leave no room for the shape.
            let radius = max(40, min(size.width, size.height) / 2 - min(labelRoom, 78))
            Canvas { context, _ in
                draw(in: &context, center: center, radius: radius)
            } symbols: {
                ForEach(0..<Self.count, id: \.self) { index in
                    label(index).tag(index)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { location in
                let offsetX = location.x - center.x
                let offsetY = location.y - center.y
                guard offsetX * offsetX + offsetY * offsetY > 100 else { return }
                var angle = atan2(Double(offsetX), Double(-offsetY))
                if angle < 0 { angle += 2 * .pi }
                onSelect(Int((angle / Self.step).rounded()) % Self.count)
            }
        }
        .aspectRatio(1.05, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(Text("Power curve"))
        // With a spoke picked, its full reading, as the grey box used to show it (issue #987).
        .accessibilityValue(Text(verbatim: selected.map { PowerCurveText.spokeAccessibilityValue(overview, index: $0) }
            ?? PowerCurveText.accessibilityValue(overview)))
        // Review re-check (L39): swiping up and down picks the spokes, as a tap does.
        .accessibilityHint(Text("Swipe up or down to pick a duration."))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onSelect(((selected ?? -1) + 1) % Self.count)
            case .decrement: onSelect(((selected ?? 0) - 1 + Self.count) % Self.count)
            @unknown default: break
            }
        }
    }

    /// The unit vector of spoke `index`, clockwise from the top.
    private static func direction(_ index: Int) -> CGVector {
        let angle = Double(index) * step
        return CGVector(dx: sin(angle), dy: -cos(angle))
    }

    private static func point(_ index: Int, distance: CGFloat, center: CGPoint) -> CGPoint {
        let direction = direction(index)
        return CGPoint(x: center.x + direction.dx * distance, y: center.y + direction.dy * distance)
    }

    private func draw(in context: inout GraphicsContext, center: CGPoint, radius: CGFloat) {
        let scaleMax = PowerCurve.radarScaleMax(overview.allTime)
        let rim = radius + 8
        drawGrid(in: &context, center: center, radius: radius, rim: rim)

        let allTime = shape(overview.allTime, scaleMax: scaleMax, center: center, radius: radius)
        context.fill(allTime, with: .color(PowerCurveStyle.allTimeFill))
        context.stroke(allTime, with: .color(PowerCurveStyle.allTimeLine), lineWidth: 1)
        if overview.period.rides > 0 {
            let period = shape(overview.period, scaleMax: scaleMax, center: center, radius: radius)
            context.fill(period, with: .color(PowerCurveStyle.periodFill))
            context.stroke(
                period, with: .color(PowerCurveStyle.periodLine), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round)
            )
            for (index, watts) in overview.period.watts.enumerated() {
                guard let watts else { continue }
                let distance = radius * PowerCurve.radarRadius(watts: watts, scaleMax: scaleMax)
                let dot = Self.point(index, distance: distance, center: center)
                let size: CGFloat = index == selected ? 8 : 5
                let rect = CGRect(x: dot.x - size / 2, y: dot.y - size / 2, width: size, height: size)
                context.fill(Path(ellipseIn: rect), with: .color(CapyTheme.surface))
                context.stroke(Path(ellipseIn: rect), with: .color(PowerCurveStyle.periodLine), lineWidth: 1.4)
            }
        }

        for index in 0..<Self.count {
            guard let symbol = context.resolveSymbol(id: index) else { continue }
            let direction = Self.direction(index)
            let anchor = UnitPoint(x: 0.5 - 0.5 * direction.dx, y: 0.5 - 0.5 * direction.dy)
            context.draw(symbol, at: Self.point(index, distance: rim + 8, center: center), anchor: anchor)
        }
    }

    /// The rings, the spokes and the three areas on the rim.
    private func drawGrid(in context: inout GraphicsContext, center: CGPoint, radius: CGFloat, rim: CGFloat) {
        for share in [0.25, 0.5, 0.75, 1.0] {
            let ring = radius * share
            context.stroke(
                Path(ellipseIn: CGRect(x: center.x - ring, y: center.y - ring, width: 2 * ring, height: 2 * ring)),
                with: .color(PowerCurveStyle.grid), lineWidth: 1
            )
        }
        for index in 0..<Self.count {
            var spoke = Path()
            spoke.move(to: center)
            spoke.addLine(to: Self.point(index, distance: radius, center: center))
            context.stroke(spoke, with: .color(PowerCurveStyle.grid), lineWidth: CapyTheme.hairlineWidth)
        }
        for area in PowerCurve.Area.allCases {
            var arc = Path()
            arc.addArc(
                center: center, radius: rim,
                startAngle: .radians((Double(area.spokes.lowerBound) - 0.42) * Self.step - .pi / 2),
                endAngle: .radians((Double(area.spokes.upperBound) + 0.42) * Self.step - .pi / 2),
                clockwise: false
            )
            context.stroke(
                arc, with: .color(PowerCurveStyle.color(area).opacity(0.85)),
                style: StrokeStyle(lineWidth: 3, lineCap: .round)
            )
        }
    }

    /// The polygon of `envelope`; a duration without a value sits at the centre.
    private func shape(_ envelope: PowerCurve.Envelope, scaleMax: Int, center: CGPoint, radius: CGFloat) -> Path {
        var path = Path()
        for (index, watts) in envelope.watts.enumerated() {
            let distance = radius * PowerCurve.radarRadius(watts: watts ?? 0, scaleMax: scaleMax)
            let point = Self.point(index, distance: distance, center: center)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }

    /// The duration over the period's watts, aligned away from the centre; the tapped spoke adds
    /// the share of the best (issue #987, in place of the grey box under the radar).
    private func label(_ index: Int) -> some View {
        let horizontal = Self.direction(index).dx
        let alignment: HorizontalAlignment = horizontal > 0.3 ? .leading : horizontal < -0.3 ? .trailing : .center
        let watts = overview.period.rides > 0 ? overview.period.watts[index] : nil
        return VStack(alignment: alignment, spacing: 0) {
            Text(verbatim: PowerCurveText.shortDuration(index))
                .font(.capyMicro)
                .foregroundStyle(CapyTheme.muted)
            Text(verbatim: watts.map(PowerCurveText.watts) ?? "–")
                .font(.capyLegend.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(index == selected ? CapyTheme.accentText : CapyTheme.ink)
            if index == selected, let share = overview.reading(at: index).share {
                Text(verbatim: PowerCurveText.percent(share))
                    .font(.capyMicro.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(CapyTheme.accentText)
            }
        }
        .lineLimit(1)
        .fixedSize()
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

// MARK: - Curve

/// Duration on a logarithmic axis, all time as a line, the gap to it shaded, the period as a line
/// with its points, the period before dashed.
private struct PowerCurveChart: View {
    let overview: PowerCurve.Overview
    let selected: Int?

    private struct Point: Identifiable {
        var seconds: Double
        var watts: Double
        var id: Double { seconds }
    }

    private func points(_ envelope: PowerCurve.Envelope) -> [Point] {
        zip(PowerCurve.durations, envelope.watts).compactMap { seconds, watts in
            watts.map { Point(seconds: Double(seconds), watts: Double($0)) }
        }
    }

    private struct Gap: Identifiable {
        var seconds: Double
        var low: Double
        var high: Double
        var id: Double { seconds }
    }

    /// Where both the period and all time have a value.
    private var gap: [Gap] {
        zip(PowerCurve.durations, zip(overview.period.watts, overview.allTime.watts)).compactMap { seconds, pair in
            guard let low = pair.0, let high = pair.1 else { return nil }
            return Gap(seconds: Double(seconds), low: Double(low), high: Double(high))
        }
    }

    /// The same for every period of the scale (issue #871), so paging never moves the axis.
    private var domain: ClosedRange<Double> {
        PowerCurve.axisDomain(overview.axisWatts)
    }

    /// The period's watts with their share of the best, the best with its day, the period before.
    private func readout(_ index: Int) -> ChartReadoutContent<Double>? {
        let reading = overview.reading(at: index)
        var rows: [ChartReadoutRow] = []
        if let watts = reading.periodWatts {
            let value = reading.share.map { "\(PowerCurveText.watts(watts)) · \(PowerCurveText.percent($0))" }
                ?? PowerCurveText.watts(watts)
            rows.append(ChartReadoutRow(
                TimeText.shortPeriodTitle(overview.scale, overview.interval), value,
                color: PowerCurveStyle.periodLine, y: Double(watts)
            ))
        }
        if let best = reading.bestWatts {
            rows.append(ChartReadoutRow(
                PowerCurveText.bestLabel(reading.bestDate), PowerCurveText.watts(best),
                color: PowerCurveStyle.allTimeLine, y: Double(best)
            ))
        }
        if overview.previous.rides > 0, let previous = reading.previousWatts {
            rows.append(ChartReadoutRow(
                TimeText.shortPeriodTitle(overview.scale, overview.previousInterval), PowerCurveText.watts(previous),
                color: PowerCurveStyle.previousLine, y: Double(previous)
            ))
        }
        guard !rows.isEmpty else { return nil }
        return ChartReadoutContent(
            x: Double(PowerCurve.durations[reading.index]), title: PowerCurveText.longDuration(reading.index),
            rows: rows
        )
    }

    var body: some View {
        let domain = self.domain
        Chart {
            ForEach(gap) { item in
                AreaMark(
                    x: .value("Duration", item.seconds),
                    yStart: .value("Period", item.low),
                    yEnd: .value("Best", item.high)
                )
                .foregroundStyle(PowerCurveStyle.allTimeFill)
                .interpolationMethod(.monotone)
            }
            ForEach(points(overview.allTime)) { point in
                LineMark(
                    x: .value("Duration", point.seconds), y: .value("Power", point.watts),
                    series: .value("Series", "allTime")
                )
                .foregroundStyle(PowerCurveStyle.allTimeLine)
                .lineStyle(StrokeStyle(lineWidth: 1.4))
                .interpolationMethod(.monotone)
            }
            ForEach(points(overview.previous)) { point in
                LineMark(
                    x: .value("Duration", point.seconds), y: .value("Power", point.watts),
                    series: .value("Series", "previous")
                )
                .foregroundStyle(PowerCurveStyle.previousLine)
                .lineStyle(StatsChartStyle.referenceStroke)
                .interpolationMethod(.monotone)
            }
            ForEach(points(overview.period)) { point in
                LineMark(
                    x: .value("Duration", point.seconds), y: .value("Power", point.watts),
                    series: .value("Series", "period")
                )
                .foregroundStyle(PowerCurveStyle.periodLine)
                .lineStyle(StatsChartStyle.trendStroke)
                .interpolationMethod(.monotone)
                PointMark(x: .value("Duration", point.seconds), y: .value("Power", point.watts))
                    .foregroundStyle(PowerCurveStyle.periodLine)
                    .symbolSize(point.seconds == selected.map { Double(PowerCurve.durations[$0]) } ? 60 : 20)
            }
        }
        .chartXScale(domain: 15...3_600, type: .log)
        .chartYScale(domain: domain, type: .log)
        .chartXAxis {
            AxisMarks(values: [15.0, 60, 300, 1_200, 3_600]) { value in
                StatsChartStyle.gridLine.foregroundStyle(CapyTheme.separator)
                AxisValueLabel {
                    if let seconds = value.as(Double.self) {
                        Text(verbatim: PowerCurveText.shortDuration(PowerCurve.nearestIndex(seconds: seconds)))
                    }
                }
                .font(StatsChartStyle.axisFont)
                .foregroundStyle(CapyTheme.muted)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: PowerCurveText.wattTicks(in: domain)) { value in
                StatsChartStyle.gridLine.foregroundStyle(CapyTheme.separator)
                AxisValueLabel {
                    if let watts = value.as(Double.self) {
                        Text(verbatim: "\(Int(watts))")
                    }
                }
                .font(StatsChartStyle.axisFont)
                .foregroundStyle(CapyTheme.muted)
            }
        }
        // Issue #987: the shared readout (#865) in place of the former table, snapped to the
        // nearest duration on the logarithmic axis.
        .chartReadout(Double.self) { seconds in
            readout(PowerCurve.nearestIndex(seconds: seconds))
        }
        .accessibilityLabel(Text("Power curve as a line"))
        .accessibilityValue(Text(verbatim: PowerCurveText.curveAccessibilityValue(overview)))
    }
}

// MARK: - Text

enum PowerCurveText {
    /// "15s", "1m", "60m" on the radar and the axis.
    static func shortDuration(_ index: Int) -> String {
        let seconds = PowerCurve.durations[index]
        return seconds < 60 ? String(localized: "\(seconds)s") : String(localized: "\(seconds / 60)m")
    }

    /// "15 s", "1 min", "60 min".
    static func longDuration(_ index: Int) -> String {
        let seconds = PowerCurve.durations[index]
        return seconds < 60 ? String(localized: "\(seconds) s") : String(localized: "\(seconds / 60) min")
    }

    /// "227 W", with a no-break space. Nonisolated, so `Optional.map` can take it as is.
    nonisolated static func watts(_ watts: Int) -> String {
        "\(watts)\u{00A0}W"
    }

    static func percent(_ share: Double) -> String {
        String(localized: "\(Int((share * 100).rounded())) %")
    }

    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).year())
    }

    /// 100, 200, 400 … inside `domain`, for the logarithmic power axis.
    static func wattTicks(in domain: ClosedRange<Double>) -> [Double] {
        [50.0, 100, 150, 200, 300, 400, 600, 800, 1_000, 1_500].filter { domain.contains($0) }
    }

    static func ridesCount(_ count: Int) -> String {
        switch count {
        case 0: String(localized: "No rides with power")
        case 1: String(localized: "1 ride with power")
        default: String(localized: "\(count) rides with power")
        }
    }

    /// "Best · 7 Sep 2025" in the curve's readout; "Best" alone without a day.
    static func bestLabel(_ date: Date?) -> String {
        guard let date else { return String(localized: "Best") }
        return String(localized: "Best · \(day(date))")
    }

    /// VoiceOver on the radar with a spoke picked: "5 min, 227 W, 91 % of your best. Best 251 W on
    /// 7 Sep 2025."
    static func spokeAccessibilityValue(_ overview: PowerCurve.Overview, index: Int) -> String {
        let reading = overview.reading(at: index)
        var parts = [longDuration(index)]
        parts.append(reading.periodWatts.map(watts) ?? String(localized: "no ride"))
        if let share = reading.share {
            parts.append(String(localized: "\(percent(share)) of your best"))
        }
        var text = parts.joined(separator: ", ") + "."
        if let best = reading.bestWatts, let date = reading.bestDate {
            text += " " + String(localized: "Best \(watts(best)) on \(day(date)).")
        }
        return text
    }

    /// VoiceOver on the curve: every duration with the period's watts, their share and the best.
    static func curveAccessibilityValue(_ overview: PowerCurve.Overview) -> String {
        PowerCurve.durations.indices.compactMap { index in
            let reading = overview.reading(at: index)
            guard let best = reading.bestWatts else { return nil }
            let period = reading.periodWatts.map(watts) ?? String(localized: "no ride")
            let share = reading.share.map { " (\(percent($0)))" } ?? ""
            return String(localized: "\(longDuration(index)): \(period)\(share), best \(watts(best))")
        }
        .joined(separator: "; ")
    }

    /// VoiceOver: the period's watts per duration.
    static func accessibilityValue(_ overview: PowerCurve.Overview) -> String {
        guard overview.period.rides > 0 else {
            return String(localized: "No ride with power in this period")
        }
        return PowerCurve.durations.indices.compactMap { index in
            overview.period.watts[index].map { "\(longDuration(index)) \(watts($0))" }
        }
        .joined(separator: ", ")
    }
}
