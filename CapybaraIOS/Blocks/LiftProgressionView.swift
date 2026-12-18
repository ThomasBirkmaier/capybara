import SwiftUI
import Charts
import CapybaraTraining

/// The Exercise segment of the Statistics screen (issue #416): one chart card per axis the
/// selected exercise supports (`LiftOption.charts`), each plotting that day's planned top set
/// against what was actually logged, over the whole block: a dashed "Planned" line vs. a solid
/// "Logged" one, a point mark on every session that carries a
/// value so isolated sessions stay visible, and a real gap — never a bridged line — wherever
/// neither side has one.
///
/// The x-axis is the exercise's own session index (`LiftPoint.index`), not the calendar date —
/// only the days this exercise actually appears on are plotted, so unrelated rest days don't
/// stretch the axis — grouped into cycles via labelled axis marks (`cycleAxis`), with a dashed
/// "Today" rule (`LiftProgression.todayMarker`) separating past sessions from upcoming ones. Every
/// chart also carries a VoiceOver summary (`LiftProgression.comparison`) since there is no visible
/// textual read-out (issue #416 explicitly drops one — the chart itself is the read-out).
///
/// Per-chart builders (`estimatedOneRMCard`/`rpeCard`/`weightCard`/`repsCard`/`durationCard`) live
/// in `LiftProgressionView+Charts.swift`; this file holds the shared chrome and the one `series`
/// builder every chart draws its lines through.
struct LiftProgressionView: View {
    let option: LiftProgression.LiftOption
    let points: [LiftProgression.LiftPoint]
    var prefs = WeightUnitPreference()
    /// Restricts the cards to these charts (in this order) — the e1RM segment shows only
    /// `.estimatedOneRM` per main lift (issue #504). nil = every chart `option.charts` lists.
    var onlyCharts: [LiftProgression.Chart]?

    @ScaledMetric(relativeTo: .body) var chartHeight: CGFloat = 220

    var body: some View {
        ForEach(onlyCharts ?? option.charts, id: \.self) { chart in
            card(for: chart)
        }
    }

    @ViewBuilder private func card(for chart: LiftProgression.Chart) -> some View {
        switch chart {
        case .estimatedOneRM: estimatedOneRMCard
        case .rpe: rpeCard
        case .weight: weightCard
        case .addedWeight: addedWeightCard
        case .reps: repsCard
        case .duration: durationCard
        }
    }

    // MARK: - Series labels (legend keys — must match the marks' style values)

    var plannedLabel: String { String(localized: "Planned") }
    var loggedLabel: String { String(localized: "Logged") }
    var workingLabel: String { String(localized: "Working 1RM") }
    var firstWorkingSetLabel: String { String(localized: "First working set") }
    var lastSetLabel: String { String(localized: "Last set") }

    // MARK: - Series colors (#957): the plan quiet and grey, what was done in strength's color

    var plannedColor: Color { StatsChartStyle.plannedColor }
    var doneColor: Color { CapyTheme.strength }
    /// A second done line beside the first (the last set's RPE): strength's color, lighter.
    var secondDoneColor: Color { CapyTheme.strength.opacity(0.45) }

    // MARK: - Shared chart pieces

    /// One series: a line per contiguous run (`series:` keeps runs apart, the shared
    /// `foregroundStyle(by:)` value merges them into one legend entry) plus a point mark — with a
    /// ★ annotation and provenance hint when `isRecord` holds — on every point that carries a
    /// value. `dashed` draws the app-wide convention (issues #257/#413): planned = dashed, logged
    /// = solid. `formatted` renders the point's own accessibility value string.
    @ChartContentBuilder
    func series(
        _ runs: [[LiftProgression.LiftPoint]], label: String, dashed: Bool,
        value: @escaping (LiftProgression.LiftPoint) -> Double?,
        formatted: @escaping (Double) -> String,
        isRecord: @escaping (LiftProgression.LiftPoint) -> Bool = { _ in false }
    ) -> some ChartContent {
        ForEach(Array(runs.enumerated()), id: \.offset) { runIndex, run in
            ForEach(run) { point in
                if let y = value(point) {
                    if dashed {
                        LineMark(
                            x: .value("Session", point.index), y: .value("Value", y),
                            series: .value("Run", "\(label) \(runIndex)")
                        )
                        .lineStyle(StatsChartStyle.plannedStroke)
                    } else {
                        LineMark(
                            x: .value("Session", point.index), y: .value("Value", y),
                            series: .value("Run", "\(label) \(runIndex)")
                        )
                        .lineStyle(StatsChartStyle.doneStroke)
                    }
                    if isRecord(point) {
                        PointMark(x: .value("Session", point.index), y: .value("Value", y))
                            .symbolSize(dashed ? 16 : 24)
                            .annotation(position: .top) {
                                Image(systemName: "star.fill")
                                    .font(.caption2)
                                    .foregroundStyle(CapyTheme.strength)
                            }
                            .accessibilityLabel(Text(pointAccessibilityLabel(point)))
                            .accessibilityValue(Text(verbatim: "\(label) \(formatted(y))"))
                    } else {
                        PointMark(x: .value("Session", point.index), y: .value("Value", y))
                            .symbolSize(dashed ? 16 : 24)
                            .accessibilityLabel(Text(pointAccessibilityLabel(point)))
                            .accessibilityValue(Text(verbatim: "\(label) \(formatted(y))"))
                    }
                }
            }
        }
        .foregroundStyle(by: .value("Series", label))
    }

    /// The latest logged value as a dot (issue #527). It stays still: motion only answers an
    /// action (design language §8). The mark itself is invisible; its overlay annotation draws it.
    @ChartContentBuilder
    func latestDot(
        _ runs: [[LiftProgression.LiftPoint]], value: @escaping (LiftProgression.LiftPoint) -> Double?
    ) -> some ChartContent {
        if let point = runs.last?.last(where: { value($0) != nil }), let y = value(point) {
            PointMark(x: .value("Session", point.index), y: .value("Value", y))
                .symbolSize(0)
                .annotation(position: .overlay) {
                    Circle()
                        .fill(CapyTheme.ink)
                        .frame(width: 7, height: 7)
                }
                .accessibilityHidden(true)
        }
    }

    /// One line of a block chart as the readout (issue #865) reads it.
    struct ReadoutSeries {
        var label: String
        var color: Color
        var value: (LiftProgression.LiftPoint) -> Double?
        var format: (Double) -> String
    }

    /// The readout at the session nearest the finger that carries a value on any of `series`:
    /// "Week 2 · 12 Jun 2026" and each line's value there.
    func readout(at x: Double, _ series: [ReadoutSeries]) -> ChartReadoutContent<Double>? {
        let carrying = points.filter { point in series.contains { $0.value(point) != nil } }
        guard let index = ChartReadout.nearestIndex(to: x, in: carrying.map { Double($0.index) }) else {
            return nil
        }
        let point = carrying[index]
        let rows = series.compactMap { line in
            line.value(point).map { ChartReadoutRow(line.label, line.format($0), color: line.color, y: $0) }
        }
        let cycle = point.cycleName.isEmpty
            ? String(localized: "Week \(point.cycleNumber)")
            : point.cycleName
        return ChartReadoutContent(
            x: Double(point.index), title: "\(cycle) · \(ReadoutText.day(point.date))", rows: rows
        )
    }

    /// "Week 2, 12 Jun 2026" — a point mark's accessibility label: its week (named, or
    /// "Week N" when unnamed) plus its date.
    func pointAccessibilityLabel(_ point: LiftProgression.LiftPoint) -> String {
        let cycle = point.cycleName.isEmpty
            ? String(localized: "Week \(point.cycleNumber)")
            : point.cycleName
        let date = point.date.formatted(date: .abbreviated, time: .omitted)
        return "\(cycle), \(date)"
    }

    /// A dashed vertical rule at `LiftProgression.todayMarker`, when one exists, separating past
    /// sessions from upcoming ones — the same reading a calendar date-axis would give for free,
    /// reconstructed here since the x-axis is a session index rather than a date. `overflowResolution`
    /// pulls the "Today" label back inside the plot area at accessibility text sizes, which puts it
    /// directly on top of the rule it annotates; the opaque backdrop (the card's own `surface`
    /// fill, matching `StatsChartCard`'s rim surface in both color schemes) keeps the dashed line
    /// from visibly running through the word.
    @ChartContentBuilder
    var todayMark: some ChartContent {
        if let marker = LiftProgression.todayMarker(in: points) {
            RuleMark(x: .value("Today", marker))
                .foregroundStyle(CapyTheme.muted)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                .annotation(
                    position: .top, alignment: .center,
                    overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
                ) {
                    Text("Today")
                        .font(.capyMicro)
                        .foregroundStyle(CapyTheme.muted)
                        .padding(.horizontal, 3)
                        .background(CapyTheme.surface)
                }
        }
    }

    /// Every chart shares this x-domain — `points.count` sessions with half a step of air on
    /// each side.
    var xDomain: ClosedRange<Double> {
        -0.5...(Double(points.count) - 0.5)
    }

    /// The first point's index of each distinct cycle, in `points` order — the x-axis mark
    /// positions/labels `cycleAxis` draws.
    private var cycleMarks: [(index: Int, label: String)] {
        var seen: Set<UUID?> = []
        var marks: [(index: Int, label: String)] = []
        for point in points where !seen.contains(point.cycleID) {
            seen.insert(point.cycleID)
            let label = point.cycleName.isEmpty
                ? String(localized: "Week \(point.cycleNumber)")
                : point.cycleName
            marks.append((point.index, label))
        }
        return marks
    }

    /// One labelled axis mark + gridline per cycle, at that cycle's first session — every chart's
    /// `.chartXAxis`.
    @AxisContentBuilder
    var cycleAxis: some AxisContent {
        let marks = cycleMarks
        AxisMarks(values: marks.map(\.index)) { value in
            StatsChartStyle.gridLine.foregroundStyle(CapyTheme.separator)
            if let index = value.as(Int.self), let match = marks.first(where: { $0.index == index }) {
                AxisValueLabel { Text(match.label) }
                    .font(StatsChartStyle.axisFont)
                    .foregroundStyle(CapyTheme.muted)
            }
        }
    }

    /// Y-domain anchored to the RPE table's 6…10 band, widened when outlier data undercuts it —
    /// over a flat value array.
    func rpeDomain(_ values: [Double]) -> ClosedRange<Double> {
        guard let low = values.min(), let high = values.max() else {
            return RPETable.minRPE...RPETable.maxRPE
        }
        return max(0, floor(min(low, RPETable.minRPE) - 0.5))...max(high, RPETable.maxRPE)
    }

    /// A y-domain that never collapses to zero width — see `StatsChartScale.valueDomain`.
    func valueDomain(_ values: [Double]) -> ClosedRange<Double> {
        StatsChartScale.valueDomain(values)
    }

    /// One dot + label pair for a custom `.chartLegend(content:)` — `estimatedOneRMCard` builds its
    /// own legend, rather than relying on `.chartForegroundStyleScale`'s default one, so it can omit
    /// the "Working 1RM" entry for an accessory with nothing to show there while keeping the style
    /// scale's own domain fixed (see that card's doc comment for why the domain must not change).
    func legendEntry(color: Color, label: String) -> some View {
        StatsLegendEntry(color: color, label: label)
    }

    func chartCard(
        _ title: LocalizedStringKey, unit: String? = nil, @ViewBuilder content: () -> some View
    ) -> some View {
        StatsChartCard(title, unit: unit, content: content)
    }

    func emptyNote(_ text: LocalizedStringKey) -> some View {
        StatsEmptyNote(text)
    }

    /// "3 above plan, 5 on plan, 1 below plan" — a chart's VoiceOver value, from
    /// `LiftProgression.comparison`'s counts.
    func comparisonSummary(_ comparison: LiftProgression.Comparison) -> String {
        String(localized:
            "\(comparison.above) above plan, \(comparison.onPlan) on plan, \(comparison.below) below plan"
        )
    }
}
