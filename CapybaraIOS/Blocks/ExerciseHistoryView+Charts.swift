import SwiftUI
import Charts
import CapybaraTraining

/// The per-chart cards `ExerciseHistoryView` composes from `ExerciseHistory.charts` — split out of
/// the main file to keep it to the header and body (issue #431). Every chart plots against a real
/// date axis (`.value("Date", date, unit: .day)`, domain from `ExerciseHistory.dateDomain`).
extension ExerciseHistoryView {

    // MARK: - Series labels (legend keys)

    var estimateLabel: String { String(localized: "Estimate") }
    var singleDaysLabel: String { String(localized: "Single days") }
    var trackedLabel: String { String(localized: "Tracked 1RM") }

    // MARK: - Shared chart pieces

    /// The x-domain every chart shares, from the dates it plots (never empty: the view only draws
    /// charts when it has points).
    func xDomain(_ dates: [Date]) -> ClosedRange<Date> {
        ExerciseHistory.dateDomain(dates: dates) ?? Date()...Date().addingTimeInterval(86_400)
    }

    /// The calm trend (`SmoothedTrend`, issue #724) through the points that carry a value.
    static func trend(
        _ points: [ExerciseHistory.Point], value: (ExerciseHistory.Point) -> Double?
    ) -> [[SmoothedTrend.Sample]] {
        SmoothedTrend.segments(points.compactMap { point in
            value(point).map { SmoothedTrend.Reading(date: point.date, value: $0) }
        })
    }

    /// The legend of a chart with only a trend and its single days.
    func dayLegend(hasTrend: Bool) -> some View {
        HStack(spacing: 12) {
            if hasTrend { StatsLegendKey(kind: .trend(band: true), label: String(localized: "Trend")) }
            StatsLegendKey(kind: .dayDots, label: singleDaysLabel)
        }
    }

    // MARK: - Logged max

    /// The logged-max chart lives in its own view (`ExerciseHistoryLoggedMaxChart`) so its drag
    /// selection state re-renders only that card, not the whole history view's engine walk.
    @ViewBuilder func loggedMaxCard(_ points: [ExerciseHistory.Point]) -> some View {
        ExerciseHistoryLoggedMaxChart(
            points: points, domain: xDomain(points.map(\.date)), unit: prefs.unit, height: chartHeight
        )
    }

    // MARK: - Estimated 1RM

    /// The estimated 1RM over time in the calm history style (issue #724). In front, the running
    /// estimate (issue #664, `OneRepMaxEstimate.states`) as the accent line on its 80 % band; behind
    /// it, the estimated 1RM each day's best-rated set implies as a quiet dot, with a small ★ where
    /// `isRecord` holds. A main lift additionally draws its tracked 1RM as a thin dashed step line
    /// over the same date range (`ExerciseHistory.trackedSteps`), marking each real change: a circle
    /// for an entered value, a diamond for an adopted projection, a square for one taken from the
    /// estimate. Every mark carries its own style, so there is no style scale whose domain could
    /// change with the data; the legend lists only what is drawn, and a footnote explains markers.
    @ViewBuilder func estimatedCard(
        _ points: [ExerciseHistory.Point], changes: [OneRepMax.OneRepMaxChange],
        running: [OneRepMaxEstimate.State] = []
    ) -> some View {
        let fromKg = prefs.unit.fromKg
        let dates = points.map(\.date)
        // The range ends at the chart's padded x-domain (or a later 1RM change), so even with every
        // session on one day the carried value spans at least two steps and draws as a line.
        let upper = max(xDomain(dates).upperBound, changes.last?.date ?? .distantPast)
        let steps = dates.first.map {
            ExerciseHistory.trackedSteps(changes, in: $0...upper)
        } ?? []
        let trend: [[SmoothedTrend.Sample]] = running.count > 1 ? [running.map { state in
            SmoothedTrend.Sample(
                date: state.date, value: fromKg(state.kilograms),
                low: fromKg(state.kilograms - state.band), high: fromKg(state.kilograms + state.band)
            )
        }] : []
        let allValues = points.compactMap { $0.estimatedOneRM.map(fromKg) }
            + steps.map { fromKg($0.kilograms) }
            + trend.joined().flatMap { sample in [sample.low, sample.high] }
        StatsChartCard("Estimated 1RM · \(prefs.unit.unitLabel)") {
            if allValues.isEmpty {
                StatsEmptyNote("Log a set at RPE 7 or higher with up to 8 reps to see its estimated 1RM.")
            } else {
                Chart {
                    StatsTrendMarks.trend(trend, formatted: { "\(IOSFormat.weight($0)) \(prefs.unit.unitLabel)" })
                    ExerciseHistoryMarks.dayDots(
                        points, label: singleDaysLabel, value: { $0.estimatedOneRM.map(fromKg) },
                        formatted: { "\(IOSFormat.weight($0)) \(prefs.unit.unitLabel)" },
                        showsRecords: true
                    )
                    trackedMarks(steps)
                }
                .chartXScale(domain: xDomain(dates).lowerBound...upper)
                .chartXAxis { StatsChartStyle.quietAxis }
                .chartYScale(domain: StatsChartScale.valueDomain(allValues))
                .chartYAxis { StatsChartStyle.quietAxis }
                .chartLegend(position: .bottom, alignment: .leading, spacing: 8) {
                    estimatedLegend(points, steps: steps, hasTrend: !trend.isEmpty)
                }
                .statsChartMotion()
                .frame(height: chartHeight)
                .accessibilityLabel(Text("Estimated 1RM"))
                estimatedNotes(points, steps: steps, running: running)
            }
        }
    }

    /// The legend of the estimated-1RM chart: only the series actually shown.
    private func estimatedLegend(
        _ points: [ExerciseHistory.Point], steps: [ExerciseHistory.TrackedStep], hasTrend: Bool
    ) -> some View {
        HStack(spacing: 12) {
            if hasTrend {
                StatsLegendKey(kind: .trend(band: true), label: estimateLabel)
            }
            if points.contains(where: { $0.estimatedOneRM != nil }) {
                StatsLegendKey(kind: .dayDots, label: singleDaysLabel)
            }
            if !steps.isEmpty {
                StatsLegendKey(kind: .reference, label: trackedLabel)
            }
        }
    }

    /// The lines under the estimated-1RM chart: where the running estimate stands today, and
    /// what the chart's markers mean (only those drawn).
    @ViewBuilder private func estimatedNotes(
        _ points: [ExerciseHistory.Point], steps: [ExerciseHistory.TrackedStep],
        running: [OneRepMaxEstimate.State]
    ) -> some View {
        if let today = OneRepMaxEstimate.current(running, now: Date()) {
            Text(verbatim: today.summaryText(unit: prefs.unit))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        let changes = steps.filter(\.isChange)
        let keys = [
            points.contains(where: \.isRecord) ? String(localized: "★ new estimated max") : nil,
            changes.contains { $0.source == .entered } ? String(localized: "● entered") : nil,
            changes.contains { $0.source == .projected } ? String(localized: "◆ projected") : nil,
            changes.contains { $0.source == .estimated } ? String(localized: "■ from estimate") : nil
        ].compactMap { $0 }
        if !keys.isEmpty {
            Text(verbatim: keys.joined(separator: " · "))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    /// The tracked-1RM step line (thin, dashed, `.stepEnd`) plus a small marker on every real change.
    @ChartContentBuilder
    private func trackedMarks(_ steps: [ExerciseHistory.TrackedStep]) -> some ChartContent {
        let fromKg = prefs.unit.fromKg
        ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
            if steps.count > 1 {
                LineMark(
                    x: .value("Date", step.date, unit: .day),
                    y: .value("Value", fromKg(step.kilograms)),
                    series: .value("Run", trackedLabel)
                )
                .interpolationMethod(.stepEnd)
                .lineStyle(StatsChartStyle.referenceStroke)
            }
            // A lone step has no line to draw, so it gets a marker even if it isn't a change.
            if step.isChange || steps.count == 1 {
                PointMark(x: .value("Date", step.date, unit: .day), y: .value("Value", fromKg(step.kilograms)))
                    .symbol(Self.trackedSymbol(step.source))
                    .symbolSize(StatsChartStyle.referenceMarkerSize)
            }
        }
        .foregroundStyle(StatsChartStyle.referenceColor)
    }

    /// The marker of a tracked-1RM change: circle entered, diamond projected, square estimated.
    private static func trackedSymbol(_ source: OneRMSource) -> BasicChartSymbolShape {
        switch source {
        case .entered: return .circle
        case .projected: return .diamond
        case .estimated: return .square
        }
    }

    // MARK: - Max reps

    /// The most reps in one set per day, for a bodyweight reps exercise. Tick marks sit on whole
    /// reps only, at an explicit step (see `LiftProgressionView+Charts.repsCard`).
    @ViewBuilder func maxRepsCard(_ points: [ExerciseHistory.Point]) -> some View {
        let trend = Self.trend(points) { $0.maxReps.map(Double.init) }
        let highest = max(
            Double(points.compactMap(\.maxReps).max() ?? 0), trend.joined().map(\.high).max() ?? 0
        )
        let step = max(1, Int(ceil(highest / 5)))
        let upper = max(1, Int(ceil(highest / Double(step))) * step)
        StatsChartCard("Max reps") {
            Chart {
                StatsTrendMarks.trend(trend, formatted: { "\(Int($0.rounded()))" })
                ExerciseHistoryMarks.dayDots(
                    points, label: singleDaysLabel, value: { $0.maxReps.map(Double.init) },
                    formatted: { "\(Int($0))" }
                )
            }
            .chartXScale(domain: xDomain(points.map(\.date)))
            .chartXAxis { StatsChartStyle.quietAxis }
            .chartYScale(domain: 0...Double(upper))
            .chartYAxis {
                AxisMarks(values: Array(stride(from: 0.0, through: Double(upper), by: Double(step)))) { value in
                    StatsChartStyle.gridLine.foregroundStyle(CapyTheme.separator)
                    AxisValueLabel {
                        if let displayValue = value.as(Double.self) {
                            Text(verbatim: "\(Int(displayValue))")
                        }
                    }
                }
            }
            .chartLegend(position: .bottom, alignment: .leading, spacing: 8) { dayLegend(hasTrend: !trend.isEmpty) }
            .statsChartMotion()
            .frame(height: chartHeight)
            .accessibilityLabel(Text("Max reps"))
        }
    }

    // MARK: - Longest hold

    /// The longest hold per day, for a `.time` exercise; y labels in `m:ss`.
    @ViewBuilder func longestHoldCard(_ points: [ExerciseHistory.Point]) -> some View {
        let trend = Self.trend(points) { $0.longestHold }
        StatsChartCard("Longest hold") {
            Chart {
                StatsTrendMarks.trend(trend, formatted: { IOSFormat.hold($0) })
                ExerciseHistoryMarks.dayDots(
                    points, label: singleDaysLabel, value: \.longestHold,
                    formatted: { IOSFormat.hold($0) }
                )
            }
            .chartXScale(domain: xDomain(points.map(\.date)))
            .chartXAxis { StatsChartStyle.quietAxis }
            .chartYScale(domain: .automatic(includesZero: true))
            .chartYAxis {
                AxisMarks { value in
                    StatsChartStyle.gridLine.foregroundStyle(CapyTheme.separator)
                    AxisValueLabel {
                        if let displayValue = value.as(Double.self) {
                            Text(verbatim: IOSFormat.hold(displayValue))
                        }
                    }
                }
            }
            .chartLegend(position: .bottom, alignment: .leading, spacing: 8) { dayLegend(hasTrend: !trend.isEmpty) }
            .statsChartMotion()
            .frame(height: chartHeight)
            .accessibilityLabel(Text("Longest hold"))
        }
    }
}

/// The chart marks shared by `ExerciseHistoryView`'s cards and `ExerciseHistoryLoggedMaxChart`.
enum ExerciseHistoryMarks {

    /// The single days of a history chart behind its trend (issue #724): a small, quiet dot per
    /// day that carries a value, no line between them. With `showsRecords`, a day whose
    /// `isRecord` holds gets an accent dot with a small ★ above it.
    @ChartContentBuilder
    static func dayDots(
        _ points: [ExerciseHistory.Point], label: String,
        value: @escaping (ExerciseHistory.Point) -> Double?,
        formatted: @escaping (Double) -> String,
        showsRecords: Bool = false
    ) -> some ChartContent {
        ForEach(points.filter { value($0) != nil }) { point in
            if let y = value(point) {
                if showsRecords && point.isRecord {
                    PointMark(x: .value("Date", point.date, unit: .day), y: .value("Value", y))
                        .symbolSize(StatsChartStyle.referenceMarkerSize)
                        .foregroundStyle(CapyTheme.accent)
                        .annotation(position: .top, spacing: 1) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 8))
                                .foregroundStyle(CapyTheme.accent)
                        }
                        .accessibilityLabel(Text(pointAccessibilityLabel(point)))
                        .accessibilityValue(Text(verbatim: "\(label) \(formatted(y))"))
                } else {
                    PointMark(x: .value("Date", point.date, unit: .day), y: .value("Value", y))
                        .symbolSize(StatsChartStyle.dayDotSize)
                        .foregroundStyle(StatsChartStyle.dayDot)
                        .accessibilityLabel(Text(pointAccessibilityLabel(point)))
                        .accessibilityValue(Text(verbatim: "\(label) \(formatted(y))"))
                }
            }
        }
    }

    /// "12 Jun 2026" — a point mark's accessibility label.
    static func pointAccessibilityLabel(_ point: ExerciseHistory.Point) -> String {
        point.date.formatted(date: .abbreviated, time: .omitted)
    }
}

/// The logged-max card (issue #431, calm style #724): the day's top-set weight over time. In front,
/// its trend (`SmoothedTrend`, about five weeks) with a band for how far the days stray; behind
/// it, each day as a quiet dot; a thin dashed step line of the best weight so far
/// (`bestWeightToDate`) with a small accent dot where a day raised it (`ExerciseHistory.newBests`).
/// Dragging across the chart selects the nearest day (`ExerciseHistory.nearest`) and shows
/// "100 kg × 5 · 12 Jun 2026" above a rule. The selection is this view's own `@State`, so a scrub
/// re-renders only this card. Every mark carries its own style (no style scale).
struct ExerciseHistoryLoggedMaxChart: View {
    let points: [ExerciseHistory.Point]
    let domain: ClosedRange<Date>
    let unit: UnitSystem
    let height: CGFloat

    @State private var selectedDate: Date?

    private var trendLabel: String { String(localized: "Trend") }
    private var singleDaysLabel: String { String(localized: "Single days") }
    private var bestLabel: String { String(localized: "All-time best") }

    var body: some View {
        let fromKg = unit.fromKg
        let selected = selectedDate.flatMap { ExerciseHistory.nearest(to: $0, in: points) }
        let trend = SmoothedTrend.segments(points.compactMap { point in
            point.topWeight.map { SmoothedTrend.Reading(date: point.date, value: fromKg($0)) }
        })
        let allValues = points.compactMap { $0.topWeight.map(fromKg) }
            + trend.joined().flatMap { sample in [sample.low, sample.high] }
        let hasBest = points.count > 1 && points.contains { $0.bestWeightToDate != nil }
        StatsChartCard("Logged max · \(unit.unitLabel)") {
            Chart {
                StatsTrendMarks.trend(trend, formatted: { "\(IOSFormat.weight($0)) \(unit.unitLabel)" })
                ExerciseHistoryMarks.dayDots(
                    points, label: singleDaysLabel, value: { $0.topWeight.map(fromKg) },
                    formatted: { "\(IOSFormat.weight($0)) \(unit.unitLabel)" }
                )
                if hasBest {
                    ForEach(points) { point in
                        if let best = point.bestWeightToDate {
                            LineMark(
                                x: .value("Date", point.date, unit: .day),
                                y: .value("Value", fromKg(best)),
                                series: .value("Run", bestLabel)
                            )
                            .interpolationMethod(.stepEnd)
                            .lineStyle(StatsChartStyle.referenceStroke)
                            .foregroundStyle(StatsChartStyle.referenceColor)
                        }
                    }
                    ForEach(ExerciseHistory.newBests(in: points)) { point in
                        if let best = point.bestWeightToDate {
                            PointMark(x: .value("Date", point.date, unit: .day), y: .value("Value", fromKg(best)))
                                .symbolSize(StatsChartStyle.referenceMarkerSize)
                                .foregroundStyle(CapyTheme.accent)
                        }
                    }
                }
                if let selected, let weight = selected.topWeight {
                    RuleMark(x: .value("Date", selected.date, unit: .day))
                        .foregroundStyle(Color.secondary.opacity(0.4))
                        .annotation(
                            position: .top, alignment: .center,
                            overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
                        ) {
                            Text(verbatim: selectionText(weight: weight, reps: selected.topReps, date: selected.date))
                                .font(.caption2)
                                .foregroundStyle(Color.secondary)
                        }
                }
            }
            .chartXScale(domain: domain)
            .chartXAxis { StatsChartStyle.quietAxis }
            .chartYScale(domain: StatsChartScale.valueDomain(allValues))
            .chartYAxis { StatsChartStyle.quietAxis }
            .chartXSelection(value: $selectedDate)
            .chartLegend(position: .bottom, alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    if !trend.isEmpty { StatsLegendKey(kind: .trend(band: true), label: trendLabel) }
                    if points.contains(where: { $0.topWeight != nil }) {
                        StatsLegendKey(kind: .dayDots, label: singleDaysLabel)
                    }
                    if hasBest { StatsLegendKey(kind: .reference, label: bestLabel) }
                }
            }
            .statsChartMotion()
            .frame(height: height)
            .accessibilityLabel(Text("Logged max"))
        }
    }

    /// "100 kg × 5 · 12 Jun 2026" — the selection rule's annotation (no "× reps" when unknown).
    private func selectionText(weight: Double, reps: Int?, date: Date) -> String {
        let weightText = "\(IOSFormat.weight(weight, unit: unit)) \(unit.unitLabel)"
        let lift = reps.map { $0 > 0 ? "\(weightText) × \($0)" : weightText } ?? weightText
        return "\(lift) · \(date.formatted(date: .abbreviated, time: .omitted))"
    }
}
