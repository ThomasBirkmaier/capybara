import Foundation
import SwiftData

/// Issue #516: one edit made to a planned day, recorded so it can be offered for the coming weeks
/// ("Also apply to the coming weeks?"). An edit is replayed as a change, never as the resulting
/// state, so a later week keeps its own progression: "+1 set" adds a set there too, "RPE +0.5"
/// raises that week's RPE by 0.5. Exercises are matched by their catalog id (`Exercise.id`).
nonisolated public enum PlanChange: Equatable, Sendable {
    /// Which value of a set row a step changes.
    public enum Field: Equatable, Sendable {
        case reps, rpe, weight, duration
    }

    /// A new exercise; copied from the source day's planned exercise `plannedID` as it is when
    /// the change is applied.
    case addExercise(plannedID: UUID, exerciseID: UUID)
    case removeExercise(exerciseID: UUID)
    case replaceExercise(from: UUID, to: UUID)
    case addSet(exerciseID: UUID)
    case removeSet(exerciseID: UUID, index: Int)
    case step(exerciseID: UUID, field: Field, index: Int, delta: Int)
    /// The same step on every set of the exercise (the card's one-line "sets × reps @ RPE").
    case stepAll(exerciseID: UUID, field: Field, delta: Int)
    /// The AMRAP flag set on one set, or on every set for a `nil` index (the wheel sheet's
    /// switch). Replayed as the value, not as a flip, so a later week that already matches stays
    /// as it is.
    case setAMRAP(exerciseID: UUID, index: Int?, isOn: Bool)
}

/// The edits of one planning session on a day, in order. Edits to an exercise added in the same
/// session are folded into its add (the add copies the finished exercise), so nothing is applied
/// twice. The fold goes by the planned exercise edited (`PlannedExercise.id`), so an edit of an
/// exercise that was already on the day is kept even when the same catalog exercise was added too.
/// Each edit remembers which of the day's slots of its exercise it was made on
/// (`PlannedExercise.occurrence`), so an exercise planned twice (a top set and a back-off) is
/// changed in the same slot in the coming weeks (review 16).
nonisolated public struct PlanChangeLog: Equatable, Sendable {
    /// One recorded edit and the slot of its exercise it was made on (0 = the first).
    public struct Entry: Equatable, Sendable {
        public let change: PlanChange
        public let occurrence: Int
    }

    public private(set) var entries: [Entry] = []

    public init() {}

    public var changes: [PlanChange] { entries.map(\.change) }

    public var isEmpty: Bool { entries.isEmpty }

    public mutating func clear() { entries.removeAll() }

    /// Records `change`, made on the planned exercise `plannedID` (ignored for an add, which
    /// names its own), the `occurrence`-th slot of its exercise on the day before the change.
    public mutating func record(_ change: PlanChange, on plannedID: UUID? = nil, occurrence: Int = 0) {
        if case .addExercise = change {
            entries.append(Entry(change: change, occurrence: 0))
            return
        }
        guard let plannedID, let index = addIndex(of: plannedID) else {
            entries.append(Entry(change: change, occurrence: occurrence))
            return
        }
        switch change {
        case let .replaceExercise(_, to):
            entries[index] = Entry(change: .addExercise(plannedID: plannedID, exerciseID: to), occurrence: 0)
        case .removeExercise:
            entries.remove(at: index)
        default:
            break
        }
    }

    private func addIndex(of plannedID: UUID) -> Int? {
        entries.lastIndex {
            if case let .addExercise(id, _) = $0.change { return id == plannedID }
            return false
        }
    }
}

/// Replays a day's `PlanChangeLog` onto the same day of the coming weeks.
@MainActor
public enum PlanPropagation {

    /// What the replay needs besides the log, supplied by the planner screen.
    public struct Context {
        /// The catalog exercise for an id (for "replace").
        public var exercise: (UUID) -> Exercise?
        /// The weight step for a planned exercise (its own step or the global one, issue #510).
        public var weightStep: (PlannedExercise) -> Double

        public init(
            exercise: @escaping (UUID) -> Exercise?,
            weightStep: @escaping (PlannedExercise) -> Double
        ) {
            self.exercise = exercise
            self.weightStep = weightStep
        }
    }

    /// The days a change to `day` is offered for: the same strength session
    /// (`WeekCounterpart.strengthDay`) of every later week of the block that
    /// holds no training record. Rides and trained days are never touched.
    public static func targetDays(after day: TrainingDay) -> [TrainingDay] {
        guard !day.isCycling, let cycle = day.cycle, let block = cycle.block else { return [] }
        return block.sortedCycles
            .filter { $0.sortOrder > cycle.sortOrder }
            .compactMap { WeekCounterpart.strengthDay(matching: day, in: $0) }
            .filter { !$0.hasTrainingRecord }
    }

    /// Applies `log` to every target day of `source` and saves once. Returns how many days
    /// changed. An edit that doesn't fit a day (the exercise isn't there, the set doesn't exist)
    /// is skipped for that day.
    @discardableResult
    public static func apply(
        _ log: PlanChangeLog, from source: TrainingDay, context: ModelContext, using helpers: Context
    ) -> Int {
        guard !log.isEmpty else { return 0 }
        var changedDays = 0
        for target in targetDays(after: source) {
            var changed = false
            for entry in log.entries {
                let fitted = apply(entry, to: target, from: source, context: context, helpers)
                changed = changed || fitted
            }
            if changed { changedDays += 1 }
        }
        context.saveChanges()
        return changedDays
    }

    /// Applies one change to one day; false when it didn't fit.
    private static func apply(
        _ entry: PlanChangeLog.Entry, to day: TrainingDay, from source: TrainingDay,
        context: ModelContext, _ helpers: Context
    ) -> Bool {
        let change = entry.change
        switch change {
        case let .addExercise(plannedID, exerciseID):
            // An exercise the day already has as often as the edited day isn't added again; one
            // planned once more there (a back-off next to the top set) is (review 16).
            guard slots(of: exerciseID, in: day).count < slots(of: exerciseID, in: source).count,
                  let original = source.exercises.first(where: { $0.id == plannedID }) else { return false }
            copy(original, to: day, context: context)
            return true
        case let .removeExercise(id):
            guard let planned = slot(id, entry.occurrence, in: day) else { return false }
            day.exercises.removeAll { $0.id == planned.id }
            context.delete(planned)
            return true
        case let .replaceExercise(from, to):
            guard let planned = slot(from, entry.occurrence, in: day), let replacement = helpers.exercise(to) else {
                return false
            }
            PlanSlotEdit.applyReplacement(planned, with: replacement, context: context)
            return true
        case let .addSet(id), let .removeSet(id, _), let .step(id, _, _, _), let .stepAll(id, _, _),
             let .setAMRAP(id, _, _):
            guard let planned = slot(id, entry.occurrence, in: day),
                  let updated = setPlans(after: change, on: planned, helpers) else { return false }
            PlanSlotEdit.updateSetPlans(planned, to: updated, context: context)
            return true
        }
    }

    /// The set rows of `planned` after a set-level change; nil when it doesn't fit (no such set).
    private static func setPlans(
        after change: PlanChange, on planned: PlannedExercise, _ helpers: Context
    ) -> [SetPlan]? {
        let plans = planned.resolvedSetPlans
        switch change {
        case .addSet:
            return PlanEditor.addingSet(to: plans, base: planned.baseSetPlan)
        case let .removeSet(_, index):
            // The same row where it exists, else the last one: "one set fewer" still holds.
            let row = plans.indices.contains(index) ? index : plans.count - 1
            return PlanEditor.removingSet(from: plans, at: row)
        case let .step(_, field, index, delta):
            return stepped(planned, field: field, index: index, delta: delta, helpers)
        case let .stepAll(_, field, delta):
            return steppingAll(planned, field: field, delta: delta, weightStep: helpers.weightStep(planned))
        case let .setAMRAP(_, index, isOn):
            return PlanEditor.settingAMRAP(in: plans, at: index, to: isOn)
        case .addExercise, .removeExercise, .replaceExercise:
            return nil
        }
    }

    /// `field` stepped by `delta` on every set of `planned`, weights by `weightStep`; nil without
    /// sets. Shared with the planner's one-line card so both step the same way.
    public static func steppingAll(
        _ planned: PlannedExercise, field: PlanChange.Field, delta: Int, weightStep: Double
    ) -> [SetPlan]? {
        var plans = planned.resolvedSetPlans
        guard !plans.isEmpty else { return nil }
        for index in plans.indices {
            if let updated = stepped(plans, field: field, index: index, delta: delta, weightStep: weightStep) {
                plans = updated
            }
        }
        return plans
    }

    private static func stepped(
        _ planned: PlannedExercise, field: PlanChange.Field, index: Int, delta: Int, _ helpers: Context
    ) -> [SetPlan]? {
        stepped(
            planned.resolvedSetPlans, field: field, index: index, delta: delta,
            weightStep: helpers.weightStep(planned)
        )
    }

    private static func stepped(
        _ plans: [SetPlan], field: PlanChange.Field, index: Int, delta: Int, weightStep: Double
    ) -> [SetPlan]? {
        switch field {
        case .reps: return PlanEditor.steppingReps(in: plans, at: index, by: delta)
        case .rpe: return PlanEditor.steppingRPE(in: plans, at: index, by: delta)
        case .duration: return PlanEditor.steppingDuration(in: plans, at: index, by: delta)
        case .weight:
            return PlanEditor.steppingWeight(in: plans, at: index, by: delta, increment: weightStep)
        }
    }

    /// The slots of the catalog exercise `exerciseID` on `day`, in their order.
    private static func slots(of exerciseID: UUID, in day: TrainingDay) -> [PlannedExercise] {
        day.sortedExercises.filter { $0.exercise?.id == exerciseID }
    }

    /// The `occurrence`-th slot of `exerciseID` on `day`; nil when the day has fewer.
    private static func slot(_ exerciseID: UUID, _ occurrence: Int, in day: TrainingDay) -> PlannedExercise? {
        let slots = slots(of: exerciseID, in: day)
        return slots.indices.contains(occurrence) ? slots[occurrence] : nil
    }

    private static func copy(_ original: PlannedExercise, to day: TrainingDay, context: ModelContext) {
        let planned = PlannedExercise()
        planned.exercise = original.exercise
        planned.exerciseNameSnapshot = original.exerciseNameSnapshot
        planned.plannedSets = original.plannedSets
        planned.plannedReps = original.plannedReps
        planned.targetRPE = original.targetRPE
        planned.plannedWeightManual = original.plannedWeightManual
        planned.plannedDurationManual = original.plannedDurationManual
        planned.setPlanOverrides = original.setPlanOverrides
        planned.note = original.note
        planned.sortOrder = (day.sortedExercises.last?.sortOrder ?? -1) + 1
        planned.day = day
        day.exercises.append(planned)
        context.insert(planned)
    }
}
