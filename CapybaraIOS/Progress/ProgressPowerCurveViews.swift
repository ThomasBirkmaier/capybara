import SwiftUI
import Charts
import CapybaraTraining

// Issue #726: the "Power curve" card on the Progress tab — the best power from 15 s to 60 min of
// a week, month or year against all time, as a radar — and its detail page with the classic
// power curve. Every number comes from `PowerCurve` in the package; the views only draw and page.

struct ProgressPowerCurveCard: View {
    let rides: [PowerCurve.RideCurve]
    /// Opens the detail page on the shown period.
    let onOpen: (TrainingTime.Scale, Date?) -> Void

    @State private var scale: TrainingTime.Scale = .month
    /// A date inside the shown period; nil follows today.
    @State private var anchor: Date?
    /// The tapped spoke, an index of `PowerCurve.durations`.
    @State private var selected: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let overview = PowerCurve.overview(rides: rides, scale: scale, anchor: anchor ?? Date())
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                StatsCardTitle("Power curve")
                ProgressScaleSegmented(scale: $scale)
                PowerCurvePager(overview: overview) { page($0) }
                PowerCurveRadar(overview: overview, selected: selected) { index in
                    selected = selected == index ? nil : index
                }
                PowerCurveAreaLegend()
                PowerCurveLegend(overview: overview, showsPrevious: false)
                PowerCurveDetail(overview: overview, selected: selected)
                Button {
                    onOpen(scale, anchor)
                } label: {
                    HStack(spacing: 2) {
                        Text("Power curve over time")
                        Image(systemName: "chevron.right")
                            .accessibilityHidden(true)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CapyTheme.accentText)
                    .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .contentShape(Rectangle())
            .simultaneousGesture(PowerCurvePaging.swipe(overview) { page($0) })
        }
        .onChange(of: scale) {
            // Issue #961: in the same motion as the scale switch.
            withAnimation(ProgressScaleSegmented.animation(reduceMotion: reduceMotion)) {
                anchor = nil
                selected = nil
            }
        }
    }

    private func page(_ count: Int) {
        anchor = PowerCurve.anchor(scale, from: anchor, by: count)
    }
}

/// The detail page: the classic power curve of the period, the period before dashed, and every
/// duration in a table.
struct ProgressPowerCurveScreen: View {
    let rides: [PowerCurve.RideCurve]

    @State private var scale: TrainingTime.Scale
    @State private var anchor: Date?
    /// The duration picked in the chart, in seconds.
    @State private var selectedSeconds: Double?
    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 240
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(rides: [PowerCurve.RideCurve], scale: TrainingTime.Scale, anchor: Date?) {
        self.rides = rides
        _scale = State(initialValue: scale)
        _anchor = State(initialValue: anchor)
    }

    private var selected: Int? {
        selectedSeconds.map { PowerCurve.nearestIndex(seconds: $0) }
    }

    var body: some View {
        let overview = PowerCurve.overview(rides: rides, scale: scale, anchor: anchor ?? Date())
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                CapyCard {
                    VStack(alignment: .leading, spacing: CapyTheme.space12) {
                        ProgressScaleSegmented(scale: $scale)
                        // Swiping pages only on the pager: across the chart a drag picks a duration.
                        PowerCurvePager(overview: overview) { page($0) }
                            .contentShape(Rectangle())
                            .simultaneousGesture(PowerCurvePaging.swipe(overview) { page($0) })
                        PowerCurveChart(overview: overview, selected: selected, selectedSeconds: $selectedSeconds)
                            .frame(height: chartHeight)
                        PowerCurveLegend(overview: overview, showsPrevious: true)
                        PowerCurveDetail(overview: overview, selected: selected)
                    }
                }
                PowerCurveTable(overview: overview)
                Text("""
                    The best average power over each duration, from every ride with power: trained \
                    in Capybara and imported. A second without power counts as 0 W.
                    """)
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, CapyTheme.space16)
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
        .navigationTitle("Power curve")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: scale) {
            // Issue #961: in the same motion as the scale switch, so the lines morph in one go.
            withAnimation(ProgressScaleSegmented.animation(reduceMotion: reduceMotion)) {
                anchor = nil
                selectedSeconds = nil
            }
        }
    }

    private func page(_ count: Int) {
        anchor = PowerCurve.anchor(scale, from: anchor, by: count)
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
        HStack(spacing: CapyTheme.space12) {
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
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

/// What the three arcs on the radar's rim stand for.
private struct PowerCurveAreaLegend: View {
    var body: some View {
        HStack(spacing: CapyTheme.space12) {
            ForEach(PowerCurve.Area.allCases, id: \.self) { area in
                StatsLegendEntry(color: PowerCurveStyle.color(area), label: PowerCurveStyle.name(area))
            }
        }
    }
}

/// The tapped duration, or the period at a glance.
private struct PowerCurveDetail: View {
    let overview: PowerCurve.Overview
    let selected: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space4) {
            if let selected {
                Text(verbatim: PowerCurveText.selectedTitle(overview, index: selected))
                    .font(.capyLabel.weight(.semibold))
                    .foregroundStyle(CapyTheme.ink)
                Text(verbatim: PowerCurveText.selectedDetail(overview, index: selected))
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            } else if overview.period.rides > 0 {
                Text(verbatim: PowerCurveText.ridesCount(overview.period.rides))
                    .font(.capyLabel.weight(.semibold))
                    .foregroundStyle(CapyTheme.ink)
                if let extremes = overview.closestAndFurthest {
                    Text(verbatim: PowerCurveText.extremes(overview, extremes))
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
            } else {
                Text("No ride with power in this period. The pale shape shows your bests of all time.")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(CapyTheme.space12)
        .background(
            RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous).fill(CapyTheme.surfaceRaised)
        )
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

    @ScaledMetric(relativeTo: .caption) private var labelRoom: CGFloat = 50

    private static let count = PowerCurve.durations.count
    private static let step = 2 * Double.pi / Double(count)

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            // The labels stop growing at xxxLarge (see `label`), and so does the room kept for them:
            // beyond that they would overlap and leave no room for the shape.
            let radius = max(40, min(size.width, size.height) / 2 - min(labelRoom, 68))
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
        .accessibilityValue(Text(verbatim: PowerCurveText.accessibilityValue(overview)))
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

    /// The duration over the period's watts, aligned away from the centre.
    private func label(_ index: Int) -> some View {
        let horizontal = Self.direction(index).dx
        let alignment: HorizontalAlignment = horizontal > 0.3 ? .leading : horizontal < -0.3 ? .trailing : .center
        let watts = overview.period.rides > 0 ? overview.period.watts[index] : nil
        return VStack(alignment: alignment, spacing: 0) {
            Text(verbatim: PowerCurveText.shortDuration(index))
                .font(.capyMicro)
                .foregroundStyle(CapyTheme.muted)
            Text(verbatim: watts.map(PowerCurveText.watts) ?? "–")
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(index == selected ? CapyTheme.accentText : CapyTheme.ink)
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
    @Binding var selectedSeconds: Double?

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
            if let selected {
                RuleMark(x: .value("Duration", Double(PowerCurve.durations[selected])))
                    .foregroundStyle(CapyTheme.ink)
                    .lineStyle(StrokeStyle(lineWidth: 1))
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
        .chartXSelection(value: $selectedSeconds)
        .accessibilityLabel(Text("Power curve"))
        .accessibilityValue(Text(verbatim: PowerCurveText.accessibilityValue(overview)))
    }
}

/// Every duration: the period's watts, the best of all time with its day and the share.
private struct PowerCurveTable: View {
    let overview: PowerCurve.Overview

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space8) {
                HStack {
                    Text("Duration").frame(maxWidth: .infinity, alignment: .leading)
                    Text(verbatim: TimeText.shortPeriodTitle(overview.scale, overview.interval))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    Text("Best").frame(maxWidth: .infinity, alignment: .trailing)
                }
                .capySubhead()
                .foregroundStyle(CapyTheme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                let shares = overview.period.shares(of: overview.allTime)
                ForEach(PowerCurve.durations.indices, id: \.self) { index in
                    Rectangle()
                        .fill(CapyTheme.separator)
                        .frame(height: CapyTheme.hairlineWidth)
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: PowerCurveText.longDuration(index))
                            .font(.capyLabel)
                            .foregroundStyle(CapyTheme.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .trailing, spacing: 2) {
                            ValueUnitText(formatted: overview.period.watts[index].map(PowerCurveText.watts) ?? "–")
                            if let share = shares[index] {
                                Text(verbatim: PowerCurveText.percent(share))
                                    .font(.capyCaption)
                                    .foregroundStyle(CapyTheme.muted)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        VStack(alignment: .trailing, spacing: 2) {
                            ValueUnitText(formatted: overview.allTime.watts[index].map(PowerCurveText.watts) ?? "–")
                            if let date = overview.allTime.dates[index] {
                                Text(verbatim: PowerCurveText.day(date))
                                    .font(.capyCaption)
                                    .foregroundStyle(CapyTheme.muted)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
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
        count == 1 ? String(localized: "1 ride with power") : String(localized: "\(count) rides with power")
    }

    /// "Closest to your best at 45 min (86 %), furthest at 30 s (40 %). Tap a spoke for details."
    static func extremes(_ overview: PowerCurve.Overview, _ extremes: (closest: Int, furthest: Int)) -> String {
        let shares = overview.period.shares(of: overview.allTime)
        let closest = percent(shares[extremes.closest] ?? 0)
        let furthest = percent(shares[extremes.furthest] ?? 0)
        let closestName = longDuration(extremes.closest)
        let furthestName = longDuration(extremes.furthest)
        return String(
            localized: "Closest to your best at \(closestName) (\(closest)), furthest at \(furthestName) (\(furthest))."
        )
    }

    /// "5 min · 227 W"
    static func selectedTitle(_ overview: PowerCurve.Overview, index: Int) -> String {
        let value = overview.period.watts[index].map(watts) ?? String(localized: "no ride")
        return "\(longDuration(index)) · \(value)"
    }

    /// "91 % of your best. Ridden 13 Oct 2026; best 251 W on 7 Sep 2025."
    static func selectedDetail(_ overview: PowerCurve.Overview, index: Int) -> String {
        var parts: [String] = []
        if let share = overview.period.shares(of: overview.allTime)[index],
           let date = overview.period.dates[index] {
            parts.append(String(localized: "\(percent(share)) of your best, ridden \(day(date))."))
        }
        if let best = overview.allTime.watts[index], let date = overview.allTime.dates[index] {
            parts.append(String(localized: "Best \(watts(best)) on \(day(date))."))
        }
        return parts.joined(separator: " ")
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
