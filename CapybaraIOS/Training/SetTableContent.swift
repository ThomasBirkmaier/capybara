import SwiftUI
import CapybaraTraining

/// Turns a planned or a trained exercise into what its `SetTableCard` shows (issue #1030): the
/// columns and the departure from the plan come from the package's `SetTable`; this type only
/// formats the values in the athlete's unit.
struct SetTableContent {
    let exercise: PlannedExercise
    let unit: UnitSystem

    private var target: SetTarget { exercise.effectiveExercise?.target ?? .reps }
    private var load: SetLoad { exercise.effectiveExercise?.load ?? .loaded }

    var name: String { exercise.displayName ?? String(localized: "Choose exercise") }
    var accent: ExerciseAccent { ExerciseAccent(exercise.effectiveExercise?.kind) }
    var columns: [SetTable.Column] { SetTable.columns(load: load, target: target) }
    var isSkipped: Bool { exercise.status == .skipped }

    /// "substituted", "Skipped" and "Added at the gym", as the former training cards marked them.
    var tags: [CapyTag] {
        var tags: [CapyTag] = []
        if exercise.loggedExercise != nil {
            tags.append(CapyTag(label: String(localized: "substituted"), tint: CapyTheme.cautionText))
        }
        if isSkipped { tags.append(CapyTag(label: String(localized: "Skipped"))) }
        if exercise.plannedSets == 0 { tags.append(CapyTag(label: String(localized: "Added at the gym"))) }
        return tags
    }

    // MARK: - Planned

    /// A planned day: one row per planned set, its targets quiet, each with its number.
    func plannedRows(_ rows: [PlanSetRow]) -> [SetTableRow] {
        rows.map { row in
            SetTableRow(
                id: row.index, marker: .number(row.index + 1),
                cells: columns.map { plannedCell($0, plan: row.plan, range: row.range) },
                emphasis: .planned
            )
        }
    }

    func plannedShortForm(_ rows: [PlanSetRow]) -> String? {
        SetTable.plannedShortForm(rows.map(\.plan), target: target).map(text)
    }

    private func plannedCell(_ column: SetTable.Column, plan: SetPlan, range: WeightSuggestion.Range?) -> SetTableCell {
        switch column {
        case .weight:
            return plannedWeight(plan, range: range)
        case .reps:
            if plan.isAMRAP(for: target) {
                return SetTableCell(text: String(localized: "AMRAP"), detail: plan.amrapBaseLabel)
            }
            return SetTableCell(text: plan.reps > 0 ? "\(plan.reps)" : "—")
        case .time:
            let seconds = plan.durationSeconds ?? 0
            return SetTableCell(text: seconds > 0 ? IOSFormat.hold(seconds) : "—")
        case .rpe:
            return SetTableCell(text: plan.rpe > 0 ? IOSFormat.rpe(plan.rpe) : "—")
        }
    }

    /// The suggested range of a main lift or variation, the added weight of bodyweight + weight
    /// ("BW" when none), else the manual weight.
    private func plannedWeight(_ plan: SetPlan, range: WeightSuggestion.Range?) -> SetTableCell {
        if load.isAddedWeight {
            guard let weight = plan.weight, weight > 0 else { return SetTableCell(text: "BW") }
            return SetTableCell(text: IOSFormat.addedWeight(weight, unit: unit), unit: unit.unitLabel)
        }
        if let range {
            let min = IOSFormat.weight(range.min, unit: unit)
            let max = IOSFormat.weight(range.max, unit: unit)
            return SetTableCell(text: "\(min)–\(max)", unit: unit.unitLabel)
        }
        guard let weight = plan.weight, weight > 0 else { return SetTableCell(text: "—") }
        return SetTableCell(text: IOSFormat.weight(weight, unit: unit), unit: unit.unitLabel)
    }

    // MARK: - Trained

    /// A trained day: each set as it was done, strong behind a check; a set that was not done
    /// keeps its number and "—". Under a done set that departed from its plan stands the plan,
    /// unless every set departed from the same plan: then `sharedPlanNote` says it once above the
    /// sets (issue #1095), and the rows keep their note only for VoiceOver.
    func doneTable(
        suggestion: (LoggedSet) -> WeightSuggestion.Range?
    ) -> (rows: [SetTableRow], sharedPlanNote: String?) {
        var shown: [SetTable.ShownPlan?] = []
        let pairs = zip(exercise.sortedLoggedSets, SetTable.trainedRows(of: exercise)).enumerated()
        let rows = pairs.map { index, pair -> SetTableRow in
            let (set, row) = pair
            if case .notDone(let number) = row {
                shown.append(nil)
                return SetTableRow(
                    id: index, marker: .number(number),
                    cells: columns.map { _ in SetTableCell(text: "—") }, emphasis: .planned
                )
            }
            // Reviews 26 and 28: no plan weight of a swapped-out load, no plan for a set added.
            let plan = exercise.displayedPlan(for: set)
            let range = plan == nil ? nil : suggestion(set)
            let showsPlan = SetTable.showsPlan(
                done: SetTable.Done(set), plan: plan, range: range, load: load, target: target
            )
            shown.append(showsPlan ? plan.map { SetTable.ShownPlan(plan: $0, range: range) } : nil)
            return SetTableRow(
                id: index, marker: .done,
                cells: columns.map { doneCell($0, set: set) },
                emphasis: .done,
                planNote: showsPlan ? plan.map { planNote($0, range: range) } : nil
            )
        }
        let shared = SetTable.sharedPlan(shown).map {
            planNote($0.plan, range: $0.firstRange, lastRange: $0.lastRange)
        }
        return (rows, shared)
    }

    var doneShortForm: String? {
        SetTable.doneShortForm(of: exercise).map(text)
    }

    private func doneCell(_ column: SetTable.Column, set: LoggedSet) -> SetTableCell {
        switch column {
        case .weight:
            if load.isAddedWeight {
                guard set.weight > 0 else { return SetTableCell(text: "BW") }
                return SetTableCell(text: IOSFormat.addedWeight(set.weight, unit: unit), unit: unit.unitLabel)
            }
            guard set.weight > 0 else { return SetTableCell(text: "—") }
            return SetTableCell(text: IOSFormat.weight(set.weight, unit: unit), unit: unit.unitLabel)
        case .reps:
            return SetTableCell(text: "\(set.reps)")
        case .time:
            let seconds = set.durationSeconds ?? 0
            return SetTableCell(text: seconds > 0 ? IOSFormat.hold(seconds) : "—")
        case .rpe:
            return SetTableCell(text: set.rpe.map { IOSFormat.rpe($0) } ?? "—")
        }
    }

    /// "Plan 72.5–75 kg · 6 · RPE 6": the plan's values in the card's column order.
    /// "Plan 72.5–75 kg · 6 · RPE 8"; with a `lastRange` that differs (later sets planned
    /// lighter, issue #1091) the weight runs from the first set's range to the last one's:
    /// "Plan 72.5–75 → 67.5–70 kg · 6 · RPE 8".
    private func planNote(
        _ plan: SetPlan, range: WeightSuggestion.Range?, lastRange: WeightSuggestion.Range? = nil
    ) -> String {
        let parts: [String] = columns.compactMap { column in
            let cell = plannedCell(column, plan: plan, range: range)
            guard cell.text != "—" else { return nil }
            var text = cell.text
            if column == .weight, let lastRange, lastRange != range {
                text += " → " + plannedCell(column, plan: plan, range: lastRange).text
            }
            let value = [text, cell.unit].compactMap { $0 }.joined(separator: "\u{202F}")
            return column == .rpe ? String(localized: "RPE \(value)") : value
        }
        return String(localized: "Plan \(parts.joined(separator: " · "))")
    }

    // MARK: - Short form

    private func text(_ form: SetTable.ShortForm) -> String {
        switch form {
        case let .topSet(sets, reps, weight):
            return "\(sets) × \(reps) @ \(IOSFormat.weight(weight, unit: unit)) \(unit.unitLabel)"
        case let .setsReps(sets, reps):
            return "\(sets) × \(reps)"
        case let .setsTime(sets, seconds):
            return "\(sets) × \(IOSFormat.hold(seconds))"
        case let .sets(count):
            return CountText.sets(count)
        }
    }
}
