import Foundation

/// The plan day's wheel sheet: what the athlete dialled in on the wheels (sets, reps, RPE, weight
/// or hold time), turned into the new set rows in one write, plus the same edit as the step
/// changes "Also apply to the coming weeks?" replays (`PlanChange`, issue #516). The wheels set
/// absolute values; a later week keeps its own progression because the replay carries the
/// difference ("RPE +0.5", "+1 set"), never the value. Pure, so the sheet stays a thin view.
nonisolated public enum PlanWheelEdit {

    /// What the wheels show: one row's targets, or the shared targets of every set together with
    /// the set count.
    public struct Values: Equatable, Sendable {
        public var sets: Int
        public var reps: Int
        public var rpe: Double
        public var weight: Double?
        public var durationSeconds: Double?

        public init(sets: Int, reps: Int, rpe: Double, weight: Double? = nil, durationSeconds: Double? = nil) {
            self.sets = sets
            self.reps = reps
            self.rpe = rpe
            self.weight = weight
            self.durationSeconds = durationSeconds
        }

        /// The wheels' starting values for a row of `plan` on an exercise with `sets` sets.
        public init(plan: SetPlan, sets: Int) {
            self.init(
                sets: sets, reps: plan.reps, rpe: plan.rpe,
                weight: plan.weight, durationSeconds: plan.durationSeconds
            )
        }
    }

    /// Which rows the sheet edits: every set (the card's one line, which also owns the set count)
    /// or one single set.
    public enum Scope: Equatable, Sendable {
        case allSets
        case set(Int)
    }

    public struct Result: Equatable, Sendable {
        public let plans: [SetPlan]
        /// The same edit as replayable changes, in the order they were applied. Empty when the
        /// exercise has no catalog id (nothing to match later weeks by) or nothing changed.
        public let changes: [PlanChange]
    }

    /// The fewest sets an exercise keeps; the "Sets" wheel starts here.
    public static let minSets = 1

    /// Applies `values` to `plans` in `scope`. Only a value that differs from the edited row is
    /// written, so a field the athlete didn't touch keeps whatever the single rows hold. The set
    /// count only changes in `.allSets`: new sets copy the last row (after the edit), surplus
    /// sets go from the end, one always stays. `nil` when `scope` names a row that isn't there.
    public static func apply(
        _ values: Values, to plans: [SetPlan], scope: Scope, exerciseID: UUID?, weightStepKg: Double
    ) -> Result? {
        guard let source = sourceRow(of: plans, in: scope) else { return nil }
        var plans = plans
        let rows: [Int] = switch scope {
        case .allSets: Array(plans.indices)
        case let .set(index): [index]
        }
        let steps = writeFields(values, from: source, into: &plans, rows: rows, weightStepKg: weightStepKg)
        guard let exerciseID else {
            if scope == .allSets { _ = resize(&plans, to: values.sets, exerciseID: nil) }
            return Result(plans: plans, changes: [])
        }
        var changes: [PlanChange] = steps.map { field, delta in
            switch scope {
            case .allSets: PlanChange.stepAll(exerciseID: exerciseID, field: field, delta: delta)
            case let .set(index): PlanChange.step(exerciseID: exerciseID, field: field, index: index, delta: delta)
            }
        }
        if scope == .allSets { changes += resize(&plans, to: values.sets, exerciseID: exerciseID) }
        return Result(plans: plans, changes: changes)
    }

    /// Writes every field whose wheel differs from `source` into `rows` and returns each one's
    /// replay step (none for a change smaller than a step).
    private static func writeFields(
        _ values: Values, from source: SetPlan, into plans: inout [SetPlan], rows: [Int], weightStepKg: Double
    ) -> [(PlanChange.Field, Int)] {
        var steps: [(PlanChange.Field, Int)] = []
        func write(_ field: PlanChange.Field, delta: Int, _ update: (inout SetPlan) -> Void) {
            for index in rows { update(&plans[index]) }
            if delta != 0 { steps.append((field, delta)) }
        }

        // A hold-time row carries no reps (0); untouched, they stay as they are.
        let reps = min(max(values.reps, PlanEditor.repsRange.lowerBound), PlanEditor.repsRange.upperBound)
        if values.reps != source.reps, reps != source.reps {
            write(.reps, delta: reps - source.reps) { $0.reps = reps }
        }

        // RPE "—" (unset) can't be chosen back; a value off the 6–10 scale isn't one to write.
        let rpe = SetWheelOptions.rounded(values.rpe)
        if (RPETable.minRPE...RPETable.maxRPE).contains(rpe), rpe != SetWheelOptions.rounded(source.rpe) {
            write(.rpe, delta: rpeDelta(from: source.rpe, to: rpe)) { $0.rpe = rpe }
        }

        if let weight = values.weight.map({ SetWheelOptions.rounded(max(0, $0)) }),
           weight != SetWheelOptions.rounded(source.weight ?? 0) {
            let delta = weightDelta(from: source.weight ?? 0, to: weight, stepKg: weightStepKg)
            write(.weight, delta: delta) { $0.weight = weight }
        }

        if let duration = values.durationSeconds.map({ max(0, $0) }), duration != (source.durationSeconds ?? 0) {
            let delta = durationDelta(from: source.durationSeconds ?? 0, to: duration)
            write(.duration, delta: delta) { $0.durationSeconds = duration }
        }
        return steps
    }

    /// The set count of `.allSets`: new sets copy the last row, surplus sets go from the end, one
    /// always stays. Returns the matching adds and removes.
    private static func resize(_ plans: inout [SetPlan], to count: Int, exerciseID: UUID?) -> [PlanChange] {
        var changes: [PlanChange] = []
        let target = max(count, minSets)
        while plans.count < target, let last = plans.last {
            plans.append(last)
            if let exerciseID { changes.append(.addSet(exerciseID: exerciseID)) }
        }
        while plans.count > target {
            plans.removeLast()
            if let exerciseID { changes.append(.removeSet(exerciseID: exerciseID, index: plans.count)) }
        }
        return changes
    }

    private static func sourceRow(of plans: [SetPlan], in scope: Scope) -> SetPlan? {
        switch scope {
        case .allSets: plans.first
        case let .set(index): plans.indices.contains(index) ? plans[index] : nil
        }
    }

    /// Half steps from `old` to `new`, from the base 8 when `old` is unset (0) — the same base
    /// `PlanEditor.steppingRPE` replays from.
    static func rpeDelta(from old: Double, to new: Double) -> Int {
        let base = old == 0 ? 8 : old
        return Int(((new - base) / PlanEditor.rpeStep).rounded())
    }

    /// Steps along the plate grid that take `old` to `new` with `TrainingSessionModel.steppedWeight`:
    /// an off-grid `old` snaps onto the grid in the direction of the change first.
    static func weightDelta(from old: Double, to new: Double, stepKg: Double) -> Int {
        guard stepKg > 0 else { return 0 }
        let epsilon = 1e-9
        let target = (new / stepKg).rounded()
        let start = new > old ? (old / stepKg + epsilon).rounded(.down) : (old / stepKg - epsilon).rounded(.up)
        return Int(target - start)
    }

    /// 5 s steps from `old` to `new`; a change smaller than one step (an off-grid imported hold
    /// picked onto the grid next to it) still counts as one, so it isn't lost for later weeks.
    static func durationDelta(from old: Double, to new: Double) -> Int {
        let delta = Int(((new - old) / PlanEditor.durationStepSeconds).rounded())
        guard delta == 0, new != old else { return delta }
        return new > old ? 1 : -1
    }
}
