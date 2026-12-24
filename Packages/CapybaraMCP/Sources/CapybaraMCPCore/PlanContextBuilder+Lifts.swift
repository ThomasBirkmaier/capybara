import CapybaraTraining
import Foundation

/// Issue #1075: the main lifts of a plan in kg — the start 1RM against the running estimate and
/// the weight of each set, read through the 1RM and the lift's load curve as the app suggests it.
extension PlanContextBuilder {

    /// A strength day the plan writes, for the weights of its main-lift sets.
    struct LiftDay {
        var week: String
        var date: Date
        var slots: [InterchangePlan.Slot]
    }

    /// The start 1RMs of a block plan and the table that shows them.
    struct StartOneRepMaxes {
        var table: JSONValue
        /// By `liftKey`.
        var values: [String: Double]
        /// Issue #1140: the planned main lifts whose estimate is stale, as a sentence; null without.
        var stale: JSONValue = .null
    }

    /// The key of a slot's exercise: `id:` and its uuid, or `new:` and its key.
    static func liftKey(exerciseId: UUID?, newExerciseKey: String?) -> String? {
        if let exerciseId { return "id:" + exerciseId.uuidString }
        return newExerciseKey.map { "new:" + $0 }
    }

    /// Whether a slot plans a main lift, and its name.
    func mainLiftName(_ slot: InterchangePlan.Slot) -> String? {
        if let id = slot.exerciseId {
            guard let exercise = data.exercise(id: id), exercise.kind == .mainLift else { return nil }
            return exercise.name
        }
        guard let key = slot.newExerciseKey, let definition = newExercises[key], definition.kind == .mainLift
        else { return nil }
        return definition.name
    }

    /// Each main lift the plan trains with the 1RM the block starts from (the plan's, else the one
    /// in Settings valid on the first day) against the running estimate and its spread (80 %).
    func startOneRepMaxes(
        _ plan: InterchangePlan, library: InterchangePlanLibrary, from start: Date
    ) -> StartOneRepMaxes {
        var values: [String: Double] = [:]
        for (id, kg) in library.oneRepMaxes(on: start, calendar: calendar) {
            values["id:" + id.uuidString] = kg
        }
        var fromPlan: Set<String> = []
        for entry in plan.block.startOneRepMaxes ?? [] {
            guard let key = Self.liftKey(exerciseId: entry.exerciseId, newExerciseKey: entry.newExerciseKey)
            else { continue }
            values[key] = entry.valueKg
            fromPlan.insert(key)
        }
        let slots = plan.weeks.flatMap(\.days).flatMap { $0.exercises ?? [] }
        let table = oneRepMaxTable(slots) { key in
            values[key].map { ($0, fromPlan.contains(key) ? "plan" : "settings") }
        }
        return StartOneRepMaxes(table: table.table, values: values, stale: table.stale)
    }

    /// Issue #1140: a revision's main lifts against the block's frozen 1RMs (`startFrom` block; a
    /// lift the block froze none for counts at Settings'), which a revision never changes.
    func revisionOneRepMaxes(_ days: [LiftDay], block: ExchangeData.Block?) -> StartOneRepMaxes {
        let values = blockOneRepMaxes(block)
        let frozen = Set((block?.plannedOneRepMaxes ?? [:]).keys.compactMap { UUID(uuidString: $0) }
            .map { "id:" + $0.uuidString })
        let table = oneRepMaxTable(days.flatMap(\.slots)) { key in
            values[key].map { ($0, frozen.contains(key) ? "block" : "settings") }
        }
        return StartOneRepMaxes(table: table.table, values: values, stale: table.stale)
    }

    /// The 1RM table over the main lifts `slots` train, each with its start (`start` by `liftKey`:
    /// the kg and where it comes from) against the running estimate, its spread and, since #1140,
    /// its last measured day and whether it is stale; with the sentence naming the stale ones.
    private func oneRepMaxTable(
        _ slots: [InterchangePlan.Slot], start: (String) -> (kg: Double, from: String)?
    ) -> (table: JSONValue, stale: JSONValue) {
        let estimates = Dictionary(
            (data.context.focus?.standing ?? []).compactMap { entry in entry.exerciseId.map { ($0, entry) } },
            uniquingKeysWith: { first, _ in first }
        )
        let queries = ExchangeQueries(data: data, calendar: calendar, now: now)
        let ages = queries.estimateAges()
        // Testing round 2: a main lift trained only through a variation (Sumo for Deadlift) still
        // gets its row, with the variations that train it under `via`.
        var lifts: [(lift: TrainedLift, via: [String])] = []
        for slot in slots {
            guard let trained = trainedMainLift(slot) else { continue }
            if let index = lifts.firstIndex(where: { $0.lift.key == trained.lift.key }) {
                if let via = trained.via, !lifts[index].via.contains(via) { lifts[index].via.append(via) }
            } else {
                lifts.append((trained.lift, trained.via.map { [$0] } ?? []))
            }
        }
        let rows: [[JSONValue]] = lifts.map { entry in
            let estimate = entry.lift.exerciseId.flatMap { estimates[$0] }
            let age = entry.lift.exerciseId.flatMap { ages[$0] }
            let begin = start(entry.lift.key)
            return Self.oneRepMaxRow(
                name: entry.lift.name, start: begin?.kg, from: begin?.from,
                estimate: estimate?.now, band: estimate?.nowBand
            ) + [
                entry.via.isEmpty ? .null : .string(entry.via.joined(separator: ", ")),
                .text(age?.lastMeasured.map { ExchangeDates.day($0, calendar: calendar) }),
                age?.isStale == true ? .bool(true) : .null
            ]
        }
        let table = rows.isEmpty ? JSONValue.null : ExchangeQueries.table(columns: Self.oneRepMaxColumns, rows: rows)
        let planned = Set(lifts.compactMap(\.lift.exerciseId))
        return (table, .text(queries.staleHint(queries.staleEstimates(for: planned))))
    }

    private static func oneRepMaxRow(
        name: String, start: Double?, from: String?, estimate: Double?, band: Double?
    ) -> [JSONValue] {
        var difference: JSONValue = .null
        var within: JSONValue = .null
        if let start, let estimate, estimate > 0 {
            difference = .decimal(((start / estimate - 1) * 1000).rounded() / 10)
            if let band { within = .bool(abs(start - estimate) <= band) }
        }
        return [
            .string(name), .decimal(start), start == nil ? .null : .text(from),
            .decimal(estimate), .decimal(band), difference, within
        ]
    }

    /// The 1RMs a running block's days are planned against: its frozen ones, else Settings'.
    func blockOneRepMaxes(_ block: ExchangeData.Block?) -> [String: Double] {
        var values: [String: Double] = [:]
        for (id, value) in data.oneRepMaxes { values["id:" + id.uuidString] = value.kg }
        for (key, kg) in block?.plannedOneRepMaxes ?? [:] {
            guard let id = UUID(uuidString: key) else { continue }
            values["id:" + id.uuidString] = kg
        }
        return values
    }

    /// Each main-lift and variation set of the written strength days (issue #1117: variations too,
    /// at their base lift's 1RM × their factor, the plan's new factor when it sets one), equal sets
    /// of equal weight in a row as one line: reps, RPE (null on a lighter row without one) and the
    /// weight in kg (`weighedSlots`). Null without such sets.
    func liftSets(_ days: [LiftDay], oneRepMaxes: [String: Double]) -> JSONValue {
        var rows: [[JSONValue]] = []
        for day in days.sorted(by: { $0.date < $1.date }) {
            for (slot, weights) in weighedSlots(day, oneRepMaxes: oneRepMaxes) {
                guard let lift = liftName(slot) else { continue }
                for group in Self.groups(slot.sets, weights: weights) {
                    rows.append([
                        .string(day.week), .string(ExchangeDates.day(day.date, calendar: calendar)), .string(lift.name),
                        .integer(group.count), .integer(group.set.reps),
                        group.set.rpe > 0 ? .decimal(group.set.rpe) : .null,
                        .decimal(group.weight), .string(lift.kind),
                        lift.kind == "variation" ? .text(baseMainLift(slot)?.name) : .null
                    ])
                }
            }
        }
        guard !rows.isEmpty else { return .null }
        return ExchangeQueries.table(columns: Self.liftSetColumns, rows: rows)
    }

    /// The slots of `day` with each row's weight in kg: the plan's own, else 1RM × the share of
    /// the lift's load curve for those reps at that RPE after the sets of the same exercise
    /// before it that day that carry a target RPE (issue #1091: a later set at the same RPE is
    /// lighter; a row without RPE tires nothing), rounded to the lift's own weight step (0.5 kg
    /// without one; the app rounds to the step in Settings).
    private func weighedSlots(
        _ day: LiftDay, oneRepMaxes: [String: Double]
    ) -> [(slot: InterchangePlan.Slot, weights: [Double?])] {
        var before: [String: Int] = [:]
        var result: [(slot: InterchangePlan.Slot, weights: [Double?])] = []
        for slot in day.slots {
            let key = Self.liftKey(exerciseId: slot.exerciseId, newExerciseKey: slot.newExerciseKey)
            var done = key.flatMap { before[$0] } ?? 0
            let oneRepMax = self.oneRepMax(slot, key: key, in: oneRepMaxes)
            var weights: [Double?] = []
            for set in slot.sets {
                weights.append(weight(set, oneRepMax: oneRepMax, exerciseId: slot.exerciseId, priorSets: done))
                if set.rpe > 0 { done += 1 }
            }
            if let key { before[key] = done }
            result.append((slot, weights))
        }
        return result
    }

    struct TrainedLift {
        var name: String
        var key: String
        var exerciseId: UUID?
    }

    /// The main lift a slot trains: its own exercise when that is one, else a variation's base
    /// main lift, with the variation's name as `via`.
    func trainedMainLift(_ slot: InterchangePlan.Slot) -> (lift: TrainedLift, via: String?)? {
        if let name = mainLiftName(slot),
           let key = Self.liftKey(exerciseId: slot.exerciseId, newExerciseKey: slot.newExerciseKey) {
            return (TrainedLift(name: name, key: key, exerciseId: slot.exerciseId), nil)
        }
        guard let variation = liftName(slot), variation.kind == "variation",
              let base = baseMainLift(slot) else { return nil }
        return (base, variation.name)
    }

    /// A variation's base exercise when that is a main lift, from the library or the plan's new ones.
    func baseMainLift(_ slot: InterchangePlan.Slot) -> TrainedLift? {
        var baseId = slot.exerciseId.flatMap { data.exercise(id: $0)?.baseExerciseId }
        var baseKey: String?
        if let key = slot.newExerciseKey, let definition = newExercises[key] {
            baseId = definition.oneRepMaxBaseExerciseId
            baseKey = definition.oneRepMaxBaseNewExerciseKey
        }
        if let baseId, let base = data.exercise(id: baseId), base.kind == .mainLift {
            return TrainedLift(name: base.name, key: "id:" + baseId.uuidString, exerciseId: baseId)
        }
        if let baseKey, let definition = newExercises[baseKey], definition.kind == .mainLift {
            return TrainedLift(name: definition.name, key: "new:" + baseKey, exerciseId: nil)
        }
        return nil
    }

    /// A main lift's or a variation's name and kind (`main` or `variation`); nil for other slots.
    func liftName(_ slot: InterchangePlan.Slot) -> (name: String, kind: String)? {
        if let name = mainLiftName(slot) { return (name, "main") }
        if let id = slot.exerciseId, let exercise = data.exercise(id: id), exercise.baseExerciseId != nil,
           exercise.kind == .variation, data.isLoaded(id) {
            return (exercise.name, "variation")
        }
        if let key = slot.newExerciseKey, let definition = newExercises[key], definition.kind == .variation,
           definition.oneRepMaxBaseExerciseId != nil || definition.oneRepMaxBaseNewExerciseKey != nil {
            return (definition.name, "variation")
        }
        return nil
    }

    /// The 1RM a slot's sets are planned from: its own in `oneRepMaxes`, else for a variation its
    /// base lift's × its factor (the plan's new one first).
    private func oneRepMax(_ slot: InterchangePlan.Slot, key: String?, in oneRepMaxes: [String: Double]) -> Double? {
        if let key, let own = oneRepMaxes[key] { return own }
        if let id = slot.exerciseId, let exercise = data.exercise(id: id), let base = exercise.baseExerciseId {
            let factor = factorChanges[id] ?? exercise.oneRepMaxFactor
            guard let factor, factor > 0, let baseKg = oneRepMaxes["id:" + base.uuidString] else { return nil }
            return baseKg * factor
        }
        guard let key = slot.newExerciseKey, let definition = newExercises[key],
              let factor = definition.oneRepMaxFactor, factor > 0,
              let baseKey = Self.liftKey(
                exerciseId: definition.oneRepMaxBaseExerciseId, newExerciseKey: definition.oneRepMaxBaseNewExerciseKey
              ),
              let baseKg = oneRepMaxes[baseKey] else { return nil }
        return baseKg * factor
    }

    /// A row this far or more under the hardest RPE of its slot, before it, reads as a ramp-up.
    static let rampRowRPEGap = 2.0

    /// Issue #1117: main-lift and variation slots whose lighter rows work against the plan. Rows
    /// with an RPE `rampRowRPEGap` or more under the slot's hardest, before it, read as a ramp-up
    /// but count as sets before, so the app plans the work sets after them lighter (issue #1091);
    /// rows without RPE that aren't lighter than the slot's first work set. A sentence naming the
    /// first few of each, or null.
    func rampRows(_ days: [LiftDay], oneRepMaxes: [String: Double]) -> JSONValue {
        var rated = SlotList()
        var heavy = SlotList()
        for day in days.sorted(by: { $0.date < $1.date }) {
            let date = ExchangeDates.day(day.date, calendar: calendar)
            for (slot, weights) in weighedSlots(day, oneRepMaxes: oneRepMaxes) {
                guard let lift = liftName(slot), let top = slot.sets.map(\.rpe).max(), top > 0 else { continue }
                let ramp = slot.sets.prefix { $0.rpe > 0 && $0.rpe <= top - Self.rampRowRPEGap }.count
                if ramp > 0 { rated.add("\(lift.name) on \(date) (\(ramp) row\(ramp == 1 ? "" : "s"))") }
                guard let work = slot.sets.firstIndex(where: { $0.rpe > 0 }), let workKg = weights[work]
                else { continue }
                let notLighter = zip(slot.sets, weights).filter { set, kg in set.rpe == 0 && (kg ?? 0) >= workKg }.count
                if notLighter > 0 {
                    let rows = "\(notLighter) row\(notLighter == 1 ? "" : "s")"
                    heavy.add("\(lift.name) on \(date) (\(rows), work set \(plain(workKg)) kg)")
                }
            }
        }
        var sentences: [String] = []
        if !rated.found.isEmpty {
            sentences.append(
                "\(rated.subject) with rows well under the slot's top RPE, e.g. \(rated.examples). "
                    + "Every row with an RPE counts as a set before, so the work sets after them are planned lighter. "
                    + "Plan a ramp-up row without \"rpe\" and with its \"weight\" in kg, or leave it out."
            )
        }
        if !heavy.found.isEmpty {
            sentences.append(
                "\(heavy.subject) with rows without RPE that are not lighter than the first work set, "
                    + "e.g. \(heavy.examples). Give them less weight or an RPE."
            )
        }
        return sentences.isEmpty ? .null : .string(sentences.joined(separator: " "))
    }

    private func plain(_ kg: Double) -> String {
        kg.rounded() == kg ? String(Int(kg)) : String(format: "%.1f", kg)
    }

    /// Slots found by one check: how many, and the first three named.
    private struct SlotList {
        var count = 0
        var found: [String] = []

        mutating func add(_ text: String) {
            count += 1
            if found.count < 3 { found.append(text) }
        }

        var subject: String { count == 1 ? "1 slot begins" : "\(count) slots begin" }
        var examples: String { found.joined(separator: ", ") }
    }

    /// The factor each variation gets from the plan's `exerciseAdjustments`.
    static func factorChanges(_ adjustments: [InterchangePlan.ExerciseAdjustment]?) -> [UUID: Double] {
        var result: [UUID: Double] = [:]
        for adjustment in adjustments ?? [] {
            if let factor = adjustment.oneRepMaxFactor { result[adjustment.exerciseId] = factor }
        }
        return result
    }

    /// Equal sets of equal weight in a row.
    struct SetGroup {
        var set: InterchangePlan.PlannedSet
        var weight: Double?
        var count: Int
    }

    /// `sets` with their `weights` (one each) as runs of equal sets and weights.
    static func groups(_ sets: [InterchangePlan.PlannedSet], weights: [Double?]) -> [SetGroup] {
        var groups: [SetGroup] = []
        for (set, weight) in zip(sets, weights) {
            if let last = groups.last, last.set == set, last.weight == weight {
                groups[groups.count - 1].count += 1
            } else {
                groups.append(SetGroup(set: set, weight: weight, count: 1))
            }
        }
        return groups
    }

    private func weight(
        _ set: InterchangePlan.PlannedSet, oneRepMax: Double?, exerciseId: UUID?, priorSets: Int
    ) -> Double? {
        if let weight = set.weight { return weight }
        guard let reps = set.reps else { return nil }
        let step = exerciseId.flatMap { data.exercise(id: $0)?.weightStepKg }.flatMap { $0 > 0 ? $0 : nil }
        return WeightSuggestion.range(
            oneRM: oneRepMax, reps: reps, targetRPE: set.rpe,
            increment: step ?? WeightSuggestion.plateIncrement, curve: data.curve(forExercise: exerciseId),
            priorSets: priorSets
        )?.mid
    }
}
