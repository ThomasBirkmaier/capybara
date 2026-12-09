import Foundation
import SwiftData

/// The 1RMs a past block imported from old records (issue #590) freezes.
///
/// A block created in the app freezes the 1RMs valid at its start, falling back to the earliest
/// recorded one when the start predates them all, so a block planned before the first 1RM entry
/// still gets weights. For a block from 2023 that fallback is a value from its future: its plan
/// line and the 1RMs the Claude export reports for it would show today's strength. So an imported
/// block takes only a recorded 1RM valid on or before its start, and for every 1RM-planned lift
/// without one, an estimate from its own best set (`estimate`).
@MainActor
public enum InterchangeHistoryOneRepMaxes {

    /// The longest set an estimate takes, rated or not. Longer than the 8 reps a live e1RM
    /// trusts (`OneRepMax.reliableEstimateMaximumReps`): for an old block a rough value of its
    /// own time beats none, which would let today's 1RM stand in.
    static let maximumReps = 12

    /// The 1RMs to freeze in `block`: the snapshot valid on or before its start (never a later
    /// one), plus an estimate for each main lift, then each variation, that neither it nor (for
    /// a variation) its base resolves.
    static func pins(for block: TrainingBlock, snapshots: [StrengthSnapshot], calendar: Calendar) -> [UUID: Double] {
        var pins = PhysiologyResolver.snapshot(
            onOrBefore: block.startDate, in: snapshots, calendar: calendar
        )?.oneRepMaxes ?? [:]
        let slots = block.allDays.flatMap(\.exercises)
        var performed: [UUID: (exercise: Exercise, sets: [LoggedSet])] = [:]
        for slot in slots {
            guard let exercise = slot.effectiveExercise, OneRepMax.treatAsMainLift(exercise) else { continue }
            performed[exercise.id, default: (exercise: exercise, sets: [])].sets += slot.performedSets
        }
        // Main lifts first, so a variation whose base got an estimate derives from it.
        let ordered = performed.values.sorted { lhs, rhs in
            (lhs.exercise.kind == .mainLift ? 0 : 1, lhs.exercise.id.uuidString)
                < (rhs.exercise.kind == .mainLift ? 0 : 1, rhs.exercise.id.uuidString)
        }
        for (exercise, sets) in ordered {
            if pins[exercise.id] != nil { continue }
            if let base = exercise.oneRMBaseExerciseId, pins[base] != nil,
               let factor = exercise.oneRMFactor, factor > 0 { continue }
            if let estimated = estimate(sets) { pins[exercise.id] = estimated }
        }
        return pins
    }

    /// The highest 1RM the sets imply, to the nearest 0.5 kg: a set rated at least
    /// `OneRepMax.reliableEstimateMinimumRPE` by its RPE; any other set (old records often
    /// carry no RPE, and an easy set's RPE is the least reliable) as if taken to failure
    /// (RPE 10), which can only underestimate. Sets of more than `maximumReps` reps don't count;
    /// nil without any set to go by. Read on the general chart, not the athlete's `LoadCurve`
    /// (issue #734): the value is stored with the block, and the repair below must give the same
    /// value whenever it runs again.
    static func estimate(_ sets: [LoggedSet]) -> Double? {
        let estimates = sets.compactMap { set -> Double? in
            guard set.weight > 0, set.reps > 0, set.reps <= maximumReps else { return nil }
            let rpe = set.rpe.flatMap { $0 >= OneRepMax.reliableEstimateMinimumRPE ? $0 : nil } ?? RPETable.maxRPE
            return OneRepMax.estimated(weight: set.weight, reps: set.reps, rpe: rpe)
        }
        return estimates.max().map { WeightSuggestion.rounded($0, to: 0.5) }
    }

    // MARK: - One-time repair

    /// Repairs the blocks imported before this rule (issue #590 up to the fix of the data
    /// review's M2): an imported block that starts before the athlete's earliest 1RM entry, and
    /// so froze a 1RM from its future, gets the 1RMs `pins` gives it, and its 1RM-planned rows
    /// the weight that was lifted, as the import now writes them (`setPlan(mirroring:)`).
    ///
    /// Imported blocks are told apart by what the import writes and the app never does
    /// (`isImported`). Repeatable: `pins` gives the same values again, and a block is only
    /// touched where something differs. Returns `true` when the pass ran to completion (also
    /// with nothing to repair), `false` when a fetch failed.
    @discardableResult
    public static func repairImportedBlocks(
        context: ModelContext, calendar: Calendar = .current,
        save: (ModelContext) throws -> Void = { try $0.saveChangesOrThrow() }
    ) -> Bool {
        guard let blocks = try? context.fetch(FetchDescriptor<TrainingBlock>()),
              let snapshots = try? context.fetch(FetchDescriptor<StrengthSnapshot>())
        else { return false }
        var changed = false
        for block in blocks where needsRepair(block, snapshots: snapshots, calendar: calendar) {
            let own = snapshots.filter { $0.profile?.id == block.profile?.id }
            let repaired = pins(for: block, snapshots: own, calendar: calendar)
            if repaired != block.plannedOneRepMaxes {
                block.plannedOneRepMaxes = repaired
                changed = true
            }
            for slot in block.allDays.flatMap(\.exercises) where mirrorWeights(of: slot) {
                changed = true
            }
        }
        // A fix run again after a failed save finds its changes already made but still unsaved:
        // they are saved before it counts as done, or the flag would go on unsaved data.
        guard changed || context.hasChanges else { return true }
        // Issue #894 (review D4): the flag is stamped only once the save went through, so a
        // failed one runs the fix again at the next launch. No rollback: it would also throw
        // away the launch's other pending changes (the profile, the catalog).
        do {
            try save(context)
            return true
        } catch {
            // The changes wait in the context: shown like any other failed save.
            SaveHealth.record(context, succeeded: false)
            return false
        }
    }

    /// Whether `block` is an imported past block that starts before the athlete's earliest 1RM
    /// entry, the only case where the import fell back to a 1RM from the block's future.
    static func needsRepair(_ block: TrainingBlock, snapshots: [StrengthSnapshot], calendar: Calendar) -> Bool {
        guard block.isClosed == true, isImported(block, calendar: calendar) else { return false }
        let own = snapshots.filter { $0.profile?.id == block.profile?.id }
        guard let earliest = own.min(by: { $0.effectiveDate < $1.effectiveDate }) else { return false }
        return block.startDate < calendar.startOfDay(for: earliest.effectiveDate)
    }

    /// Whether `block` came from a history file: no day was started in the app, and every logged
    /// set sits a whole number of minutes from its day's noon, where the import stamps them one
    /// minute apart. A set logged in the app carries its seconds; a time-zone change since the
    /// import only shifts the stamps by whole hours.
    static func isImported(_ block: TrainingBlock, calendar: Calendar) -> Bool {
        let days = block.allDays
        guard !days.isEmpty, days.allSatisfy({ $0.startedAt == nil }) else { return false }
        var setCount = 0
        for day in days {
            let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day.date) ?? day.date
            for set in day.exercises.flatMap(\.loggedSets) {
                guard let completedAt = set.completedAt else { return false }
                let offset = completedAt.timeIntervalSince(noon)
                guard abs(offset) < 86_400, abs(offset.remainder(dividingBy: 60)) < 0.001 else { return false }
                setCount += 1
            }
        }
        return setCount > 0
    }

    /// Gives a 1RM-planned slot's rows the weight of the set performed in that row, the way the
    /// import now mirrors them. Rows without a performed set keep what they have. Returns whether
    /// anything changed.
    @discardableResult
    static func mirrorWeights(of slot: PlannedExercise) -> Bool {
        guard let exercise = slot.exercise, OneRepMax.treatAsMainLift(exercise), exercise.load != .bodyweight
        else { return false }
        let logged = Dictionary(slot.loggedSets.map { ($0.setIndex, $0.weight) }) { first, _ in first }
        let plans = slot.resolvedSetPlans
        let mirrored = plans.enumerated().map { index, plan -> SetPlan in
            var row = plan
            if let weight = logged[index], weight > 0 { row.weight = weight }
            return row
        }
        guard mirrored != plans else { return false }
        slot.updateSetPlans(mirrored)
        return true
    }
}
