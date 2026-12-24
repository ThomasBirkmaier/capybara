import CapybaraTraining
import Foundation

/// The block review (Block-Bilanz): plan against what was done, week by week and per exercise.
extension ExchangeQueries {

    /// What one exercise planned and did across a block.
    struct ExerciseTally {
        var id: UUID
        var name: String
        var kind: String
        var plannedSets = 0
        /// Testing round 2: the planned sets of the days up to today, for a running block.
        var dueSets = 0
        var performedSets = 0
        var skippedSets = 0
        var plannedRpe: [Double] = []
        var loggedRpe: [Double] = []
        /// Logged minus planned RPE of each done set with both.
        var rpeDeltas: [Double] = []
        var tonnage = 0.0
        /// Best reliable e1RM per week, in week order.
        var weeklyBest: [WeekBest] = []
        /// Performed sets with a reliable e1RM (RPE ≥ 7, 1–8 reps).
        var reliableSets = 0
    }

    struct WeekBest {
        var cycleId: UUID
        var week: String
        var kg: Double
    }

    /// `block_review`: the block an argument names (`resolveBlock`), with the signs for a deload
    /// (issue #1074) when it is the default one or the running block: they belong to the block
    /// being trained.
    public func reviewBlock(_ argument: String?) throws(ExchangeError) -> JSONValue {
        let block = try resolveBlock(argument)
        let isDefault = (argument?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty
        return blockReview(block, readiness: isDefault || block.status == .active)
    }

    /// `readiness` adds the signs for a deload as of today (issue #1074): for the running block,
    /// or the one reviewed by default.
    public func blockReview(_ block: ExchangeData.Block, readiness: Bool = false) -> JSONValue {
        let counted = countedDays
        let weeks = block.cycles.map { cycle in weekReview(cycle, counted: counted) }
        let imported = blockWindow(block).map(importedRideSeconds) ?? 0
        let rides = block.cycles.flatMap(\.days).filter { ExchangeData.isRide($0) }.compactMap { $0.cycling?.result }
        let strength = block.cycles.flatMap(\.days).filter { !ExchangeData.isRide($0) && $0.status == .completed }
        let durations = strength.compactMap(\.durationSeconds)
        let notes: [JSONValue] = block.cycles.flatMap(\.days).compactMap { day in
            guard let note = day.note, !note.isEmpty else { return nil }
            return .object(["date": dayLabel(day.date), "note": .string(note)])
        }
        return .compact([
            "block": blockSummary(block),
            "plannedOneRepMaxesKg": plannedOneRepMaxes(block),
            "weeks": .array(weeks),
            "exercises": .array(exerciseTallies(block).map { tallyValues($0, block: block) }),
            "readiness": readiness ? self.readiness() : .null,
            "soFar": block.status == .active ? soFar(block, counted: counted) : .null,
            "strengthSessions": .compact([
                "completed": .integer(strength.count),
                "averageMinutes": .decimal(
                    durations.isEmpty ? nil : (durations.reduce(0, +) / Double(durations.count) / 60).rounded()
                )
            ]),
            "rides": rides.isEmpty ? .null : .compact([
                "completed": .integer(rides.count),
                "minutes": .decimal((rides.reduce(0) { $0 + $1.durationSeconds } / 60).rounded()),
                "kilojoules": .decimal(rides.compactMap(\.kilojoules).reduce(0, +).rounded())
            ]),
            "importedRideMinutes": imported > 0 ? .decimal((imported / 60).rounded()) : .null,
            "missedByWeekday": missedByWeekday(block, counted: counted),
            "dayNotes": notes.isEmpty ? .null : .array(notes),
            "source": source
        ])
    }

    private func plannedOneRepMaxes(_ block: ExchangeData.Block) -> JSONValue {
        guard let values = block.plannedOneRepMaxes, !values.isEmpty else { return .null }
        var named: [String: JSONValue] = [:]
        for (id, kg) in values {
            named[data.exerciseName(UUID(uuidString: id)) ?? id] = .decimal(kg)
        }
        return .object(named)
    }

    private func weekReview(_ cycle: ExchangeData.Cycle, counted: [PlacedDay]) -> JSONValue {
        let slots = cycle.days.flatMap { $0.exercises ?? [] }
        let planned = slots.reduce(0) { $0 + $1.plan.count }
        let performedSets = slots.flatMap { data.loggedSets($0) }.filter { ExchangeData.isPerformed($0) }
        let deltas = slots.flatMap { slot in
            Self.rpeDeltas(
                planned: data.plannedSets(slot), done: data.loggedSets(slot).filter(ExchangeData.isPerformed)
            )
        }
        let week = counted.filter { $0.cycle.id == cycle.id }
        let missed = week.filter(isMissed).count
        let plannedInCycle = cycle.days.filter { $0.status == .planned }.count
        let dropped = plannedInCycle - week.filter { $0.day.status == .planned }.count
        let rpes = cycle.days.filter { $0.status == .completed }.compactMap { $0.cycling?.result?.rpe }
        return .compact([
            "name": .string(cycle.name),
            "start": cycle.days.map(\.date).min().map(dayLabel) ?? .null,
            "deload": cycle.deload == true ? .bool(true) : .null,
            "days": dayCounts(cycle.days),
            "missed": .integer(missed > 0 ? missed : nil),
            "dropped": .integer(dropped > 0 ? dropped : nil),
            "plannedSets": .integer(planned),
            "performedSets": .integer(performedSets.count),
            // Issue #1117: how hard the week ran against its plan, and the rides' RPE.
            "rpeDeltaAvg": Self.tenth(Self.mean(deltas)),
            "rideRpeAvg": Self.tenth(Self.mean(rpes))
        ])
    }

    /// The missed and skipped sessions of a block by weekday, for a pattern (`Tue 3`).
    private func missedByWeekday(_ block: ExchangeData.Block, counted: [PlacedDay]) -> JSONValue {
        var counts: [Int: Int] = [:]
        for placed in counted where placed.block.id == block.id
            && (placed.day.status == .skipped || isMissed(placed)) {
            counts[calendar.component(.weekday, from: placed.day.date), default: 0] += 1
        }
        guard !counts.isEmpty else { return .null }
        let order = [2, 3, 4, 5, 6, 7, 1]
        var result: [String: JSONValue] = [:]
        for weekday in order { if let count = counts[weekday] { result[weekdayName(weekday)] = .integer(count) } }
        return .object(result)
    }

    /// Per performed exercise (substitutes count as themselves), in first-use order.
    func exerciseTallies(_ block: ExchangeData.Block) -> [ExerciseTally] {
        var order: [UUID] = []
        var tallies: [UUID: ExerciseTally] = [:]
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        for cycle in block.cycles {
            for day in cycle.days {
                for slot in day.exercises ?? [] {
                    guard let id = ExchangeData.performedExerciseId(slot) else { continue }
                if tallies[id] == nil {
                    order.append(id)
                    let exercise = data.exercise(id: id)
                    tallies[id] = ExerciseTally(
                        id: id, name: exercise?.name ?? slot.name ?? id.uuidString, kind: exercise?.kindRaw ?? ""
                    )
                }
                    tallies[id]?.add(slot, cycle: cycle, data: data)
                    guard day.date < tomorrow || day.status != .planned else { continue }
                    tallies[id]?.dueSets += data.plannedSets(slot).count
                }
            }
        }
        return order.compactMap { tallies[$0] }
    }

    private func tallyValues(_ tally: ExerciseTally, block: ExchangeData.Block) -> JSONValue {
        func mean(_ values: [Double]) -> Double? {
            values.isEmpty ? nil : ((values.reduce(0, +) / Double(values.count)) * 10).rounded() / 10
        }
        return .compact([
            "name": .string(tally.name),
            "kind": .string(tally.kind),
            "plannedSets": .integer(tally.plannedSets),
            "plannedSetsDue": block.status == .active && tally.dueSets != tally.plannedSets
                ? .integer(tally.dueSets) : .null,
            "performedSets": .integer(tally.performedSets),
            "skippedSets": tally.skippedSets > 0 ? .integer(tally.skippedSets) : .null,
            "plannedRpeAvg": .decimal(mean(tally.plannedRpe)),
            "loggedRpeAvg": .decimal(mean(tally.loggedRpe)),
            "rpeDeltaAvg": .decimal(mean(tally.rpeDeltas)),
            "tonnageKg": tally.tonnage > 0 ? .decimal(tally.tonnage.rounded()) : .null,
            // Issue #1074: a main lift's change is its running estimate after its first and its
            // last measured day of the block, as on the app's block page; the week bests beside it.
            "estimate": liftEstimate(tally, block: block),
            "e1rmFirstWeekKg": .decimal(tally.weeklyBest.first?.kg),
            "e1rmLastWeekKg": .decimal(tally.weeklyBest.last?.kg),
            "e1rmBestKg": .decimal(tally.weeklyBest.map(\.kg).max()),
            "e1rmByWeek": tally.weeklyBest.isEmpty ? .null
                : .array(tally.weeklyBest.map { .object(["week": .string($0.week), "kg": .decimal($0.kg)]) }),
            "reliableSets": tally.reliableSets > 0 ? .integer(tally.reliableSets) : .null,
            "variation": variationFactor(tally, block: block)
        ])
    }

    private func liftEstimate(_ tally: ExerciseTally, block: ExchangeData.Block) -> JSONValue {
        guard let lift = data.exercise(id: tally.id), hasRunningEstimate(lift),
              let change = estimateChange(
                estimateStates(lift), liftId: lift.id, days: block.cycles.flatMap(\.days)
              ) else { return .null }
        return json(change)
    }

    /// Issue #603: for a variation, its current 1RM factor next to the one its logged sets imply —
    /// the mean of the weekly best e1RMs over the base lift's 1RM (the block's frozen value, else the
    /// current one). Lets Claude propose an `exerciseAdjustments` entry; null for other exercises.
    /// Only a `loaded` variation logs its full weight, so only it gets an observed factor (a
    /// `bodyweightPlus` set logs just the added kg).
    private func variationFactor(_ tally: ExerciseTally, block: ExchangeData.Block) -> JSONValue {
        guard let exercise = data.exercise(id: tally.id), exercise.kind == .variation,
              let baseId = exercise.baseExerciseId else { return .null }
        let frozen = block.plannedOneRepMaxes?.first { UUID(uuidString: $0.key) == baseId }?.value
        let baseKg = frozen ?? data.oneRepMaxes[baseId]?.kg
        let bests = tally.weeklyBest.map(\.kg)
        var observed: Double?
        let loaded = (SetLoad(rawValue: exercise.loadRaw) ?? .default(for: .variation)) == .loaded
        if loaded, let baseKg, baseKg > 0, !bests.isEmpty {
            observed = ((bests.reduce(0, +) / Double(bests.count) / baseKg) * 100).rounded() / 100
        }
        let learned = data.learnedFactors[exercise.id]
        return .compact([
            "baseExercise": .text(data.exerciseName(baseId)),
            "baseOneRepMaxKg": .decimal(baseKg),
            "oneRepMaxFactor": .decimal(exercise.oneRepMaxFactor),
            "observedFactor": .decimal(observed),
            // Issue #735: the factor learned from all of the variation's sets against the base
            // lift's running estimate, its measured days and the app's proposal when one is due.
            "learnedFactor": .decimal(learned.map { ($0.factor * 100).rounded() / 100 }),
            "learnedFactorDays": .integer(learned?.measuredDays),
            "proposedFactor": .decimal(learned?.proposed)
        ])
    }
}

extension ExchangeQueries.ExerciseTally {
    mutating func add(_ slot: ExchangeData.Slot, cycle: ExchangeData.Cycle, data: ExchangeData) {
        let planned = data.plannedSets(slot)
        let logged = data.loggedSets(slot)
        plannedSets += planned.count
        let performed = logged.filter { ExchangeData.isPerformed($0) }
        performedSets += performed.count
        skippedSets += logged.filter { $0.flag("skipped") }.count
        // The plan of the sets that were done (CR23): sets left out or still ahead would shift the
        // planned mean. RPE 0 means "no RPE" (e.g. history imported without one; review L4).
        for set in performed {
            guard let plan = ExchangeQueries.plannedRow(for: set, in: planned)?.double("rpe"), plan > 0
            else { continue }
            plannedRpe.append(plan)
            if let rpe = set.double("rpe"), rpe > 0 { rpeDeltas.append(rpe - plan) }
        }
        loggedRpe += performed.compactMap { $0.double("rpe") }.filter { $0 > 0 }
        let performedId = ExchangeData.performedExerciseId(slot)
        // A pull-up's added weight is no tonnage (review finding 36).
        if data.isLoaded(performedId) {
            tonnage += performed.reduce(0.0) { $0 + ($1.double("weightKg") ?? 0) * Double($1.int("reps") ?? 0) }
        }
        let estimates = performed.compactMap { data.reliableEstimate($0, exerciseId: performedId) }
        reliableSets += estimates.count
        guard let best = estimates.max() else { return }
        let rounded = (best * 10).rounded() / 10
        if let last = weeklyBest.last, last.cycleId == cycle.id {
            weeklyBest[weeklyBest.count - 1].kg = max(last.kg, rounded)
        } else {
            weeklyBest.append(ExchangeQueries.WeekBest(cycleId: cycle.id, week: cycle.name, kg: rounded))
        }
    }
}
