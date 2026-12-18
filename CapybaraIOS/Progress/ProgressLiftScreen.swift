import SwiftUI
import SwiftData
import Charts
import CapybaraTraining

/// One main lift on the Progress tab (issue #520): its light on top (the running 1RM estimate now
/// against six weeks ago, issue #745), then the all-time history
/// (`ExerciseHistoryView`: logged max, estimated 1RM with the tracked working 1RM as a dashed step
/// line, entered and adopted values marked apart) and the RPE of the first working set at the
/// weight trained most often (`ExerciseHistory.firstSetRPESeries`): when the same weight feels
/// easier, you're getting stronger even before the estimate moves.
struct ProgressLiftScreen: View {
    let exerciseID: UUID

    @Query private var blocks: [TrainingBlock]
    @Query private var profiles: [AthleteProfile]
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var allPhysiology: [StrengthSnapshot]
    var prefs = WeightUnitPreference()

    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 200

    @State private var trend: ProgressTrend.LiftTrend?
    @State private var rpeSeries: ExerciseHistory.FirstSetRPESeries?

    private var exercise: Exercise? { allMetrics.first { $0.id == exerciseID } }

    var body: some View {
        // A pushed screen can outlive its model by one render (same guard as ExerciseHistoryScreen).
        if let exercise, !exercise.isDeleted {
            ScrollView {
                VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                    // The lift's light leads the header card of its history (#957).
                    ExerciseHistoryView(exercise: exercise, headline: trend.map { headline($0.trend) })
                    firstSetRPECard
                }
                .padding(.horizontal, CapyTheme.screenMargin)
                .padding(.vertical, CapyTheme.space16)
            }
            .background(CapyTheme.background)
            .navigationTitle(exercise.name)
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { refresh(exercise) }
        } else {
            Color.clear
        }
    }

    private func refresh(_ exercise: Exercise) {
        // Issue #714: the lift's own profile, a coached athlete's when the tab shows theirs.
        let profile = exercise.profile ?? profiles.ownProfile
        let snapshots = allPhysiology.filter { $0.profile?.id == profile?.id }
        // Issue #734: the athlete's load curves.
        let curves = LoadCurves.learned(for: profile)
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
                .chartXAxis { StatsChartStyle.quietAxis }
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
                Text("Falling RPE for the same set means you're getting stronger.")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
        }
    }
}

/// Every exercise with logged history, searchable (issue #520; was reachable only through the
/// exercise editor in Settings › Library). Tapping one opens its all-time history.
struct ProgressExerciseListScreen: View {
    @Environment(AppRouter.self) private var router
    @Query private var profiles: [AthleteProfile]
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var allClusters: [ExerciseCategory]

    @State private var search = ""
    @State private var exercises: [Exercise] = []

    private var shown: [Exercise] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return exercises }
        return exercises.filter { $0.name.localizedStandardContains(query) }
    }

    var body: some View {
        List {
            if exercises.isEmpty {
                CapyEmptyState.page(
                    "No history yet",
                    message: "Complete a session to start the history of its exercises."
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(shown) { exercise in
                    Button {
                        router.progressPath.append(.exercise(exercise.id))
                    } label: {
                        HStack {
                            Text(exercise.name)
                            Spacer()
                            if exercise.kind == .mainLift {
                                CapyTag(label: String(localized: "Main lift"))
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .capyListRow()
                }
                // The iOS pattern for a search without results (design language §6).
                if shown.isEmpty {
                    ContentUnavailableView.search(text: search.trimmingCharacters(in: .whitespaces))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
        }
        .textCase(nil)
        .capyListBackground()
        .searchable(text: $search, prompt: Text("Search exercises"))
        // Issue #879: dragging the list hides the keyboard, so no result stays behind it.
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Exercise history")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            exercises = ExerciseLibrary.exercises(
                for: profiles.progressProfile(selected: router.progressAthleteID),
                allMetrics: allMetrics, allClusters: allClusters
            )
            .filter { ExerciseHistory.hasHistory(for: $0) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }
}
