import SwiftUI
import Charts
import CapybaraTraining

/// The five per-axis chart cards `LiftProgressionView` composes from `LiftOption.charts` — split
/// out of the main file to keep it to the shared chrome (issue #416).
extension LiftProgressionView {

    // MARK: - Estimated 1RM

    /// Leads a loaded-reps exercise's cards: the estimated 1RM implied by each completed day's
    /// best-rated set (`LiftProgression.estimatedOneRM`) against the working 1RM the day's plan
    /// was built from (`workingOneRM`, present on every point — planned or logged). A ★ marks a
    /// point where `isRecord` holds — the same `OneRepMax.newRecord` test the in-session
    /// celebration uses, so a star here usually agrees with a celebration the athlete saw live;
    /// the one known gap is two training sessions logged on the same calendar day (see
    /// `LiftProgression.recordBaseline`'s doc comment).
    /// The legend is custom-drawn (`legendEntry`, see `LiftProgressionView.swift`) rather than via
    /// `.chartForegroundStyleScale`'s default legend, so it can list "Working 1RM" only when
    /// `workingRuns` is non-empty — an accessory with no resolved working 1RM never advertises a
    /// series it doesn't draw — while `.chartForegroundStyleScale`'s own domain stays the fixed
    /// `[workingLabel, loggedLabel]` pair always: a domain that shrinks/grows as the selected
    /// exercise changes traps in Swift Charts (`ConcreteScale+Discrete.swift:96: Fatal error:
    /// Unexpectedly found nil while unwrapping an Optional value`) once a previously-styled mark's
    /// value falls outside it. "Logged" is always shown. The y-domain runs through `valueDomain`
    /// rather than `.automatic(includesZero: false)`, which collapses to zero width (no axis
    /// labels, or an inverted axis) when every plotted value is equal — e.g. a constant working
    /// 1RM with nothing logged yet.
    @ViewBuilder var estimatedOneRMCard: some View {
        let fromKg = prefs.unit.fromKg
        let workingRuns = LiftProgression.runs(of: points) { $0.workingOneRM != nil }
        let loggedRuns = LiftProgression.runs(of: points) { $0.estimatedOneRM != nil }
        let hasRecord = points.contains(where: \.isRecord)
        chartCard("Estimated 1RM · \(prefs.unit.unitLabel)") {
            if workingRuns.isEmpty && loggedRuns.isEmpty {
                emptyNote("Nothing planned or logged for this exercise yet.")
            } else {
                let comparison = LiftProgression.comparison(
                    of: points,
                    planned: { $0.workingOneRM.map { fromKg($0)...fromKg($0) } },
                    actual: { $0.estimatedOneRM.map(fromKg) }
                )
                let allValues = points.compactMap { $0.workingOneRM.map(fromKg) }
                    + points.compactMap { $0.estimatedOneRM.map(fromKg) }
                Chart {
                    todayMark
                    series(
                        workingRuns, label: workingLabel, dashed: true,
                        value: { $0.workingOneRM.map(fromKg) },
                        formatted: { "\(IOSFormat.weight($0)) \(prefs.unit.unitLabel)" }
                    )
                    series(
                        loggedRuns, label: loggedLabel, dashed: false,
                        value: { $0.estimatedOneRM.map(fromKg) },
                        formatted: { "\(IOSFormat.weight($0)) \(prefs.unit.unitLabel)" },
                        isRecord: { $0.isRecord }
                    )
                    latestDot(loggedRuns) { $0.estimatedOneRM.map(fromKg) }
                }
                .chartForegroundStyleScale([workingLabel: .secondary, loggedLabel: CapyTheme.accent])
                .chartXScale(domain: xDomain)
                .chartXAxis { cycleAxis }
                .chartYScale(domain: valueDomain(allValues))
                .chartYAxis { StatsChartStyle.quietAxis }
                .chartReadout(Double.self) { x in
                    readout(at: x, [
                        ReadoutSeries(
                            label: workingLabel, color: .secondary,
                            value: { $0.workingOneRM.map(fromKg) }, format: weightText
                        ),
                        ReadoutSeries(
                            label: loggedLabel, color: CapyTheme.accent,
                            value: { $0.estimatedOneRM.map(fromKg) }, format: weightText
                        )
                    ])
                }
                .chartLegend(position: .bottom, alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        if !workingRuns.isEmpty {
                            legendEntry(color: Color.secondary, label: workingLabel)
                        }
                        legendEntry(color: CapyTheme.accent, label: loggedLabel)
                    }
                }
                .statsChartMotion()
                .frame(height: chartHeight)
                .accessibilityLabel(Text("Estimated 1RM"))
                .accessibilityValue(Text(verbatim: comparisonSummary(comparison)))
                if hasRecord {
                    Text("★ A new estimated max — the same test as the in-session celebration.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    /// "102.5 kg" — a weight in the readout.
    func weightText(_ value: Double) -> String {
        "\(IOSFormat.weight(value)) \(prefs.unit.unitLabel)"
    }

    // MARK: - RPE

    /// The day's RPE as two logged lines (issue #504): the **first working set** (the first set at
    /// the top weight — the day's form, comparable week over week) and the **last set** (the
    /// fatigue at the end), against the planned RPE of the planned top set. Every axis carries
    /// this chart. The VoiceOver summary compares the first working set with the plan, the pair
    /// that means the same thing. The style scale's domain is the fixed three-label set (see
    /// `estimatedOneRMCard` for why it must never change with the data).
    @ViewBuilder var rpeCard: some View {
        let plannedRuns = LiftProgression.runs(of: points) { $0.plannedRPE != nil }
        let firstRuns = LiftProgression.runs(of: points) { $0.firstWorkingSetRPE != nil }
        let lastRuns = LiftProgression.runs(of: points) { $0.lastSetRPE != nil }
        chartCard("RPE") {
            if plannedRuns.isEmpty && firstRuns.isEmpty && lastRuns.isEmpty {
                emptyNote("No RPE planned or logged for this exercise yet.")
            } else {
                let allValues = points.compactMap(\.plannedRPE)
                    + points.compactMap(\.firstWorkingSetRPE) + points.compactMap(\.lastSetRPE)
                let comparison = LiftProgression.comparison(
                    of: points,
                    planned: { $0.plannedRPE.map { $0...$0 } },
                    actual: \.firstWorkingSetRPE
                )
                Chart {
                    todayMark
                    series(
                        plannedRuns, label: plannedLabel, dashed: true,
                        value: \.plannedRPE, formatted: { IOSFormat.rpe($0) }
                    )
                    series(
                        firstRuns, label: firstWorkingSetLabel, dashed: false,
                        value: \.firstWorkingSetRPE, formatted: { IOSFormat.rpe($0) }
                    )
                    series(
                        lastRuns, label: lastSetLabel, dashed: false,
                        value: \.lastSetRPE, formatted: { IOSFormat.rpe($0) }
                    )
                }
                .chartForegroundStyleScale([
                    plannedLabel: .secondary, firstWorkingSetLabel: CapyTheme.accent,
                    lastSetLabel: CapyTheme.accentAlt
                ])
                .chartXScale(domain: xDomain)
                .chartXAxis { cycleAxis }
                .chartYScale(domain: rpeDomain(allValues))
                .chartYAxis { StatsChartStyle.quietAxis }
                .chartReadout(Double.self) { x in
                    readout(at: x, [
                        ReadoutSeries(
                            label: plannedLabel, color: .secondary, value: \.plannedRPE, format: { IOSFormat.rpe($0) }
                        ),
                        ReadoutSeries(
                            label: firstWorkingSetLabel, color: CapyTheme.accent,
                            value: \.firstWorkingSetRPE, format: { IOSFormat.rpe($0) }
                        ),
                        ReadoutSeries(
                            label: lastSetLabel, color: CapyTheme.accentAlt,
                            value: \.lastSetRPE, format: { IOSFormat.rpe($0) }
                        )
                    ])
                }
                .chartLegend(position: .bottom, alignment: .leading, spacing: 8)
                .statsChartMotion()
                .frame(height: chartHeight)
                .accessibilityLabel(Text("RPE"))
                .accessibilityValue(Text(verbatim: comparisonSummary(comparison)))
                Text("First working set: the first set at the day's top weight.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Weight

    /// The day's top-set weight, planned vs. logged, for a loaded-reps exercise. A planned band
    /// (min…max, `WeightSuggestion.range`'s `defaultBandPercent` — ±2.5 % around the midpoint)
    /// draws behind the dashed midpoint line whenever a working 1RM resolved that day; an
    /// accessory's manual-only plan draws just the dashed line. The y-domain runs through
    /// `valueDomain` rather than `.automatic(includesZero: false)`, which collapses to zero width
    /// when every plotted value is equal — e.g. an accessory planned and logged at one constant
    /// weight.
    @ViewBuilder var weightCard: some View {
        weightChartCard(
            title: "Top set weight · \(prefs.unit.unitLabel)", accessibilityTitle: "Top set weight",
            isAddedWeight: false
        )
    }

    /// The day's top-set ADDED weight for a bodyweight + weight exercise (issue #430): the same
    /// chart as `weightCard` minus the planned band (no 1RM range), values signed "+N", and drawn
    /// even when every point is bodyweight-only so the zero baseline shows.
    @ViewBuilder var addedWeightCard: some View {
        weightChartCard(
            title: "Top set added weight · \(prefs.unit.unitLabel)",
            accessibilityTitle: "Top set added weight", isAddedWeight: true
        )
    }

    /// Shared body of `weightCard`/`addedWeightCard`; `isAddedWeight` only changes the value
    /// formatter ("+10 kg") — an added-weight point never carries a planned band, so the band
    /// marks simply don't draw.
    @ViewBuilder
    private func weightChartCard(
        title: LocalizedStringKey, accessibilityTitle: LocalizedStringKey, isAddedWeight: Bool
    ) -> some View {
        let fromKg = prefs.unit.fromKg
        let sign = isAddedWeight ? "+" : ""
        let plannedRuns = LiftProgression.runs(of: points) { $0.plannedWeight != nil }
        let loggedRuns = LiftProgression.runs(of: points) { $0.actualWeight != nil }
        chartCard(title) {
            if plannedRuns.isEmpty && loggedRuns.isEmpty {
                emptyNote("Nothing planned or logged for this exercise yet.")
            } else {
                let comparison = LiftProgression.comparison(
                    of: points,
                    planned: { point in
                        if let min = point.plannedWeightMin, let max = point.plannedWeightMax {
                            return fromKg(min)...fromKg(max)
                        }
                        return point.plannedWeight.map { fromKg($0)...fromKg($0) }
                    },
                    actual: { $0.actualWeight.map(fromKg) }
                )
                let allValues = points.compactMap { $0.plannedWeight.map(fromKg) }
                    + points.compactMap { $0.plannedWeightMin.map(fromKg) }
                    + points.compactMap { $0.plannedWeightMax.map(fromKg) }
                    + points.compactMap { $0.actualWeight.map(fromKg) }
                Chart {
                    todayMark
                    plannedBand(plannedRuns, fromKg: fromKg)
                    series(
                        plannedRuns, label: plannedLabel, dashed: true,
                        value: { $0.plannedWeight.map(fromKg) }, formatted: { "\(sign)\(weightText($0))" }
                    )
                    series(
                        loggedRuns, label: loggedLabel, dashed: false,
                        value: { $0.actualWeight.map(fromKg) }, formatted: { "\(sign)\(weightText($0))" }
                    )
                }
                .chartForegroundStyleScale([plannedLabel: .secondary, loggedLabel: CapyTheme.accent])
                .chartXScale(domain: xDomain)
                .chartXAxis { cycleAxis }
                .chartYScale(domain: valueDomain(allValues))
                .chartYAxis { StatsChartStyle.quietAxis }
                .chartReadout(Double.self) { x in weightReadout(at: x, sign: sign) }
                .chartLegend(position: .bottom, alignment: .leading, spacing: 8)
                .statsChartMotion()
                .frame(height: chartHeight)
                .accessibilityLabel(Text(accessibilityTitle))
                .accessibilityValue(Text(verbatim: comparisonSummary(comparison)))
            }
        }
    }

    /// The weight charts' readout (issue #865): planned and logged top set at the session.
    private func weightReadout(at x: Double, sign: String) -> ChartReadoutContent<Double>? {
        let fromKg = prefs.unit.fromKg
        let format: (Double) -> String = { "\(sign)\(weightText($0))" }
        return readout(at: x, [
            ReadoutSeries(
                label: plannedLabel, color: .secondary, value: { $0.plannedWeight.map(fromKg) }, format: format
            ),
            ReadoutSeries(
                label: loggedLabel, color: CapyTheme.accent, value: { $0.actualWeight.map(fromKg) }, format: format
            )
        ])
    }

    /// The shaded 1RM-derived planned range behind the weight chart, one area series per run.
    @ChartContentBuilder
    private func plannedBand(
        _ runs: [[LiftProgression.LiftPoint]], fromKg: @escaping (Double) -> Double
    ) -> some ChartContent {
        ForEach(Array(runs.enumerated()), id: \.offset) { runIndex, run in
            ForEach(run) { point in
                if let min = point.plannedWeightMin, let max = point.plannedWeightMax {
                    AreaMark(
                        x: .value("Session", point.index),
                        yStart: .value("Min", fromKg(min)),
                        yEnd: .value("Max", fromKg(max)),
                        series: .value("Band", "band \(runIndex)")
                    )
                    .foregroundStyle(StatsChartStyle.corridorFill)
                }
            }
        }
    }

    // MARK: - Reps

    /// The day's top-set rep count, planned vs. logged, for a reps-targeted exercise. Tick marks
    /// are placed on whole reps only, at an explicit step (see the `step`/`upper` computation
    /// below) rather than `.automatic` positions — a low rep range (e.g. every top set at 1 rep)
    /// otherwise lands `.automatic` ticks on fractional reps, which then truncate to duplicate
    /// integer labels ("0, 0, 0, 1").
    @ViewBuilder var repsCard: some View {
        let plannedRuns = LiftProgression.runs(of: points) { $0.plannedReps != nil }
        let loggedRuns = LiftProgression.runs(of: points) { $0.actualReps != nil }
        chartCard("Top set reps") {
            if plannedRuns.isEmpty && loggedRuns.isEmpty {
                emptyNote("Nothing planned or logged for this exercise yet.")
            } else {
                let comparison = LiftProgression.comparison(
                    of: points,
                    planned: { $0.plannedReps.map { Double($0)...Double($0) } },
                    actual: { $0.actualReps.map(Double.init) }
                )
                // `step` keeps roughly five ticks across the plotted range; `upper` — the plotted
                // maximum rounded up to a multiple of `step`, at least 1 — both places the marks
                // and bounds `.chartYScale` so the domain matches them exactly.
                let maxReps = (points.compactMap(\.plannedReps) + points.compactMap(\.actualReps)).max() ?? 0
                let step = max(1, Int(ceil(Double(maxReps) / 5)))
                let upper = max(1, Int(ceil(Double(maxReps) / Double(step))) * step)
                Chart {
                    todayMark
                    series(
                        plannedRuns, label: plannedLabel, dashed: true,
                        value: { $0.plannedReps.map(Double.init) }, formatted: { "\(Int($0))" }
                    )
                    series(
                        loggedRuns, label: loggedLabel, dashed: false,
                        value: { $0.actualReps.map(Double.init) }, formatted: { "\(Int($0))" }
                    )
                }
                .chartForegroundStyleScale([plannedLabel: .secondary, loggedLabel: CapyTheme.accent])
                .chartXScale(domain: xDomain)
                .chartXAxis { cycleAxis }
                .chartYScale(domain: 0...Double(upper))
                .chartYAxis {
                    AxisMarks(values: Array(stride(from: 0.0, through: Double(upper), by: Double(step)))) { value in
                        StatsChartStyle.gridLine.foregroundStyle(CapyTheme.separator)
                        AxisValueLabel {
                            if let displayValue = value.as(Double.self) {
                                Text("\(Int(displayValue))")
                            }
                        }
                    }
                }
                .chartReadout(Double.self) { x in
                    readout(at: x, [
                        ReadoutSeries(
                            label: plannedLabel, color: .secondary,
                            value: { $0.plannedReps.map(Double.init) }, format: { "\(Int($0))" }
                        ),
                        ReadoutSeries(
                            label: loggedLabel, color: CapyTheme.accent,
                            value: { $0.actualReps.map(Double.init) }, format: { "\(Int($0))" }
                        )
                    ])
                }
                .chartLegend(position: .bottom, alignment: .leading, spacing: 8)
                .statsChartMotion()
                .frame(height: chartHeight)
                .accessibilityLabel(Text("Top set reps"))
                .accessibilityValue(Text(verbatim: comparisonSummary(comparison)))
            }
        }
    }

    // MARK: - Duration

    /// The day's top-set hold duration, planned vs. logged, for a `.time`-targeted exercise.
    @ViewBuilder var durationCard: some View {
        let plannedRuns = LiftProgression.runs(of: points) { $0.plannedDuration != nil }
        let loggedRuns = LiftProgression.runs(of: points) { $0.actualDuration != nil }
        chartCard("Hold duration") {
            if plannedRuns.isEmpty && loggedRuns.isEmpty {
                emptyNote("Nothing planned or logged for this exercise yet.")
            } else {
                let comparison = LiftProgression.comparison(
                    of: points,
                    planned: { $0.plannedDuration.map { $0...$0 } },
                    actual: \.actualDuration
                )
                Chart {
                    todayMark
                    series(
                        plannedRuns, label: plannedLabel, dashed: true,
                        value: \.plannedDuration, formatted: { IOSFormat.hold($0) }
                    )
                    series(
                        loggedRuns, label: loggedLabel, dashed: false,
                        value: \.actualDuration, formatted: { IOSFormat.hold($0) }
                    )
                }
                .chartForegroundStyleScale([plannedLabel: .secondary, loggedLabel: CapyTheme.accent])
                .chartXScale(domain: xDomain)
                .chartXAxis { cycleAxis }
                .chartYScale(domain: .automatic(includesZero: true))
                .chartYAxis {
                    AxisMarks { value in
                        StatsChartStyle.gridLine.foregroundStyle(CapyTheme.separator)
                        AxisValueLabel {
                            if let displayValue = value.as(Double.self) {
                                Text(IOSFormat.hold(displayValue))
                            }
                        }
                    }
                }
                .chartReadout(Double.self) { x in
                    readout(at: x, [
                        ReadoutSeries(
                            label: plannedLabel, color: .secondary,
                            value: \.plannedDuration, format: { IOSFormat.hold($0) }
                        ),
                        ReadoutSeries(
                            label: loggedLabel, color: CapyTheme.accent,
                            value: \.actualDuration, format: { IOSFormat.hold($0) }
                        )
                    ])
                }
                .chartLegend(position: .bottom, alignment: .leading, spacing: 8)
                .statsChartMotion()
                .frame(height: chartHeight)
                .accessibilityLabel(Text("Hold duration"))
                .accessibilityValue(Text(verbatim: comparisonSummary(comparison)))
            }
        }
    }
}
