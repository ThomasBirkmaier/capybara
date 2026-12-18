import SwiftUI
import SwiftData
import CapybaraTraining

/// The block's Statistics screen (issue #365), pushed onto the current tab's stack rather than
/// presented as a sheet, with four peer segments (`BlockStatsSegments`):
///
/// - **Plan vs. actual** (picker label "Plan"; issue #505, merging the former Daily and Plan
///   segments) — the `PlanAdherence` KPIs (`PlanActualKPIView`: plan completion, extra work,
///   sets with full reps, RPE deviation in RPE points overall and per main lift) with the per-day
///   grid (`PlanAdherenceDayGrid`) below; always whole-block regardless of the Distribution
///   segment's cycle scope.
/// - **Distribution** (picker label "Muscles") — hard sets per muscle and week (issue #506; tonnage
///   only as the smaller "Load" figure) split across muscle groups, shown as a
///   list ordered heaviest-first (`MuscleGroupListView`, issue #297) where tapping a muscle opens
///   a `.medium` half sheet (`MuscleGroupDetailSheet`) with its contributing exercises — each row
///   also drills straight into that exercise's own Exercise segment (issue #416); its scope
///   switches between the whole block and single cycles, and the numbers come from
///   `TonnageDistribution`. For an Active block a Planned|Actual toggle (issue #256) switches the
///   distribution to the actually performed sets; Planning and History stay planned-only.
/// - **e1RM** (issue #504, replacing the former Trend of tonnage and average RPE over every
///   exercise, which said nothing about progress) — one estimated-1RM chart per main lift
///   (`LiftProgressionView` restricted to `.estimatedOneRM`), from sets at RPE 7+ with at most 8
///   reps only (`OneRepMax.isReliableEstimate`, issue #503); always whole-block.
/// - **Exercise** (issue #416) — per-exercise plan-vs-actual trend (`LiftProgressionView` over
///   `LiftProgression`) for one exercise picked from a scope menu, charted by the exercise's own
///   axes; always whole-block, and available even while the block is still in Planning since it
///   reads the plan directly.
///
/// Plan vs. actual and e1RM both need resolved days, so both are hidden together for a block
/// still in Planning or with nothing resolved yet; Distribution and Exercise are always available.
struct BlockStatisticsScreen: View {
    let blockID: UUID

    /// Identifiable wrapper for `.sheet(item:)`: the tapped muscle group's index into
    /// `result.groups`, opening the per-muscle drill-down (issue #297).
    private struct MuscleGroupSelection: Identifiable {
        let index: Int
        var id: Int { index }
    }

    @Query private var blocks: [TrainingBlock]
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var allPhysiology: [StrengthSnapshot]

    var prefs = WeightUnitPreference()

    /// Clamped through `BlockStatsSegments.resolve(...)` once per `body` evaluation (the local
    /// `segment` there), so it can never point at a segment hidden for this block.
    @State private var selection: BlockStatsSegment?
    /// Distribution scope; nil = whole block. Every other segment ignores it (always whole-block).
    @State private var selectedCycleID: UUID?
    /// Distribution values mode (issue #256); only surfaced — and only effective — for an Active
    /// block (see `isActive`). Planning/History always compute planned.
    @State private var values: TonnageDistribution.Values = .planned
    /// The muscle-group row (issue #297) the per-muscle drill-down half sheet is presented for;
    /// nil = no sheet.
    @State private var selectedGroup: MuscleGroupSelection?
    /// The Exercise segment's picked exercise (issue #416); ephemeral, no persisted key —
    /// `LiftProgression.resolve` falls back to the first option when nil or stale.
    @State private var selectedExerciseID: UUID?
    /// Exercise segment: this block's trend or the exercise's all-time history (issue #431).
    /// Ephemeral, like the selection above.
    @State private var exerciseScope: LiftProgressionScope = .block
    /// Issue #734: the athlete's load curves, learned once for this screen.
    @State private var curveMemo = LoadCurveMemo()

    private var block: TrainingBlock? { blocks.first { $0.id == blockID } }
    private var loadCurves: LoadCurves { curveMemo.curves(for: block?.profile) }

    private var snapshots: [StrengthSnapshot] {
        allPhysiology.filter { $0.profile?.id == block?.profile?.id }
    }

    private var scopeDays: [TrainingDay] {
        guard let block else { return [] }
        guard let cycle = block.sortedCycles.first(where: { $0.id == selectedCycleID }) else {
            return block.allDays
        }
        return cycle.sortedDays
    }

    /// Hard sets per muscle and week (issue #506) — what the Distribution segment lists.
    private var result: TonnageDistribution.Result {
        TonnageDistribution.distribution(
            days: scopeDays, allMetrics: allMetrics, snapshots: snapshots,
            increment: prefs.effectiveStepKg, values: isActive ? values : .planned, measure: .hardSets
        )
    }

    /// The tonnage over the same range and values — only the secondary "Load" figure now.
    private var tonnageTotal: Double {
        TonnageDistribution.distribution(
            days: scopeDays, allMetrics: allMetrics, snapshots: snapshots,
            increment: prefs.effectiveStepKg, values: isActive ? values : .planned, curves: loadCurves
        ).total
    }

    var body: some View {
        // Hoisted once per body evaluation — `PlanAdherence.summary` walks every day → exercise →
        // set, and `segments`/`segment` both derive from it; re-deriving per-use (the picker, the
        // scope line, the switch, the `.planVsActual` case) would recompute it several times.
        let adherence = adherenceSummary
        let hasResolvedDays = !adherence.days.isEmpty
        let segments = BlockStatsSegments.available(
            isInPlanning: isInPlanning, hasResolvedDays: hasResolvedDays
        )
        let segment = BlockStatsSegments.resolve(
            selected: selection, isInPlanning: isInPlanning, hasResolvedDays: hasResolvedDays
        )
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                scopeLine(for: segment)
                segmentPicker(segments: segments, selected: segment)
                switch segment {
                case .planVsActual:
                    CapyCard {
                        PlanActualKPIView(summary: adherence)
                    }
                    CapyCard {
                        PlanAdherenceDayGrid(
                            summary: adherence,
                            showsCycleHeaders: Set(adherence.days.map(\.cycleID)).count >= 2
                        )
                    }
                case .distribution:
                    distributionContent
                case .oneRM:
                    oneRMContent
                case .exercise:
                    exerciseContent
                }
            }
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.top, CapyTheme.space16)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
        .navigationTitle("Statistics")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Segmented switch between the available segments — hidden, not disabled, when a segment
    /// isn't available for this block (issue #365); the cycle scope menu stays a
    /// Distribution-only control, shown in `scopeLine(for:)` instead of here. `segments`/`selected`
    /// come from `body`'s single `PlanAdherence.summary` evaluation.
    private func segmentPicker(segments: [BlockStatsSegment], selected: BlockStatsSegment) -> some View {
        Picker("Statistic", selection: Binding(get: { selected }, set: { selection = $0 })) {
            ForEach(segments, id: \.self) { segment in
                Text(label(for: segment)).tag(segment)
            }
        }
        .pickerStyle(.segmented)
    }

    private func label(for segment: BlockStatsSegment) -> LocalizedStringKey {
        switch segment {
        case .planVsActual: "Plan"
        case .distribution: "Muscles"
        case .oneRM: "e1RM"
        case .exercise: "Exercise"
        }
    }

    /// True while the block is a draft (issues #257, #515) — nothing is logged yet, so the
    /// segments that need logged days are hidden.
    private var isInPlanning: Bool {
        guard let block else { return false }
        return BlockLifecycle.isInPlanning(block.lifecycleCandidate)
    }

    /// True while the block has started and is open (issue #256) — only then is switching the
    /// Distribution segment to actual (logged) values meaningful; a draft has nothing logged yet
    /// and a closed block is an already-settled record.
    private var isActive: Bool {
        guard let block else { return false }
        return BlockLifecycle.isActive(block.lifecycleCandidate)
    }

    /// The e1RM segment (issue #504): one estimated-1RM chart per main lift of the block, each the
    /// Exercise segment's own `estimatedOneRMCard` (working 1RM dashed, e1RM solid, ★ on a record).
    @ViewBuilder private var oneRMContent: some View {
        let options = block.map { LiftProgression.oneRMOptions(in: $0) } ?? []
        if let block, !options.isEmpty {
            ForEach(options) { option in
                VStack(alignment: .leading, spacing: CapyTheme.sectionTitleGap) {
                    Text(option.name)
                        .capySectionTitle()
                        .foregroundStyle(CapyTheme.ink)
                        .accessibilityAddTraits(.isHeader)
                    LiftProgressionView(
                        option: option,
                        points: LiftProgression.points(
                            in: block, exerciseID: option.id, allMetrics: allMetrics, snapshots: snapshots,
                            increment: prefs.effectiveStepKg, oneRMIncrement: prefs.oneRMIncrementKg,
                            curves: loadCurves
                        ),
                        prefs: prefs,
                        onlyCharts: [.estimatedOneRM]
                    )
                }
            }
            HStack(alignment: .top, spacing: CapyTheme.space8) {
                Image(systemName: "info.circle")
                    .foregroundStyle(CapyTheme.muted)
                Text("Estimated only from sets at RPE 7 or higher with up to 8 reps.")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
            .font(.capyCaption)
        } else {
            CapyEmptyState.card(
                "No main lifts in this block",
                message: "The estimated 1RM is charted for main lifts trained with weight."
            )
        }
    }

    /// The Exercise segment (issue #416): the shared `LiftProgressionContent` (also shown by the
    /// training card's statistics sheet, issue #426), driven by `scopeLine(for:)`'s
    /// `LiftProgressionPicker`.
    private var exerciseContent: some View {
        LiftProgressionContent(
            block: block, selectedExerciseID: selectedExerciseID, scope: exerciseScope, prefs: prefs
        )
    }

    @ViewBuilder private var distributionContent: some View {
        // Hoisted once per builder evaluation — `result` recomputes the full distribution.
        let result = self.result
        if isActive {
            valuesPicker
        }
        if result.total > 0 {
            totalChips(hardSets: result.total, tonnage: tonnageTotal)
            MuscleGroupListView(result: result, unit: prefs.unit, measure: .hardSets) { index in
                selectedGroup = MuscleGroupSelection(index: index)
            }
            .sheet(item: $selectedGroup) { selection in
                MuscleGroupDetailSheet(
                    result: result, groupIndex: selection.index, unit: prefs.unit, measure: .hardSets
                ) { id in
                    selectedGroup = nil
                    selectedExerciseID = id
                    self.selection = .exercise
                }
            }
            footnote
        } else if values == .actual && isActive {
            CapyEmptyState.card(
                "No hard sets logged yet",
                // swiftlint:disable:next line_length
                message: "Sets at RPE 7 or higher count as hard sets — the distribution is computed from the performed ones."
            )
        } else {
            CapyEmptyState.card(
                "No hard sets planned",
                message: "Sets planned at RPE 7 or higher count as hard sets — the distribution is computed from them."
            )
        }
    }

    /// Whole-block adherence (issue #274) — always `block?.allDays`, ignoring the Distribution
    /// segment's cycle scope; read once per `body` evaluation and threaded down to the Plan vs.
    /// actual segment (and to `BlockStatsSegments`), see `body`.
    private var adherenceSummary: PlanAdherence.Summary {
        PlanAdherence.summary(days: block?.allDays ?? [])
    }

    /// Planned|Actual segmented toggle (issue #256), Active-block-only — see `isActive`.
    private var valuesPicker: some View {
        Picker("Values", selection: $values) {
            Text("Planned").tag(TonnageDistribution.Values.planned)
            Text("Actual").tag(TonnageDistribution.Values.actual)
        }
        .pickerStyle(.segmented)
    }

    // MARK: - Scope line

    /// The screen's first element: `scopeMenu` on Distribution (the cycle scope) or
    /// `LiftProgressionPicker` on Exercise (the exercise picker, issue #416), a static
    /// whole-block range label on the other two. `segment` comes from `body`'s single resolved
    /// value.
    @ViewBuilder private func scopeLine(for segment: BlockStatsSegment) -> some View {
        if segment == .distribution {
            scopeMenu
        } else if segment == .exercise {
            LiftProgressionPicker(
                block: block, selectedExerciseID: $selectedExerciseID, scope: $exerciseScope
            )
        } else {
            Text(rangeLabel(name: String(localized: "Whole block"), days: block?.allDays ?? []))
                .font(.subheadline)
                .foregroundStyle(CapyTheme.muted)
        }
    }

    /// Subtitle doubling as the scope picker: whole block or one cycle.
    private var scopeMenu: some View {
        Menu {
            Picker("Scope", selection: $selectedCycleID) {
                Text("Whole block").tag(UUID?.none)
                ForEach(block?.sortedCycles ?? []) { cycle in
                    Text(cycle.name.isEmpty ? String(localized: "Week") : cycle.name)
                        .tag(Optional(cycle.id))
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(scopeLabel)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
            }
            .font(.subheadline)
            .foregroundStyle(CapyTheme.muted)
        }
    }

    private var scopeLabel: String {
        let cycle = block?.sortedCycles.first { $0.id == selectedCycleID }
        let name = cycle.map { $0.name.isEmpty ? String(localized: "Week") : $0.name }
            ?? String(localized: "Whole block")
        return rangeLabel(name: name, days: scopeDays)
    }

    private func rangeLabel(name: String, days: [TrainingDay]) -> String {
        BlockStatsRangeLabel.text(name: name, days: days)
    }

    /// The hard sets per week in range, then the tonnage as the smaller "Load" figure (issue #506):
    /// tonnage is load, never progress.
    private func totalChips(hardSets: Double, tonnage: Double) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "flame.fill")
                .foregroundStyle(CapyTheme.muted)
            Text(verbatim: IOSFormat.setsPerWeek(hardSets))
                .font(.capyNum)
                .foregroundStyle(CapyTheme.ink)
            Text("hard sets / week")
                .font(.subheadline)
                .foregroundStyle(CapyTheme.muted)
            Rectangle()
                .fill(CapyTheme.separator)
                .frame(width: CapyTheme.hairlineWidth, height: 18)
            Text("Load")
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
            ValueUnitText(
                IOSFormat.tonnage(tonnage, unit: prefs.unit), unit: prefs.unit.unitLabel,
                size: .custom(13, relativeTo: .footnote)
            )
        }
        .capyRaisedChipBackground()
    }

    private var footnote: some View {
        HStack(alignment: .top, spacing: CapyTheme.space8) {
            Image(systemName: "info.circle")
                .foregroundStyle(CapyTheme.muted)
            if isActive && values == .actual {
                // swiftlint:disable:next line_length
                Text("Hard sets per week: performed sets at RPE 7 or higher (without a logged RPE, the planned one), split by the exercise's muscle shares, averaged over the weeks trained in the selected range.")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            } else {
                // swiftlint:disable:next line_length
                Text("Hard sets per week: sets planned at RPE 7 or higher, split by the exercise's muscle shares, averaged over the weeks in the selected range.")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
        }
        .font(.capyCaption)
        .padding(.top, CapyTheme.space4)
    }
}

// MARK: - Toolbar entry point

extension View {
    /// Adds the block screens' shared analysis entry: a toolbar chart button pushing the
    /// Statistics screen. Presented only on an explicit tap — never automatically.
    func blockStatisticsToolbar(blockID: UUID?) -> some View {
        modifier(BlockStatisticsToolbar(blockID: blockID))
    }
}

/// Issue #399, finding 3: pushes through `AppRouter.pushStatistics(blockID:)` onto whichever tab
/// hosts the screen this modifier is attached to — the same shared per-tab path
/// (`PlanningRoute`/`ProgressRoute`'s `.statistics` case) every other push in the app
/// funnels through (issue #389's rule), rather than owning a private `@State` route and a second,
/// independent `.navigationDestination(item:)` the way this used to. `blockStatisticsToolbar`'s
/// one call site since issue #595 is `EarlierBlockScreen`; the running block's statistics open
/// from Progress.
private struct BlockStatisticsToolbar: ViewModifier {
    let blockID: UUID?

    @Environment(AppRouter.self) private var router

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        if let blockID {
                            router.pushStatistics(blockID: blockID)
                        }
                    } label: {
                        Label("Statistics", systemImage: "chart.bar")
                    }
                    .disabled(blockID == nil)
                }
            }
    }
}
