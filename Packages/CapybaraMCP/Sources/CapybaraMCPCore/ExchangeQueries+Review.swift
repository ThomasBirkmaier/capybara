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
        var performedSets = 0
        var skippedSets = 0
        var plannedRpe: [Double] = []
        var loggedRpe: [Double] = []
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

    public func blockReview(_ block: ExchangeData.Block) -> JSONValue {
        let weeks = block.cycles.map { cycle in weekReview(cycle) }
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

    private func weekReview(_ cycle: ExchangeData.Cycle) -> JSONValue {
        let slots = cycle.days.flatMap { $0.exercises ?? [] }
        let planned = slots.reduce(0) { $0 + $1.plan.count }
        let performed = slots.flatMap { data.loggedSets($0) }.filter { ExchangeData.isPerformed($0) }.count
        return .compact([
            "name": .string(cycle.name),
            "start": cycle.days.map(\.date).min().map(dayLabel) ?? .null,
            "deload": cycle.deload == true ? .bool(true) : .null,
            "days": dayCounts(cycle.days),
            "plannedSets": .integer(planned),
            "performedSets": .integer(performed)
        ])
    }

    /// Per performed exercise (substitutes count as themselves), in first-use order.
    func exerciseTallies(_ block: ExchangeData.Block) -> [ExerciseTally] {
        var order: [UUID] = []
        var tallies: [UUID: ExerciseTally] = [:]
        for cycle in block.cycles {
            for slot in cycle.days.flatMap({ $0.exercises ?? [] }) {
                guard let id = ExchangeData.performedExerciseId(slot) else { continue }
                if tallies[id] == nil {
                    order.append(id)
                    let exercise = data.exercise(id: id)
                    tallies[id] = ExerciseTally(
                        id: id, name: exercise?.name ?? slot.name ?? id.uuidString, kind: exercise?.kindRaw ?? ""
                    )
                }
                tallies[id]?.add(slot, cycle: cycle, data: data)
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
            "performedSets": .integer(tally.performedSets),
            "skippedSets": tally.skippedSets > 0 ? .integer(tally.skippedSets) : .null,
            "plannedRpeAvg": .decimal(mean(tally.plannedRpe)),
            "loggedRpeAvg": .decimal(mean(tally.loggedRpe)),
            "tonnageKg": tally.tonnage > 0 ? .decimal(tally.tonnage.rounded()) : .null,
            "e1rmFirstWeekKg": .decimal(tally.weeklyBest.first?.kg),
            "e1rmLastWeekKg": .decimal(tally.weeklyBest.last?.kg),
            "e1rmBestKg": .decimal(tally.weeklyBest.map(\.kg).max()),
            "e1rmByWeek": tally.weeklyBest.isEmpty ? .null
                : .array(tally.weeklyBest.map { .object(["week": .string($0.week), "kg": .decimal($0.kg)]) }),
            "reliableSets": tally.reliableSets > 0 ? .integer(tally.reliableSets) : .null,
            "variation": variationFactor(tally, block: block)
        ])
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
        // RPE 0 means "no RPE" (e.g. history imported without one); it would pull the mean down (review L4).
        plannedRpe += planned.compactMap { $0.double("rpe") }.filter { $0 > 0 }
        let performed = logged.filter { ExchangeData.isPerformed($0) }
        performedSets += performed.count
        skippedSets += logged.filter { $0.flag("skipped") }.count
        loggedRpe += performed.compactMap { $0.double("rpe") }.filter { $0 > 0 }
        tonnage += performed.reduce(0.0) { $0 + ($1.double("weightKg") ?? 0) * Double($1.int("reps") ?? 0) }
        let performedId = ExchangeData.performedExerciseId(slot)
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
