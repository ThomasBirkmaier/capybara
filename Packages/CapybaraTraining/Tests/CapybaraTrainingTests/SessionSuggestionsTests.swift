import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `SessionSuggestions.previousWeekSet` — the quiet "last week you did…" reference shown next to
/// a live set. Verifies the happy path per measurement axis and every whole-result nil case.
@Suite("SessionSuggestions.previousWeekSet")
@MainActor
struct SessionSuggestionsPreviousWeekTests {

    /// Builds a `context`-inserted block with `weeks` cycles, `daysPerWeek` days each and one
    /// planned exercise per day, then hands the caller a builder to log sets. All cycles share the
    /// same library exercise so identity matching lines up across weeks. `load`/`target` configure
    /// the shared exercise's measurement axes (default: loaded weight × reps, as the original
    /// suite always exercised).
    private func makeBlock(
        weeks: Int, daysPerWeek: Int, load: SetLoad = .loaded, target: SetTarget = .reps,
        in context: ModelContext
    ) -> (block: TrainingBlock, exercise: Exercise) {
        let profile = AthleteProfile()
        context.insert(profile)
        let exercise = Exercise()
        exercise.name = "Squat"
        exercise.profile = profile
        exercise.load = load
        exercise.target = target
        context.insert(exercise)

        let block = TrainingBlock()
        block.profile = profile
        context.insert(block)

        for week in 0..<weeks {
            let cycle = TrainingCycle()
            cycle.name = "W\(week + 1)"
            cycle.sortOrder = week
            cycle.block = block
            block.cycles.append(cycle)
            context.insert(cycle)
            for dayIndex in 0..<daysPerWeek {
                let day = TrainingDay()
                day.sortOrder = dayIndex
                day.cycle = cycle
                cycle.days.append(day)
                context.insert(day)
                let planned = PlannedExercise()
                planned.exercise = exercise
                planned.sortOrder = 0
                planned.plannedSets = 3
                planned.day = day
                day.exercises.append(planned)
                context.insert(planned)
            }
        }
        return (block, exercise)
    }

    /// Appends a logged set to the planned exercise of `cycle`'s day at `dayIndex`.
    @discardableResult
    private func logSet(
        weight: Double = 0, reps: Int = 0, setIndex: Int, rpe: Double? = nil,
        durationSeconds: Double? = nil, cycle: TrainingCycle, dayIndex: Int, in context: ModelContext
    ) -> LoggedSet {
        let planned = cycle.sortedDays[dayIndex].sortedExercises[0]
        let set = LoggedSet()
        set.setIndex = setIndex
        set.reps = reps
        set.weight = weight
        set.rpe = rpe
        set.durationSeconds = durationSeconds
        // Checked off, as the session logs a set (review 20: unchecked reps are the plan's).
        set.completedAt = Date(timeIntervalSince1970: 1_800_000_000)
        set.exercise = planned
        planned.loggedSets.append(set)
        context.insert(set)
        return set
    }

    private func currentSet(cycle: TrainingCycle, dayIndex: Int, setIndex: Int) -> LoggedSet {
        let planned = cycle.sortedDays[dayIndex].sortedExercises[0]
        let set = LoggedSet()
        set.setIndex = setIndex
        set.exercise = planned
        planned.loggedSets.append(set)
        return set
    }

    @Test("loaded counterpart surfaces weight + reps + RPE, duration nil")
    func sr_16115378_ak_fsxx_loadedCounterpartSurfacesWeightRepsRPE() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let (block, _) = makeBlock(weeks: 2, daysPerWeek: 1, in: context)
        let w1 = block.sortedCycles[0]
        let w2 = block.sortedCycles[1]
        logSet(weight: 100, reps: 5, setIndex: 0, rpe: 8, cycle: w1, dayIndex: 0, in: context)

        let w2Set = currentSet(cycle: w2, dayIndex: 0, setIndex: 0)
        let planned = w2.sortedDays[0].sortedExercises[0]
        let result = try #require(SessionSuggestions.previousWeekSet(for: w2Set, exercise: planned))
        #expect(result.weight == 100)
        #expect(result.reps == 5)
        #expect(result.rpe == 8)
        #expect(result.durationSeconds == nil)
    }

    @Test("bodyweight .reps counterpart surfaces reps + RPE, weight nil")
    func sr_16115378_ak_fsxx_bodyweightCounterpartSurfacesRepsRPE() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let (block, _) = makeBlock(weeks: 2, daysPerWeek: 1, load: .bodyweight, target: .reps, in: context)
        let w1 = block.sortedCycles[0]
        let w2 = block.sortedCycles[1]
        logSet(reps: 12, setIndex: 0, rpe: 7, cycle: w1, dayIndex: 0, in: context)

        let w2Set = currentSet(cycle: w2, dayIndex: 0, setIndex: 0)
        let planned = w2.sortedDays[0].sortedExercises[0]
        let result = try #require(SessionSuggestions.previousWeekSet(for: w2Set, exercise: planned))
        #expect(result.weight == nil)
        #expect(result.reps == 12)
        #expect(result.rpe == 7)
        #expect(result.durationSeconds == nil)
    }

    @Test(".time counterpart surfaces duration + RPE, weight and reps nil")
    func sr_16115378_ak_fsxx_timeCounterpartSurfacesDurationRPE() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let (block, _) = makeBlock(weeks: 2, daysPerWeek: 1, load: .bodyweight, target: .time, in: context)
        let w1 = block.sortedCycles[0]
        let w2 = block.sortedCycles[1]
        logSet(setIndex: 0, rpe: 6, durationSeconds: 45, cycle: w1, dayIndex: 0, in: context)

        let w2Set = currentSet(cycle: w2, dayIndex: 0, setIndex: 0)
        let planned = w2.sortedDays[0].sortedExercises[0]
        let result = try #require(SessionSuggestions.previousWeekSet(for: w2Set, exercise: planned))
        #expect(result.weight == nil)
        #expect(result.reps == nil)
        #expect(result.rpe == 6)
        #expect(result.durationSeconds == 45)
    }

    @Test("counterpart without RPE surfaces rpe == nil, rest intact")
    func sr_16115378_ak_fsxx_counterpartWithoutRPE() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let (block, _) = makeBlock(weeks: 2, daysPerWeek: 1, in: context)
        let w1 = block.sortedCycles[0]
        let w2 = block.sortedCycles[1]
        logSet(weight: 100, reps: 5, setIndex: 0, cycle: w1, dayIndex: 0, in: context)

        let w2Set = currentSet(cycle: w2, dayIndex: 0, setIndex: 0)
        let planned = w2.sortedDays[0].sortedExercises[0]
        let result = try #require(SessionSuggestions.previousWeekSet(for: w2Set, exercise: planned))
        #expect(result.weight == 100)
        #expect(result.reps == 5)
        #expect(result.rpe == nil)
    }

    @Test("loaded counterpart with 0 reps surfaces reps == nil, weight intact")
    func sr_16115378_ak_fsxx_loadedCounterpartWithZeroReps() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let (block, _) = makeBlock(weeks: 2, daysPerWeek: 1, in: context)
        let w1 = block.sortedCycles[0]
        let w2 = block.sortedCycles[1]
        // Weight > 0 (not skipped) but reps explicitly 0 — an edge value, not a skip signal for
        // a loaded exercise (`isSkipped` reads weight only).
        logSet(weight: 100, reps: 0, setIndex: 0, rpe: 8, cycle: w1, dayIndex: 0, in: context)

        let w2Set = currentSet(cycle: w2, dayIndex: 0, setIndex: 0)
        let planned = w2.sortedDays[0].sortedExercises[0]
        let result = try #require(SessionSuggestions.previousWeekSet(for: w2Set, exercise: planned))
        #expect(result.weight == 100)
        #expect(result.reps == nil)
        #expect(result.rpe == 8)
    }

    @Test("first week of the block has no previous week → nil")
    func sr_16115378_ak_x2z4_firstWeek() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let (block, _) = makeBlock(weeks: 1, daysPerWeek: 1, in: context)
        let w1 = block.sortedCycles[0]

        let set = currentSet(cycle: w1, dayIndex: 0, setIndex: 0)
        let planned = w1.sortedDays[0].sortedExercises[0]
        #expect(SessionSuggestions.previousWeekSet(for: set, exercise: planned) == nil)
    }

    @Test("skipped loaded set last week (weight 0) → nil")
    func sr_16115378_ak_x2z4_skippedLastWeek() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let (block, _) = makeBlock(weeks: 2, daysPerWeek: 1, in: context)
        let w1 = block.sortedCycles[0]
        let w2 = block.sortedCycles[1]
        logSet(weight: 0, reps: 0, setIndex: 0, cycle: w1, dayIndex: 0, in: context)

        let w2Set = currentSet(cycle: w2, dayIndex: 0, setIndex: 0)
        let planned = w2.sortedDays[0].sortedExercises[0]
        #expect(SessionSuggestions.previousWeekSet(for: w2Set, exercise: planned) == nil)
    }

    @Test("skipped bodyweight .reps set last week (0 reps) → nil")
    func sr_16115378_ak_x2z4_skippedBodyweightLastWeek() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let (block, _) = makeBlock(weeks: 2, daysPerWeek: 1, load: .bodyweight, target: .reps, in: context)
        let w1 = block.sortedCycles[0]
        let w2 = block.sortedCycles[1]
        logSet(reps: 0, setIndex: 0, rpe: 7, cycle: w1, dayIndex: 0, in: context)

        let w2Set = currentSet(cycle: w2, dayIndex: 0, setIndex: 0)
        let planned = w2.sortedDays[0].sortedExercises[0]
        #expect(SessionSuggestions.previousWeekSet(for: w2Set, exercise: planned) == nil)
    }

    @Test("skipped .time set last week (0 duration) → nil")
    func sr_16115378_ak_x2z4_skippedTimeLastWeek() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let (block, _) = makeBlock(weeks: 2, daysPerWeek: 1, load: .bodyweight, target: .time, in: context)
        let w1 = block.sortedCycles[0]
        let w2 = block.sortedCycles[1]
        logSet(setIndex: 0, rpe: 6, durationSeconds: 0, cycle: w1, dayIndex: 0, in: context)

        let w2Set = currentSet(cycle: w2, dayIndex: 0, setIndex: 0)
        let planned = w2.sortedDays[0].sortedExercises[0]
        #expect(SessionSuggestions.previousWeekSet(for: w2Set, exercise: planned) == nil)
    }

    @Test("a set added this week beyond last week's count → nil")
    func sr_16115378_ak_x2z4_extraSetThisWeek() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let (block, _) = makeBlock(weeks: 2, daysPerWeek: 1, in: context)
        let w1 = block.sortedCycles[0]
        let w2 = block.sortedCycles[1]
        // Last week only logged sets 0 and 1.
        logSet(weight: 100, reps: 5, setIndex: 0, cycle: w1, dayIndex: 0, in: context)
        logSet(weight: 100, reps: 5, setIndex: 1, cycle: w1, dayIndex: 0, in: context)

        let extra = currentSet(cycle: w2, dayIndex: 0, setIndex: 2)
        let planned = w2.sortedDays[0].sortedExercises[0]
        #expect(SessionSuggestions.previousWeekSet(for: extra, exercise: planned) == nil)
    }

    @Test("multi-day week matches the same weekly slot")
    func sr_16115378_ak_qww1_matchesSameDaySlot() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let (block, _) = makeBlock(weeks: 2, daysPerWeek: 3, in: context)
        let w1 = block.sortedCycles[0]
        let w2 = block.sortedCycles[1]
        // Distinct weights per day slot last week; the second slot should be picked, not the first.
        logSet(weight: 60, reps: 5, setIndex: 0, cycle: w1, dayIndex: 0, in: context)
        logSet(weight: 80, reps: 5, setIndex: 0, cycle: w1, dayIndex: 1, in: context)

        let w2DaySet = currentSet(cycle: w2, dayIndex: 1, setIndex: 0)
        let planned = w2.sortedDays[1].sortedExercises[0]
        #expect(SessionSuggestions.previousWeekSet(for: w2DaySet, exercise: planned)?.weight == 80)
    }

    @Test("bodyweight + weight counterpart surfaces added weight + reps + RPE (issue #430)")
    func sr_16115378_ak_fsxx_bodyweightPlusCounterpartSurfacesAddedWeight() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let (block, _) = makeBlock(
            weeks: 2, daysPerWeek: 1, load: .bodyweightPlus, target: .reps, in: context
        )
        let w1 = block.sortedCycles[0]
        let w2 = block.sortedCycles[1]
        logSet(weight: 10, reps: 8, setIndex: 0, rpe: 8, cycle: w1, dayIndex: 0, in: context)

        let w2Set = currentSet(cycle: w2, dayIndex: 0, setIndex: 0)
        let planned = w2.sortedDays[0].sortedExercises[0]
        let result = try #require(SessionSuggestions.previousWeekSet(for: w2Set, exercise: planned))
        #expect(result.weight == 10)
        #expect(result.reps == 8)
        #expect(result.rpe == 8)
    }

    @Test("bodyweight + weight counterpart with +0 surfaces weight == nil, reps intact")
    func sr_16115378_ak_fsxx_bodyweightPlusCounterpartWithoutAddedWeight() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let (block, _) = makeBlock(
            weeks: 2, daysPerWeek: 1, load: .bodyweightPlus, target: .reps, in: context
        )
        let w1 = block.sortedCycles[0]
        let w2 = block.sortedCycles[1]
        logSet(weight: 0, reps: 8, setIndex: 0, rpe: 8, cycle: w1, dayIndex: 0, in: context)

        let w2Set = currentSet(cycle: w2, dayIndex: 0, setIndex: 0)
        let planned = w2.sortedDays[0].sortedExercises[0]
        let result = try #require(SessionSuggestions.previousWeekSet(for: w2Set, exercise: planned))
        #expect(result.weight == nil)
        #expect(result.reps == 8)
    }

    @Test("Last week's set comes from the session on the same weekday; a ride before it doesn't shift it")
    func sr_16115378_ak_qww1_sameSessionPastARide() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let (block, _) = makeBlock(weeks: 2, daysPerWeek: 2, in: context)
        let calendar = Calendar.current
        let monday = calendar.date(from: DateComponents(year: 2026, month: 6, day: 1)) ?? Date()
        for (week, cycle) in block.sortedCycles.enumerated() {
            for (index, day) in cycle.sortedDays.enumerated() {
                day.date = calendar.date(byAdding: .day, value: 7 * week + 2 * index, to: monday) ?? monday
            }
        }
        let w1 = block.sortedCycles[0]
        let w2 = block.sortedCycles[1]
        logSet(weight: 60, reps: 5, setIndex: 0, cycle: w1, dayIndex: 0, in: context)
        logSet(weight: 80, reps: 5, setIndex: 0, cycle: w1, dayIndex: 1, in: context)
        let wednesday = w2.sortedDays[1]
        let ride = TrainingDay()
        ride.sessionType = .cycling
        ride.date = calendar.date(byAdding: .day, value: 7, to: monday) ?? monday
        ride.sortOrder = -1
        ride.cycle = w2
        w2.days.append(ride)
        context.insert(ride)
        #expect(w2.sortedDays[2].id == wednesday.id)

        let planned = wednesday.sortedExercises[0]
        let set = LoggedSet()
        set.setIndex = 0
        set.exercise = planned
        planned.loggedSets.append(set)
        #expect(SessionSuggestions.previousWeekSet(for: set, exercise: planned)?.weight == 80)

        // Moved to Thursday: no session on its weekday, the same place among the strength days.
        wednesday.date = calendar.date(byAdding: .day, value: 10, to: monday) ?? monday
        #expect(SessionSuggestions.previousWeekSet(for: set, exercise: planned)?.weight == 80)
    }
}

/// `SessionSuggestions.range` — the per-set 1RM-derived weight-range suggestion. `range` only
/// reads its explicit parameters (no `.day` traversal), but fixtures still wire a full
/// profile → block → cycle → day chain to mirror how a `PlannedExercise` normally lives.
@Suite("SessionSuggestions.range")
@MainActor
struct SessionSuggestionsRangeTests {

    /// A profile-owned `TrainingBlock → TrainingCycle → TrainingDay` chain, all context-inserted.
    private func makeDay(profile: AthleteProfile, in context: ModelContext) -> TrainingDay {
        let block = TrainingBlock()
        block.profile = profile
        context.insert(block)
        let cycle = TrainingCycle()
        cycle.block = block
        context.insert(cycle)
        let day = TrainingDay()
        day.cycle = cycle
        context.insert(day)
        return day
    }

    /// Inserts a planned exercise wired to `exercise` and `day`.
    private func makePlanned(
        exercise: Exercise, sets: Int, reps: Int, rpe: Double, sortOrder: Int,
        day: TrainingDay, in context: ModelContext
    ) -> PlannedExercise {
        let planned = PlannedExercise()
        planned.exercise = exercise
        planned.plannedSets = sets
        planned.plannedReps = reps
        planned.targetRPE = rpe
        planned.sortOrder = sortOrder
        planned.day = day
        day.exercises.append(planned)
        context.insert(planned)
        return planned
    }

    @Test("main lift with a snapshot 1RM matches WeightSuggestion.range for the plan row")
    func sr_ff8a1ef3_ak_z94j_mainLiftMatchesWeightSuggestion() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); context.insert(profile)
        let squat = Exercise(); squat.name = "Squat"; squat.kind = .mainLift; squat.profile = profile
        context.insert(squat)
        let snapshot = StrengthSnapshot(); snapshot.oneRepMaxes = [squat.id: 100]; snapshot.profile = profile
        context.insert(snapshot)
        let day = makeDay(profile: profile, in: context)
        let planned = makePlanned(exercise: squat, sets: 3, reps: 5, rpe: 8, sortOrder: 0, day: day, in: context)

        let expected = WeightSuggestion.range(oneRM: 100, reps: 5, targetRPE: 8, increment: 2.5)
        let actual = SessionSuggestions.range(
            for: planned, plan: planned.baseSetPlan, allMetrics: [squat], snapshots: [snapshot],
            block: nil, date: day.date, increment: 2.5
        )
        #expect(actual == expected)
    }

    @Test("per-set overrides each resolve to their own WeightSuggestion.range, not the exercise base")
    func sr_ff8a1ef3_ak_z94j_perSetOverrides() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); context.insert(profile)
        let squat = Exercise(); squat.name = "Squat"; squat.kind = .mainLift; squat.profile = profile
        context.insert(squat)
        let snapshot = StrengthSnapshot(); snapshot.oneRepMaxes = [squat.id: 100]; snapshot.profile = profile
        context.insert(snapshot)
        let day = makeDay(profile: profile, in: context)
        let planned = makePlanned(exercise: squat, sets: 2, reps: 5, rpe: 8, sortOrder: 0, day: day, in: context)
        planned.setPlanOverrides = [SetPlan(reps: 3, rpe: 9), SetPlan(reps: 8, rpe: 7)]

        let plans = planned.resolvedSetPlans
        #expect(plans.count == 2)
        let range0 = SessionSuggestions.range(
            for: planned, plan: plans[0], allMetrics: [squat], snapshots: [snapshot],
            block: nil, date: day.date, increment: 2.5
        )
        let range1 = SessionSuggestions.range(
            for: planned, plan: plans[1], allMetrics: [squat], snapshots: [snapshot],
            block: nil, date: day.date, increment: 2.5
        )
        #expect(range0 == WeightSuggestion.range(oneRM: 100, reps: 3, targetRPE: 9, increment: 2.5))
        #expect(range1 == WeightSuggestion.range(oneRM: 100, reps: 8, targetRPE: 7, increment: 2.5))
        #expect(range0 != range1)
    }

    @Test("plannedSets 0 (gym-added) → nil even with a resolvable 1RM; unresolvable 1RM → nil")
    func sr_ff8a1ef3_ak_gx0k_noRangeWithoutSetsOrOneRM() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); context.insert(profile)
        let squat = Exercise(); squat.name = "Squat"; squat.kind = .mainLift; squat.profile = profile
        context.insert(squat)
        let emptySnapshot = StrengthSnapshot(); emptySnapshot.oneRepMaxes = [:]; emptySnapshot.profile = profile
        context.insert(emptySnapshot)
        let filledSnapshot = StrengthSnapshot()
        filledSnapshot.oneRepMaxes = [squat.id: 100]
        filledSnapshot.profile = profile
        context.insert(filledSnapshot)
        let day = makeDay(profile: profile, in: context)

        // Gym-added: plannedSets == 0, even though a 1RM would otherwise resolve.
        let gymAdded = makePlanned(exercise: squat, sets: 0, reps: 5, rpe: 8, sortOrder: 0, day: day, in: context)
        #expect(SessionSuggestions.range(
            for: gymAdded, plan: gymAdded.baseSetPlan, allMetrics: [squat], snapshots: [filledSnapshot],
            block: nil, date: day.date, increment: 2.5
        ) == nil)

        // plannedSets > 0 but no snapshot entry for this exercise → 1RM never resolves.
        let noOneRM = makePlanned(exercise: squat, sets: 3, reps: 5, rpe: 8, sortOrder: 1, day: day, in: context)
        #expect(SessionSuggestions.range(
            for: noOneRM, plan: noOneRM.baseSetPlan, allMetrics: [squat], snapshots: [emptySnapshot],
            block: nil, date: day.date, increment: 2.5
        ) == nil)
    }

    @Test("measurement is not a gate in `range`: no 1RM → nil, but a .reps exercise WITH a 1RM still ranges")
    func sr_ff8a1ef3_ak_gx0k_measurementIsNotAGateInRange() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); context.insert(profile)
        let pullUps = Exercise(); pullUps.name = "Pull-Ups"; pullUps.kind = .accessory
        pullUps.load = .bodyweight; pullUps.profile = profile
        context.insert(pullUps)
        let emptySnapshot = StrengthSnapshot(); emptySnapshot.oneRepMaxes = [:]; emptySnapshot.profile = profile
        context.insert(emptySnapshot)
        let filledSnapshot = StrengthSnapshot()
        filledSnapshot.oneRepMaxes = [pullUps.id: 50]
        filledSnapshot.profile = profile
        context.insert(filledSnapshot)
        let day = makeDay(profile: profile, in: context)
        let planned = makePlanned(exercise: pullUps, sets: 3, reps: 8, rpe: 8, sortOrder: 0, day: day, in: context)

        #expect(SessionSuggestions.range(
            for: planned, plan: planned.baseSetPlan, allMetrics: [pullUps], snapshots: [emptySnapshot],
            block: nil, date: day.date, increment: 2.5
        ) == nil)

        // Pin: `range` gates only on plannedSets and a resolvable 1RM, NOT on the measurement
        // axes — only `plannedTonnage` filters by `isLoaded`. A bodyweight-reps exercise that
        // does have a snapshot 1RM still produces a non-nil range here.
        let expected = WeightSuggestion.range(oneRM: 50, reps: 8, targetRPE: 8, increment: 2.5)
        #expect(SessionSuggestions.range(
            for: planned, plan: planned.baseSetPlan, allMetrics: [pullUps], snapshots: [filledSnapshot],
            block: nil, date: day.date, increment: 2.5
        ) == expected)
    }

    @Test("a bodyweight + weight exercise never gets a range, even with a resolvable 1RM (issue #430)")
    func sr_ff8a1ef3_ak_gx0k_bodyweightPlusNeverRanges() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); context.insert(profile)
        let pullUps = Exercise(); pullUps.name = "Pull-Ups"; pullUps.kind = .accessory
        pullUps.load = .bodyweightPlus; pullUps.profile = profile
        context.insert(pullUps)
        let snapshot = StrengthSnapshot()
        snapshot.oneRepMaxes = [pullUps.id: 50]
        snapshot.profile = profile
        context.insert(snapshot)
        let day = makeDay(profile: profile, in: context)
        let planned = makePlanned(exercise: pullUps, sets: 3, reps: 8, rpe: 8, sortOrder: 0, day: day, in: context)

        #expect(SessionSuggestions.range(
            for: planned, plan: planned.baseSetPlan, allMetrics: [pullUps], snapshots: [snapshot],
            block: nil, date: day.date, increment: 2.5
        ) == nil)
    }

    @Test("variation resolves via base × factor when both are present in allMetrics")
    func sr_ff8a1ef3_ak_cv9j_variationViaBaseTimesFactor() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); context.insert(profile)
        let base = Exercise(); base.name = "Bench Press"; base.kind = .mainLift; base.profile = profile
        context.insert(base)
        let variation = Exercise(); variation.name = "Close-Grip Bench"; variation.kind = .variation
        variation.oneRMBaseExerciseId = base.id
        variation.oneRMFactor = 0.9
        variation.profile = profile
        context.insert(variation)
        let snapshot = StrengthSnapshot(); snapshot.oneRepMaxes = [base.id: 140]; snapshot.profile = profile
        context.insert(snapshot)
        let day = makeDay(profile: profile, in: context)
        let planned = makePlanned(
            exercise: variation, sets: 3, reps: 6, rpe: 8, sortOrder: 0, day: day, in: context
        )

        let expected = WeightSuggestion.range(oneRM: 140 * 0.9, reps: 6, targetRPE: 8, increment: 2.5)
        let actual = SessionSuggestions.range(
            for: planned, plan: planned.baseSetPlan, allMetrics: [base, variation], snapshots: [snapshot],
            block: nil, date: day.date, increment: 2.5
        )
        #expect(actual == expected)
    }
}

/// `SessionSuggestions.plannedTonnage` — Σ reps × (1RM-range mid, else manual weight) over a
/// training day's set rows, load-measured exercises only.
@Suite("SessionSuggestions.plannedTonnage")
@MainActor
struct SessionSuggestionsPlannedTonnageTests {

    /// A profile-owned `TrainingBlock → TrainingCycle → TrainingDay` chain, all context-inserted.
    private func makeDay(profile: AthleteProfile, in context: ModelContext) -> TrainingDay {
        let block = TrainingBlock()
        block.profile = profile
        context.insert(block)
        let cycle = TrainingCycle()
        cycle.block = block
        context.insert(cycle)
        let day = TrainingDay()
        day.cycle = cycle
        context.insert(day)
        return day
    }

    /// Inserts a planned exercise wired to `exercise` and `day`, with an optional manual weight.
    @discardableResult
    private func addPlanned(
        exercise: Exercise, sets: Int, reps: Int, rpe: Double = 0, manualWeight: Double? = nil,
        sortOrder: Int, day: TrainingDay, in context: ModelContext
    ) -> PlannedExercise {
        let planned = PlannedExercise()
        planned.exercise = exercise
        planned.plannedSets = sets
        planned.plannedReps = reps
        planned.targetRPE = rpe
        planned.plannedWeightManual = manualWeight
        planned.sortOrder = sortOrder
        planned.day = day
        day.exercises.append(planned)
        context.insert(planned)
        return planned
    }

    @Test("manual-weight accessory + 1RM-derived main lift sums reps × (manual weight, range mid)")
    func sr_7426cdff_ak_vkpp_manualPlusOneRMDerived() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); context.insert(profile)
        let accessory = Exercise(); accessory.name = "Leg Curl"; accessory.kind = .accessory
        accessory.profile = profile
        context.insert(accessory)
        let squat = Exercise(); squat.name = "Squat"; squat.kind = .mainLift; squat.profile = profile
        context.insert(squat)
        let snapshot = StrengthSnapshot(); snapshot.oneRepMaxes = [squat.id: 140]; snapshot.profile = profile
        context.insert(snapshot)
        let day = makeDay(profile: profile, in: context)
        addPlanned(exercise: accessory, sets: 2, reps: 10, manualWeight: 20, sortOrder: 0, day: day, in: context)
        addPlanned(exercise: squat, sets: 3, reps: 8, rpe: 8, sortOrder: 1, day: day, in: context)

        // Each squat set after the ones before it (issue #1091): later sets are lighter.
        let squatSets = (0..<3).map { WeightSuggestion.range(oneRM: 140, reps: 8, targetRPE: 8, increment: 2.5, priorSets: $0) }
        let expected = 2 * 10 * 20.0 + squatSets.reduce(0.0) { $0 + 8 * ($1?.mid ?? 0) }
        let actual = SessionSuggestions.plannedTonnage(
            day: day, allMetrics: [accessory, squat], snapshots: [snapshot], block: nil, increment: 2.5
        )
        #expect(actual == expected)
    }

    @Test("a .time-measured exercise contributes 0 tonnage even with a resolvable 1RM")
    func sr_7426cdff_ak_rq73_nonLoadContributesZero() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); context.insert(profile)
        let plank = Exercise(); plank.name = "Plank"; plank.kind = .accessory
        plank.target = .time; plank.load = .bodyweight; plank.profile = profile
        context.insert(plank)
        // A resolvable snapshot 1RM, so a missing `isLoaded` guard would NOT be masked
        // by the weight falling back to 0 for lack of a 1RM — this pins the load-axis gate
        // itself, not an incidental unresolved weight.
        let snapshot = StrengthSnapshot(); snapshot.oneRepMaxes = [plank.id: 100]; snapshot.profile = profile
        context.insert(snapshot)
        let day = makeDay(profile: profile, in: context)
        addPlanned(exercise: plank, sets: 3, reps: 1, rpe: 8, sortOrder: 0, day: day, in: context)

        let actual = SessionSuggestions.plannedTonnage(
            day: day, allMetrics: [plank], snapshots: [snapshot], block: nil, increment: 2.5
        )
        #expect(actual == 0)
    }

    @Test("mixed day: a .reps exercise with a resolvable 1RM adds nothing, only the .load exercise contributes")
    func sr_7426cdff_ak_rq73_mixedDayOnlyLoadContributes() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); context.insert(profile)
        let pullUps = Exercise(); pullUps.name = "Pull-Ups"; pullUps.kind = .accessory
        pullUps.load = .bodyweight; pullUps.profile = profile
        context.insert(pullUps)
        let accessory = Exercise(); accessory.name = "Leg Curl"; accessory.profile = profile
        context.insert(accessory)
        // A resolvable snapshot 1RM for the bodyweight exercise, so a missing `isLoaded` guard
        // would NOT be masked by the weight falling back to 0 for lack of a 1RM — this pins
        // the load-axis gate itself, not an incidental unresolved weight.
        let snapshot = StrengthSnapshot(); snapshot.oneRepMaxes = [pullUps.id: 50]; snapshot.profile = profile
        context.insert(snapshot)
        let day = makeDay(profile: profile, in: context)
        addPlanned(exercise: pullUps, sets: 3, reps: 10, rpe: 8, sortOrder: 0, day: day, in: context)
        addPlanned(exercise: accessory, sets: 2, reps: 10, manualWeight: 20, sortOrder: 1, day: day, in: context)

        let actual = SessionSuggestions.plannedTonnage(
            day: day, allMetrics: [pullUps, accessory], snapshots: [snapshot], block: nil, increment: 2.5
        )
        #expect(actual == 2 * 10 * 20.0)
    }

    @Test("a main lift with no snapshot and no manual weight contributes 0, without poisoning the sum")
    func sr_7426cdff_ak_rq73_unresolvedMainLiftContributesZero() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); context.insert(profile)
        let squat = Exercise(); squat.name = "Squat"; squat.kind = .mainLift; squat.profile = profile
        context.insert(squat)
        let accessory = Exercise(); accessory.name = "Leg Curl"; accessory.profile = profile
        context.insert(accessory)
        let day = makeDay(profile: profile, in: context)
        addPlanned(exercise: squat, sets: 3, reps: 8, rpe: 8, sortOrder: 0, day: day, in: context)
        addPlanned(exercise: accessory, sets: 2, reps: 10, manualWeight: 20, sortOrder: 1, day: day, in: context)

        let actual = SessionSuggestions.plannedTonnage(
            day: day, allMetrics: [squat, accessory], snapshots: [], block: nil, increment: 2.5
        )
        #expect(actual == 2 * 10 * 20.0)
    }

    @Test("precedence: range midpoint wins over plannedWeightManual when both exist")
    func sr_7426cdff_ak_vkpp_rangeWinsOverManual() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); context.insert(profile)
        let squat = Exercise(); squat.name = "Squat"; squat.kind = .mainLift; squat.profile = profile
        context.insert(squat)
        let snapshot = StrengthSnapshot(); snapshot.oneRepMaxes = [squat.id: 140]; snapshot.profile = profile
        context.insert(snapshot)
        let day = makeDay(profile: profile, in: context)
        addPlanned(
            exercise: squat, sets: 3, reps: 8, rpe: 8, manualWeight: 999, sortOrder: 0, day: day, in: context
        )

        let mids = try (0..<3).map {
            try #require(WeightSuggestion.range(oneRM: 140, reps: 8, targetRPE: 8, increment: 2.5, priorSets: $0)).mid
        }
        let actual = SessionSuggestions.plannedTonnage(
            day: day, allMetrics: [squat], snapshots: [snapshot], block: nil, increment: 2.5
        )
        #expect(actual == mids.reduce(0.0) { $0 + 8 * $1 })
    }

    @Test("a day with no planned exercises has 0 tonnage")
    func sr_7426cdff_ak_rq73_emptyDayIsZero() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); context.insert(profile)
        let day = makeDay(profile: profile, in: context)

        let actual = SessionSuggestions.plannedTonnage(
            day: day, allMetrics: [], snapshots: [], block: nil, increment: 2.5
        )
        #expect(actual == 0)
    }
}

/// Pins today's profile-isolation behavior (issue #71 finding L2): filtering by profile happens
/// entirely because the real caller pre-filters `snapshots` to the own profile — `allMetrics`
/// can stay unfiltered (both profiles' exercises share a namespace) and the right 1RM still
/// resolves, because `OneRepMax.effective` looks up a snapshot's dictionary by the planned
/// exercise's own `Exercise.id`, never by scanning `allMetrics` for a name/kind match.
@Suite("SessionSuggestions profile isolation")
@MainActor
struct SessionSuggestionsProfileIsolationTests {

    @Test("unfiltered allMetrics still resolves the own profile's own snapshot, not the other profile's")
    func sr_ff8a1ef3_ak_byp5_resolvesOwnProfilesSnapshot() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profileA = AthleteProfile(); context.insert(profileA)
        let profileB = AthleteProfile(); context.insert(profileB)

        let squatA = Exercise(); squatA.name = "Squat"; squatA.kind = .mainLift; squatA.profile = profileA
        context.insert(squatA)
        let squatB = Exercise(); squatB.name = "Squat"; squatB.kind = .mainLift; squatB.profile = profileB
        context.insert(squatB)

        let snapshotA = StrengthSnapshot()
        snapshotA.oneRepMaxes = [squatA.id: 100]
        snapshotA.profile = profileA
        context.insert(snapshotA)
        let snapshotB = StrengthSnapshot()
        snapshotB.oneRepMaxes = [squatB.id: 200]
        snapshotB.profile = profileB
        context.insert(snapshotB)

        let block = TrainingBlock(); block.profile = profileA; context.insert(block)
        let cycle = TrainingCycle(); cycle.block = block; context.insert(cycle)
        let day = TrainingDay(); day.cycle = cycle; context.insert(day)
        let planned = PlannedExercise()
        planned.exercise = squatA
        planned.plannedSets = 3
        planned.plannedReps = 8
        planned.targetRPE = 8
        planned.sortOrder = 0
        planned.day = day
        day.exercises.append(planned)
        context.insert(planned)

        // allMetrics is UNFILTERED (both profiles' exercises); snapshots is profile-A only, as
        // the real caller passes profile-filtered snapshots.
        let expectedRange = WeightSuggestion.range(oneRM: 100, reps: 8, targetRPE: 8, increment: 2.5)
        let actualRange = SessionSuggestions.range(
            for: planned, plan: planned.baseSetPlan, allMetrics: [squatA, squatB], snapshots: [snapshotA],
            block: nil, date: day.date, increment: 2.5
        )
        #expect(actualRange == expectedRange)

        let mids = try (0..<3).map {
            try #require(WeightSuggestion.range(oneRM: 100, reps: 8, targetRPE: 8, increment: 2.5, priorSets: $0)).mid
        }
        let actualTonnage = SessionSuggestions.plannedTonnage(
            day: day, allMetrics: [squatA, squatB], snapshots: [snapshotA], block: nil, increment: 2.5
        )
        #expect(actualTonnage == mids.reduce(0.0) { $0 + 8 * $1 })
    }
}
