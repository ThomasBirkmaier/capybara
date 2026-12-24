import SwiftUI
import SwiftData
import Charts
import CapybaraTraining

/// One main lift on the Progress tab (issue #520), its one page wherever it is opened from
/// (issue #978: the top card, "Where you stand" and "Exercises"): its light on top (the
/// running 1RM estimate now against six weeks ago, issue #745), then the all-time history
/// (`ExerciseHistoryView`: logged max, estimated 1RM with the tracked working 1RM as a dashed step
/// line, entered and adopted values marked apart), the RPE of the first working set at the
/// weight trained most often (`ExerciseHistory.firstSetRPESeries`): when the same weight feels
/// easier, you're getting stronger even before the estimate moves; and below them the lift's 1RM
/// entries (`OneRepMaxEntriesSection`) and its variations' factor offers (issue #735).
struct ProgressLiftScreen: View {
    let exerciseID: UUID
    /// Issue #1011: opens the lift's editor; nil shows no pencil.
    var onEdit: (() -> Void)?

    @Query private var blocks: [TrainingBlock]
    @Query private var profiles: [AthleteProfile]
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var allClusters: [ExerciseCategory]
    @Query private var allPhysiology: [StrengthSnapshot]
    var prefs = WeightUnitPreference()
    private var storeChanges = StoreChanges.shared
    /// Bumped by a "Not now" on a factor offer, so the due offers are read again.
    @State private var factorDeclines = 0
    /// Issue #734: the athlete's load curves, learned once per store change.
    @State private var curveMemo = LoadCurveMemo()

    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 200

    @State private var trend: ProgressTrend.LiftTrend?
    @State private var rpeSeries: ExerciseHistory.FirstSetRPESeries?

    private var exercise: Exercise? { allMetrics.first { $0.id == exerciseID } }

    var body: some View {
        // A pushed screen can outlive its model by one render (same guard as ExerciseHistoryScreen).
        if let exercise, !exercise.isDeleted, exercise.kind != .mainLift {
            // Issue #1011: the editor made it another kind; its 1RM entries no longer apply.
            ExerciseHistoryScreen(exercise: exercise, onEdit: onEdit)
        } else if let exercise, !exercise.isDeleted {
            ScrollView {
                VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                    // The lift's light leads the header card of its history (#957).
                    ExerciseHistoryView(exercise: exercise, headline: headline(exercise))
                    firstSetRPECard
                    OneRepMaxEntriesSection(exercise: exercise)
                        .padding(.top, CapyTheme.sectionGap - CapyTheme.cardGap)
                    factorSection(exercise)
                }
                .padding(.horizontal, CapyTheme.screenMargin)
                .padding(.vertical, CapyTheme.space16)
            }
            .background(CapyTheme.background)
            .navigationTitle(exercise.name)
            .navigationBarTitleDisplayMode(.inline)
            .exerciseEditButton(onEdit)
            // Issue #978: an entry added, corrected or deleted below moves the light too, and so
            // does a changed weight step (as on the Progress tab).
            .task(id: [Double(storeChanges.generation), prefs.effectiveStepKg, prefs.oneRMIncrementKg]) {
                refresh(exercise)
            }
        } else {
            Color.clear
        }
    }

    private func refresh(_ exercise: Exercise) {
        // Issue #714: the lift's own profile, a coached athlete's when the tab shows theirs.
        let profile = exercise.profile ?? profiles.ownProfile
        let snapshots = allPhysiology.filter { $0.profile?.id == profile?.id }
        // Issue #734: the athlete's load curves, learned once per store change for the trend and
        // the factor offers alike.
        let curves = curveMemo.curves(for: profile, token: storeChanges.generation)
        trend = ProgressTrend.liftTrends(
            lifts: [exercise], blocks: blocks.filter { $0.profile?.id == profile?.id },
            allMetrics: allMetrics, snapshots: snapshots,
            increment: prefs.effectiveStepKg, oneRMIncrement: prefs.oneRMIncrementKg, curves: curves
        ).first
        rpeSeries = ExerciseHistory.firstSetRPESeries(ExerciseHistory.points(
            for: exercise, allMetrics: allMetrics, snapshots: snapshots,
            increment: prefs.effectiveStepKg, oneRMIncrement: prefs.oneRMIncrementKg, curves: curves
        ))
    }

    /// The six-week light as the headline of the lift's history, else (a lift never trained,
    /// issue #978) its working 1RM.
    private func headline(_ exercise: Exercise) -> ExerciseHistoryHeadline {
        if let trend, trend.trend.latest != nil || trend.trend.sampleCount > 0 {
            return headline(trend.trend)
        }
        let snapshot = PhysiologyResolver.snapshot(
            for: Date(), in: allPhysiology.filter { $0.profile?.id == (exercise.profile ?? profiles.ownProfile)?.id }
        )
        let working = OneRepMax.effective(for: exercise, allMetrics: allMetrics, snapshot: snapshot)
        return ExerciseHistoryHeadline(
            period: String(localized: "Last 6 weeks"),
            value: working.map { ProgressText.weightValue($0, unit: prefs.unit) } ?? "",
            unit: prefs.unit.unitLabel,
            caption: working == nil ? String(localized: "No 1RM yet") : String(localized: "Working 1RM"),
            tag: String(localized: "No estimate"),
            tagTint: nil
        )
    }

    /// The six-week light as the headline of the lift's history: the running estimate now as
    /// the screen's number, its direction as the tag.
    private func headline(_ trend: ProgressTrend.Trend) -> ExerciseHistoryHeadline {
        ExerciseHistoryHeadline(
            period: String(localized: "Last 6 weeks"),
            value: trend.latest.map { ProgressText.weightValue($0.value, unit: prefs.unit) } ?? "",
            unit: prefs.unit.unitLabel,
            caption: String(localized: "e1RM · running estimate · \(trend.sampleCount) measured days"),
            tag: ProgressText.direction(trend),
            tagTint: ProgressText.tint(trend.direction)
        )
    }

    // MARK: - Variation factors

    /// Issue #735, moved here from the 1-rep max list (#978): the variations of this lift whose own
    /// sets clearly disagree with their factor, each with the offer to use the learned one. Without
    /// one, nothing.
    @ViewBuilder private func factorSection(_ lift: Exercise) -> some View {
        let profile = lift.profile ?? profiles.ownProfile
        let library = ExerciseLibrary.exercises(for: profile, allMetrics: allMetrics, allClusters: allClusters)
        let due = dueFactors(of: lift, library: library, profile: profile)
        if !due.isEmpty {
            VStack(alignment: .leading, spacing: CapyTheme.sectionTitleGap) {
                CapySectionHeader(title: String(localized: "Variation factors"))
                CapyRowGroup {
                    ForEach(Array(due.enumerated()), id: \.element.id) { index, factor in
                        if index > 0 { CapyRowDivider() }
                        if let variation = library.first(where: { $0.id == factor.id }) {
                            VariationFactorLine(
                                variation: variation, factor: factor, baseName: lift.name,
                                onDeclined: { factorDeclines += 1 }
                            )
                            .capyGroupRow()
                        }
                    }
                }
            }
            .padding(.top, CapyTheme.sectionGap - CapyTheme.cardGap)
        }
    }

    /// The variations of `lift` with an offer to show (`VariationFactorDeclines.offer`), by name.
    private func dueFactors(
        of lift: Exercise, library: [Exercise], profile: AthleteProfile?
    ) -> [FactorEstimate.VariationFactor] {
        _ = factorDeclines
        // Only this lift and its own variations: the others' factors would be learned and dropped.
        let own = library.filter { $0.id == lift.id || $0.oneRMBaseExerciseId == lift.id }
        let curves = curveMemo.curves(for: profile, token: storeChanges.generation)
        return FactorEstimate.variationFactors(own, curves: curves).values
            .filter { $0.baseId == lift.id && VariationFactorDeclines.offer(for: $0) != nil }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: - First-set RPE at the same weight

    private var singleDaysLabel: String { String(localized: "Single days") }

    /// In the calm history style (issue #724): the trend of the RPE with its band in front, each
    /// day as a quiet dot.
    @ViewBuilder private var firstSetRPECard: some View {
        if let series = rpeSeries {
            let kilograms = IOSFormat.weight(series.weightKg, unit: prefs.unit)
            let weight = "\(series.reps) × \(kilograms) \(prefs.unit.unitLabel)"
            let trend = ExerciseHistoryView.trend(series.points) { $0.firstWorkingSetRPE }
            let values = series.points.compactMap(\.firstWorkingSetRPE)
                + trend.joined().flatMap { sample in [sample.low, sample.high] }
            let now = Date()
            let dates = ExerciseHistory.dateDomain(dates: series.points.map(\.date))
                ?? now...now.addingTimeInterval(86_400)
            StatsChartCard("RPE at \(weight)", detail: String(localized: "first working set")) {
                Chart {
                    StatsTrendMarks.trend(trend, formatted: { IOSFormat.rpe($0) })
                    ExerciseHistoryMarks.dayDots(
                        series.points, label: singleDaysLabel, value: \.firstWorkingSetRPE,
                        formatted: { IOSFormat.rpe($0) }
                    )
                }
                .chartLegend(position: .bottom, alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        if !trend.isEmpty {
                            StatsLegendKey(kind: .trend(band: true), label: String(localized: "Trend"))
                        }
                        StatsLegendKey(kind: .dayDots, label: singleDaysLabel)
                    }
                }
                .chartXScale(domain: dates)
                .chartXAxis { StatsChartStyle.dateAxis(dates) }
                .chartYScale(domain: StatsChartScale.valueDomain(values))
                .chartYAxis { StatsChartStyle.quietAxis }
                .chartReadout(Date.self) { date in
                    ExerciseHistoryView.dayReadout(
                        at: date, series.points, trend: trend, value: \.firstWorkingSetRPE,
                        format: { IOSFormat.rpe($0) }
                    )
                }
                .frame(height: chartHeight)
                .accessibilityLabel(Text("RPE of the first working set at \(weight)"))
            }
        }
    }
}
