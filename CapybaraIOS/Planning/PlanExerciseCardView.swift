import SwiftUI
import CapybaraTraining

/// One resolved set row of the day plan editor: its per-set plan plus the 1RM range computed
/// from THIS row's reps/RPE (nil for accessories and gym-added exercises).
struct PlanSetRow: Identifiable {
    let index: Int
    let plan: SetPlan
    let range: WeightSuggestion.Range?
    var id: Int { index }
}

/// Forwarded closures for one exercise card in the day plan editor — see
/// `PlanExerciseCardView`'s matching doc comments for what each does.
struct PlanExerciseCardActions {
    /// Opens the wheel sheet for every set (the collapsed one-line row, which also owns the set
    /// count) or for one single set.
    let edit: (PlanWheelEdit.Scope) -> Void
    /// Flips a row's AMRAP flag (issue #408) — `.reps`-measured exercises only.
    let toggleAMRAP: (Int) -> Void
    let addSet: () -> Void
    let removeSet: (Int) -> Void
    let substitute: () -> Void
    let remove: () -> Void
    /// Moves the exercise one place up or down (issue #806); nil when it is already first or last.
    var moveUp: (() -> Void)?
    var moveDown: (() -> Void)?
}

/// One exercise card in the day plan editor: header (name), then — while every set is the same —
/// one line "sets × reps @ RPE" for all sets (issue #516), with the single sets one tap away.
/// Once the sets differ, the card stays expanded.
///
/// The card only shows values until the day is in edit mode ("Edit plan" in the toolbar menu), so
/// a thumb scrolling the plan can't change it by accident. In edit mode a tap on a row opens the
/// wheel sheet (`PlanSetWheelSheet`): the one line edits every set and the set count, a single set
/// only itself (per-set plan, see `SetPlan`). Swipe-left removes a row, the ghost row adds one
/// (copying the last row's targets), and touch-and-hold on the name moves the exercise up or
/// down, replaces or removes it.
struct PlanExerciseCardView: View {
    let exercise: PlannedExercise
    let rows: [PlanSetRow]
    /// The athlete's preferred display/entry unit — see `SetRowView.unit`.
    let unit: UnitSystem
    /// The day is in edit mode: rows open the wheel sheet, sets can be added and removed.
    let isEditing: Bool
    let actions: PlanExerciseCardActions

    /// The athlete's choice to show the single sets of a uniform plan; nil = one line.
    @State private var showsSets: Bool?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// At the accessibility sizes the columns don't fit beside each other: every row puts its
    /// target on a line of its own and the steppers, each named, under it (#698).
    fileprivate var stacksRows: Bool { dynamicTypeSize.isAccessibilitySize }

    /// Whether every set has the same targets, so one line describes them all.
    private var isUniform: Bool {
        guard let first = rows.first?.plan else { return true }
        return rows.allSatisfy { $0.plan == first }
    }

    private var isExpanded: Bool {
        !isUniform || (showsSets ?? false) || rows.isEmpty
    }

    /// The effective exercise's `SetTarget` — drives the target column and captions.
    private var target: SetTarget {
        exercise.effectiveExercise?.target ?? .reps
    }

    /// The effective exercise's `SetLoad` — drives the target column and captions. Loaded and
    /// bodyweight + weight (issue #430) both plan a weight target; the latter reads "+N" / "BW".
    private var load: SetLoad {
        exercise.effectiveExercise?.load ?? .loaded
    }

    /// The effective exercise's `ExerciseKind` — drives the header icon and tint.
    private var kind: ExerciseKind {
        exercise.effectiveExercise?.kind ?? .mainLift
    }

    /// Whether the standalone Reps column is shown — see `SetTarget.showsRepsColumn`. Bodyweight
    /// reps ARE the target column already, and `.time`-targeted work (any load) has
    /// no reps concept at all (issue #310) — both column captions and rows must agree, so both
    /// sites read this one property.
    private var showsRepsColumn: Bool {
        SetTarget.showsRepsColumn(load: load, target: target)
    }

    var body: some View {
        CapyCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                header
                if isExpanded {
                    if !stacksRows { columnCaptions }
                    ForEach(rows) { row in
                        if isEditing {
                            SwipeableRow(rightTint: .clear, leftActionLabel: String(localized: "Remove set")) {
                                // No complete-action while planning.
                            } onSwipeLeft: { _ in
                                actions.removeSet(row.index)
                            } content: {
                                planRow(row)
                                    .accessibilityActions { amrapMenu(row) }
                            }
                        } else {
                            planRow(row)
                        }
                    }
                    if isEditing { addSetRow }
                } else if let first = rows.first {
                    if !stacksRows { summaryCaptions }
                    summaryRow(first)
                }
                if isUniform, !rows.isEmpty {
                    setsToggle
                }
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: CapyTheme.space8) {
            CapyIconBadge(systemImage: kind.symbolName)
                .accessibilityHidden(true)
            Text(exercise.displayName ?? String(localized: "Choose exercise"))
                .font(.capyCardTitle)
                .editingContextMenu(isEditing) {
                    if let moveUp = actions.moveUp {
                        Button(action: moveUp) {
                            Label("Move up", systemImage: "arrow.up")
                        }
                    }
                    if let moveDown = actions.moveDown {
                        Button(action: moveDown) {
                            Label("Move down", systemImage: "arrow.down")
                        }
                    }
                    Button {
                        actions.substitute()
                    } label: {
                        Label("Replace exercise…", systemImage: "arrow.triangle.2.circlepath")
                    }
                    Button(role: .destructive) {
                        actions.remove()
                    } label: {
                        Label("Remove exercise", systemImage: "trash")
                    }
                }
            Spacer(minLength: 0)
        }
    }

    /// "Suggestion" when a computed range exists, else the editable target caption for the
    /// measurement — same captions and column metrics as the training log (`SetColumnWidth`).
    private var targetCaption: LocalizedStringKey {
        if rows.contains(where: { $0.range != nil }) { return "Suggestion" }
        if load.recordsWeight { return "Target weight" }
        if target == .time { return "Target time" }
        return "Target reps"
    }

    private var columnCaptions: some View {
        HStack(spacing: 8) {
            Text(targetCaption)
                .frame(maxWidth: .infinity, alignment: .leading)
            if showsRepsColumn {
                Text("Reps")
                    .frame(width: SetColumnWidth.reps)
            }
            Text("RPE")
                .frame(width: SetColumnWidth.rpe)
        }
        .capySubhead()
        .foregroundStyle(CapyTheme.muted)
        .padding(.horizontal, CapyTheme.space12)
    }

    // MARK: - One line for all sets (issue #516)

    private var summaryCaptions: some View {
        HStack(spacing: 8) {
            Text(targetCaption)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("Sets")
                .frame(width: SetColumnWidth.reps)
            if showsRepsColumn {
                Text("Reps")
                    .frame(width: SetColumnWidth.reps)
            }
            Text("RPE")
                .frame(width: SetColumnWidth.rpe)
        }
        .capySubhead()
        .foregroundStyle(CapyTheme.muted)
        .padding(.horizontal, CapyTheme.space12)
    }

    /// The first set's values stand for all of them (the plan is uniform); in edit mode a tap
    /// opens the wheels for every set and the set count.
    private func summaryRow(_ first: PlanSetRow) -> some View {
        rowLayout(edits: .allSets) {
            targetCell(first)
        } cells: {
            named("Sets") {
                valueCell("\(rows.count)")
                    .frame(width: stacksRows ? nil : SetColumnWidth.reps)
            }
            if showsRepsColumn {
                named("Reps") { repsCell(first) }
            }
            named("RPE") { rpeCell(first) }
        }
    }

    private var setsToggle: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { showsSets = !isExpanded }
        } label: {
            Label(
                isExpanded ? String(localized: "One line for all sets") : String(localized: "Show single sets"),
                systemImage: isExpanded ? "chevron.up" : "chevron.down"
            )
            .font(.capyCaption.weight(.semibold))
            .foregroundStyle(CapyTheme.muted)
            .frame(maxWidth: .infinity)
            // A taller target around the small link without making the card taller.
            .padding(.vertical, CapyTheme.space8)
            .contentShape(Rectangle())
            .padding(.vertical, -CapyTheme.space8)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Rows

    private func planRow(_ row: PlanSetRow) -> some View {
        rowLayout(edits: .set(row.index)) {
            targetCell(row)
        } cells: {
            if showsRepsColumn {
                named("Reps") { repsCell(row) }
            }
            named("RPE") { rpeCell(row) }
        }
    }

    /// A value as the card shows it; in edit mode in the accent weight, as the row opens the wheels.
    private func valueCell(_ text: String, detail: String? = nil, unit: String? = nil) -> some View {
        ReadOnlyValueLabel(
            text: text, unit: unit, detail: detail, isHighlighted: isEditing, hidesUnitForEmptyValue: false
        )
        .frame(minWidth: 56, minHeight: 40)
    }

    private func repsCell(_ row: PlanSetRow) -> some View {
        let reps = repsCellText(row)
        return valueCell(reps.text, detail: reps.detail)
            .frame(width: stacksRows ? nil : SetColumnWidth.reps)
            .editingContextMenu(isEditing) { amrapMenu(row) }
    }

    private func rpeCell(_ row: PlanSetRow) -> some View {
        valueCell(row.plan.rpe > 0 ? IOSFormat.rpe(row.plan.rpe) : "—")
            .frame(width: stacksRows ? nil : SetColumnWidth.rpe)
    }

    /// Reps cell content: "AMRAP" with the "5+" base as detail for an AMRAP row (issue #408),
    /// else the plain count.
    private func repsCellText(_ row: PlanSetRow) -> (text: String, detail: String?) {
        if row.plan.isAMRAP(for: target) { return (String(localized: "AMRAP"), row.plan.amrapBaseLabel) }
        return ("\(row.plan.reps)", nil)
    }

    private func amrapActionName(_ row: PlanSetRow) -> String {
        row.plan.isAMRAP ? String(localized: "Remove AMRAP") : String(localized: "Mark as AMRAP")
    }

    /// Touch-and-hold menu of a row's reps cell (and the matching VoiceOver action on the row):
    /// toggles AMRAP, offered for `.reps` targets only. Scoped to the reps cell, not the whole row,
    /// so holding anywhere else on a set row still lifts the card for hold-and-drag reorder (#267) —
    /// a context menu steals the touch from that long-press.
    @ViewBuilder
    private func amrapMenu(_ row: PlanSetRow) -> some View {
        if target == .reps {
            Button {
                actions.toggleAMRAP(row.index)
            } label: {
                Label(amrapActionName(row), systemImage: "infinity")
            }
        }
    }

    /// The leading target column: a computed 1RM range for `.load` main lifts/variations, the
    /// mm:ss hold for `.time`, the reps for bodyweight `.reps` (its reps ARE the target, so
    /// `planRow` drops the standalone reps column for it), or the planned weight otherwise.
    @ViewBuilder
    private func targetCell(_ row: PlanSetRow) -> some View {
        if let range = row.range {
            let min = IOSFormat.weight(range.min, unit: unit)
            let max = IOSFormat.weight(range.max, unit: unit)
            Text(verbatim: "\(min)–\(max)")
                .font(.capyRowValue)
                .foregroundStyle(CapyTheme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if target == .time {
            valueCell(IOSFormat.hold(row.plan.durationSeconds ?? 0))
                .frame(width: stacksRows ? nil : 84)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if load == .bodyweight && target == .reps {
            let reps = repsCellText(row)
            valueCell(reps.text, detail: reps.detail)
                .frame(width: stacksRows ? nil : 84)
                .editingContextMenu(isEditing) { amrapMenu(row) }
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            valueCell(
                weightCellText(row.plan.weight),
                unit: showsWeightUnit(row.plan.weight) ? unit.unitLabel : nil
            )
            .frame(width: stacksRows ? nil : 84)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The planned weight cell: "+10" / "BW" (0 or unset) for bodyweight + weight, the plain
    /// weight ("—" when unset) otherwise.
    private func weightCellText(_ weight: Double?) -> String {
        if load.isAddedWeight {
            guard let weight, weight > 0 else { return "BW" }
            return IOSFormat.addedWeight(weight, unit: unit)
        }
        return weight.map { IOSFormat.weight($0, unit: unit) } ?? "—"
    }

    /// "BW" carries no unit suffix.
    private func showsWeightUnit(_ weight: Double?) -> Bool {
        !load.isAddedWeight || (weight ?? 0) > 0
    }

    private var addSetRow: some View {
        Button(action: actions.addSet) {
            Label("Add set", systemImage: "plus")
                .font(.capyLabel.weight(.semibold))
                .foregroundStyle(CapyTheme.accentText)
                .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget)
                .background(
                    RoundedRectangle(cornerRadius: CapyTheme.radiusControlInCard, style: .continuous)
                        .fill(CapyTheme.tint)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Row layout (issue #698)

extension PlanExerciseCardView {
    /// One row: the target and its cells side by side under the column captions; at the
    /// accessibility sizes the target, named, on a line of its own and the cells under it. In edit
    /// mode the row sits on a quiet tint and a tap opens the wheels for `edits`.
    fileprivate func rowLayout(
        edits scope: PlanWheelEdit.Scope,
        @ViewBuilder target: () -> some View, @ViewBuilder cells: () -> some View
    ) -> some View {
        Group {
            if stacksRows {
                VStack(alignment: .leading, spacing: CapyTheme.space4) {
                    Text(targetCaption)
                        .font(.caption2)
                        .foregroundStyle(CapyTheme.muted)
                    target()
                    HStack(alignment: .top, spacing: 8) { cells() }
                }
            } else {
                HStack(spacing: 8) {
                    target()
                    cells()
                }
            }
        }
        .padding(.horizontal, CapyTheme.space12)
        .padding(.vertical, CapyTheme.space8)
        .background {
            if isEditing {
                RoundedRectangle(cornerRadius: CapyTheme.radiusControlInCard, style: .continuous)
                    .fill(CapyTheme.tint)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if isEditing { actions.edit(scope) } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isEditing ? .isButton : [])
        .accessibilityAction { if isEditing { actions.edit(scope) } }
        .accessibilityHint(isEditing ? Text("Opens the wheels to change it.") : Text(verbatim: ""))
    }

    /// A value cell; at the accessibility sizes with its column's name over it, as the
    /// caption row is gone there.
    @ViewBuilder
    fileprivate func named(_ caption: LocalizedStringKey, @ViewBuilder cell: () -> some View) -> some View {
        if stacksRows {
            VStack(spacing: 2) {
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(CapyTheme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                cell()
            }
            .frame(maxWidth: .infinity)
        } else {
            cell()
        }
    }
}

private extension View {
    /// A context menu only in edit mode; outside it the long-press does nothing at all.
    @ViewBuilder
    func editingContextMenu(_ isEditing: Bool, @ViewBuilder menuItems: () -> some View) -> some View {
        if isEditing {
            contextMenu(menuItems: menuItems)
        } else {
            self
        }
    }
}
