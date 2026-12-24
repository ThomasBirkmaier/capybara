import SwiftUI
import SwiftData
import CapybaraTraining

/// The Statistics screen's Exercise segment (issue #416), split into its two halves so the
/// training card's exercise-statistics sheet (issue #426) shows exactly the same thing: the
/// scope-line exercise picker (`LiftProgressionPicker`) and the charts below it
/// (`LiftProgressionContent`). Both cover the whole block (or, in the Block | All time scope of
/// issue #431, the exercise's all-time history) and share one `selectedExerciseID`, which
/// `LiftProgression.resolve` falls back from to the first option when nil or stale.

/// Which history the Exercise segment shows (issue #431): the block's plan-vs-actual trend, or the
/// exercise's all-time progress across every block (`ExerciseHistoryView`). Ephemeral view state
/// owned by the host screen, never persisted.
enum LiftProgressionScope: Hashable {
    case block, allTime
}

/// Subtitle doubling as the Exercise segment's picker (issue #416): the resolved exercise's
/// name plus the block's date span (just the name in the all-time scope), or the static
/// whole-block label when the block has no planned exercises at all (`LiftProgressionContent` then
/// shows its own empty state). Beside it, a Block | All time toggle (issue #431) — hidden when
/// there is no exercise to scope — dropping to a second line when the two don't fit one.
struct LiftProgressionPicker: View {
    let block: TrainingBlock?
    @Binding var selectedExerciseID: UUID?
    @Binding var scope: LiftProgressionScope

    var body: some View {
        let options = block.map { LiftProgression.options(in: $0) } ?? []
        let days = block?.allDays ?? []
        if let resolved = LiftProgression.resolve(selected: selectedExerciseID, in: options) {
            // Always stacked: the toggle keeps one position in both scopes instead of jumping
            // between a trailing slot and its own line as the menu title's length changes.
            VStack(alignment: .leading, spacing: CapyTheme.space8) {
                exerciseMenu(resolved: resolved, options: options, days: days)
                LiftProgressionScopeChips(scope: $scope)
            }
        } else {
            Text(BlockStatsRangeLabel.text(name: String(localized: "Whole block"), days: days))
                .font(.capyLabel)
                .foregroundStyle(CapyTheme.muted)
        }
    }

    private func exerciseMenu(
        resolved: LiftProgression.LiftOption, options: [LiftProgression.LiftOption], days: [TrainingDay]
    ) -> some View {
        let title = scope == .allTime
            ? resolved.name
            : BlockStatsRangeLabel.text(name: resolved.name, days: days)
        return Menu {
            Picker(
                "Exercise",
                selection: Binding(get: { resolved.id }, set: { selectedExerciseID = $0 })
            ) {
                ForEach(options) { option in
                    Text(option.name).tag(option.id)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
            }
            .font(.capyLabel)
            .foregroundStyle(CapyTheme.muted)
        }
    }
}

/// The Exercise segment's charts (issue #416): a per-exercise plan-vs-actual trend for the
/// exercise `LiftProgressionPicker` selected. No planned exercises anywhere in the block ⇒ an
/// empty state pointing at planning first, same shape as the other segments' empty states.
struct LiftProgressionContent: View {
    let block: TrainingBlock?
    let selectedExerciseID: UUID?
    var scope: LiftProgressionScope = .block

    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var allPhysiology: [StrengthSnapshot]
    /// Issue #734: the athlete's load curves, learned once for this view.
    @State private var curveMemo = LoadCurveMemo()

    var prefs = WeightUnitPreference()

    private var snapshots: [StrengthSnapshot] {
        allPhysiology.filter { $0.profile?.id == block?.profile?.id }
    }

    var body: some View {
        if let block {
            let options = LiftProgression.options(in: block)
            if options.isEmpty {
                CapyEmptyState.card(
                    "No exercises planned",
                    message: "Add exercises to the block's days first — the trend is drawn per exercise."
                )
            } else if let option = LiftProgression.resolve(selected: selectedExerciseID, in: options) {
                if scope == .allTime, let exercise = allMetrics.first(where: { $0.id == option.id }) {
                    ExerciseHistoryView(exercise: exercise, prefs: prefs)
                } else {
                    LiftProgressionView(
                        option: option,
                        points: LiftProgression.points(
                            in: block, exerciseID: option.id, allMetrics: allMetrics, snapshots: snapshots,
                            increment: prefs.effectiveStepKg, oneRMIncrement: prefs.oneRMIncrementKg,
                            curves: curveMemo.curves(for: block.profile)
                        ),
                        prefs: prefs
                    )
                }
            }
        }
    }
}

/// "\(name) · 3 June – 28 July 2026" — a statistics scope name plus the days' date span.
enum BlockStatsRangeLabel {
    static func text(name: String, days: [TrainingDay]) -> String {
        let dates = days.map(\.date)
        guard let first = dates.min(), let last = dates.max() else { return name }
        let range = first.formatted(.dateTime.day().month(.wide))
            + " – " + last.formatted(.dateTime.day().month(.wide).year())
        return "\(name) · \(range)"
    }
}

/// The range as chips (issue #527), like the ride library's filters: "Block" or "All time".
struct LiftProgressionScopeChips: View {
    @Binding var scope: LiftProgressionScope

    var body: some View {
        HStack(spacing: CapyTheme.space8) {
            CapyFilterChip(title: String(localized: "Block"), isSelected: scope == .block) {
                withAnimation(CapyTheme.Motion.tap) { scope = .block }
            }
            CapyFilterChip(title: String(localized: "All time"), isSelected: scope == .allTime) {
                withAnimation(CapyTheme.Motion.tap) { scope = .allTime }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Range"))
    }
}
