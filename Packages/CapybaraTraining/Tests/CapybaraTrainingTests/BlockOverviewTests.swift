import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The block page at a glance (issue #980): each exercise's change with main lifts and variations
/// apart from accessories, the RPE difference per exercise and group, and the sessions per week.
@Suite("BlockReview overview")
@MainActor
struct BlockOverviewTests {

    private func date(_ day: Int) -> Date {
        Date(timeIntervalSince1970: Double(day) * 86_400 + 12 * 3_600)
    }

    private struct Store {
        var container: ModelContainer
        var profile: AthleteProfile
        var block: TrainingBlock
        var exercises: [Exercise] = []
        var context: ModelContext { container.mainContext }
    }

    private func makeStore() throws -> Store {
        let container = try TestSchema.makeContainer()
        let profile = AthleteProfile(); profile.name = "Alex"
        container.mainContext.insert(profile)
        let block = TrainingBlock(); block.profile = profile; block.name = "Block"
        container.mainContext.insert(block)
        return Store(container: container, profile: profile, block: block)
    }

    private func exercise(
        _ name: String, kind: ExerciseKind, load: SetLoad? = nil, target: SetTarget? = nil,
        base: Exercise? = nil, store: inout Store
    ) -> Exercise {
        let exercise = Exercise()
        exercise.name = name
        exercise.kind = kind
        if let load { exercise.load = load }
        if let target { exercise.target = target }
        exercise.oneRMBaseExerciseId = base?.id
        exercise.profile = store.profile
        store.context.insert(exercise)
        store.exercises.append(exercise)
        return exercise
    }

    private func week(_ name: String, order: Int, deload: Bool? = nil, store: Store) -> TrainingCycle {
        let cycle = TrainingCycle()
        cycle.name = name
        cycle.sortOrder = order
        cycle.isRoot = order == 0
        cycle.isDeload = deload
        store.context.insert(cycle)
        cycle.block = store.block
        return cycle
    }

    private func day(
        _ cycle: TrainingCycle, _ number: Int, status: TrainingDayStatus = .completed, ride: String? = nil,
        store: Store
    ) -> TrainingDay {
        let day = TrainingDay()
        day.date = date(number)
        day.status = status
        if let ride {
            day.sessionType = .cycling
            day.rideName = ride
        }
        store.context.insert(day)
        day.cycle = cycle
        return day
    }

    /// One logged set: weight × reps (or a hold in seconds) at an RPE (nil = none logged).
    private struct Logged {
        var weight: Double = 0
        var reps: Int = 0
        var seconds: Double?
        var rpe: Double?
    }

    @discardableResult
    private func slot(
        _ exercise: Exercise, on day: TrainingDay, planned: Double = 8, sets: [Logged], store: Store
    ) -> PlannedExercise {
        let slot = PlannedExercise()
        slot.exercise = exercise
        slot.plannedSets = sets.count
        slot.plannedReps = sets.first?.reps ?? 0
        slot.targetRPE = planned
        slot.sortOrder = day.exercises.count
        store.context.insert(slot)
        slot.day = day
        for (index, value) in sets.enumerated() {
            let set = LoggedSet()
            set.setIndex = index
            set.weight = value.weight
            set.reps = value.reps
            set.durationSeconds = value.seconds
            set.rpe = value.rpe
            set.completedAt = day.date.addingTimeInterval(Double(index) * 180)
            store.context.insert(set)
            set.exercise = slot
        }
        return slot
    }

    private func sets(_ weight: Double, _ reps: Int, rpe: Double? = 8, count: Int = 3) -> [Logged] {
        Array(repeating: Logged(weight: weight, reps: reps, rpe: rpe), count: count)
    }

    private func review(_ store: Store, today: Date? = nil) -> BlockReview.Review {
        BlockReview.review(
            of: store.block, blocks: [store.block], allMetrics: store.exercises, snapshots: [], profile: nil,
            today: today ?? date(1_000)
        )
    }

    private func close(_ value: Double?, _ expected: Double) -> Bool {
        guard let value else { return false }
        return abs(value - expected) < 1e-9
    }

    // MARK: - Change per exercise

    @Test("a main lift and its variation belong to the main group and compare the running estimate")
    func sr_4f5a63f5_ak_ktfx_mainAndVariationCompareTheEstimate() throws {
        var store = try makeStore()
        let squat = exercise("Squat", kind: .mainLift, store: &store)
        let paused = exercise("Paused Squat", kind: .variation, base: squat, store: &store)
        for (index, weight) in [100.0, 105, 110].enumerated() {
            let cycle = week("W\(index + 1)", order: index, store: store)
            let trainingDay = day(cycle, 10 + index * 7, store: store)
            slot(squat, on: trainingDay, sets: sets(weight, 5), store: store)
            slot(paused, on: trainingDay, sets: sets(weight - 20, 5), store: store)
        }

        let progress = review(store).progress
        #expect(progress.accessories.isEmpty)
        #expect(Swift.Set(progress.main.map(\.id)) == [squat.id, paused.id])
        for lift in [squat, paused] {
            let change = try #require(progress.main.first { $0.id == lift.id })
            let states = OneRepMaxEstimate.states(for: lift)
            let first = try #require(states.first)
            let last = try #require(states.last)
            #expect(change.group == .main)
            #expect(change.isVariation == (lift.kind == .variation))
            #expect(change.start == .estimate(first.kilograms))
            #expect(change.end == .estimate(last.kilograms))
            #expect(change.direction == .rising)
        }
    }

    @Test("a main lift without a rated set compares its top sets like an accessory")
    func sr_4f5a63f5_ak_bbpy_mainLiftWithoutRPEFallsBackToTopSets() throws {
        var store = try makeStore()
        let bench = exercise("Bench Press", kind: .mainLift, store: &store)
        for (index, weight) in [80.0, 85].enumerated() {
            let cycle = week("W\(index + 1)", order: index, store: store)
            slot(bench, on: day(cycle, 10 + index * 7, store: store), sets: sets(weight, 5, rpe: nil), store: store)
        }

        let change = try #require(review(store).progress.main.first)
        #expect(change.start == .topSet(weight: 80, reps: 5))
        #expect(change.end == .topSet(weight: 85, reps: 5))
        #expect(change.direction == .rising)
    }

    @Test("an accessory compares its first top set with its last outside the deload, by an Epley value")
    func sr_4f5a63f5_ak_x138_accessoryComparesTopSetsOutsideTheDeload() throws {
        var store = try makeStore()
        let row = exercise("Barbell Row", kind: .accessory, store: &store)
        let plan: [(name: String, deload: Bool?, weight: Double, reps: Int)] = [
            ("W1", nil, 20, 12), ("W2", nil, 22.5, 10), ("W3", nil, 25, 6), ("Deload", true, 15, 6)
        ]
        for (index, entry) in plan.enumerated() {
            let cycle = week(entry.name, order: index, deload: entry.deload, store: store)
            slot(row, on: day(cycle, 10 + index * 7, store: store), sets: sets(entry.weight, entry.reps), store: store)
        }

        let change = try #require(review(store).progress.accessories.first)
        #expect(change.group == .accessory)
        #expect(change.start == .topSet(weight: 20, reps: 12))
        #expect(change.end == .topSet(weight: 25, reps: 6))
        #expect(close(change.start.value, 20 * (1 + 12.0 / 30)))
        #expect(close(change.end.value, 25 * (1 + 6.0 / 30)))
        #expect(change.direction == .rising)
    }

    @Test("bodyweight compares reps, timed compares the hold, one day gives no change")
    func sr_4f5a63f5_ak_cj65_bodyweightTimedAndSingleDay() throws {
        var store = try makeStore()
        let pullUp = exercise("Pull-Up", kind: .accessory, load: .bodyweight, store: &store)
        let plank = exercise("Plank", kind: .accessory, load: .bodyweight, target: .time, store: &store)
        let curl = exercise("Curl", kind: .accessory, store: &store)
        let row = exercise("Row", kind: .accessory, store: &store)
        for index in 0..<2 {
            let cycle = week("W\(index + 1)", order: index, store: store)
            let trainingDay = day(cycle, 10 + index * 7, store: store)
            slot(pullUp, on: trainingDay, sets: [Logged(reps: 8 + index * 2, rpe: 8)], store: store)
            slot(plank, on: trainingDay, sets: [Logged(seconds: 60 + Double(index) * 30, rpe: 8)], store: store)
            // Each trained once, in weeks of the same work, so neither week reads as a deload.
            slot(index == 0 ? curl : row, on: trainingDay, sets: sets(15, 10), store: store)
        }

        let accessories = review(store).progress.accessories
        let pull = try #require(accessories.first { $0.id == pullUp.id })
        #expect(pull.start == .reps(8))
        #expect(pull.end == .reps(10))
        let hold = try #require(accessories.first { $0.id == plank.id })
        #expect(hold.start == .hold(60))
        #expect(hold.end == .hold(90))
        #expect(!accessories.contains { $0.id == curl.id || $0.id == row.id })
    }

    @Test("bodyweight + weight compares the added weight, then the reps (review 53)")
    func sr_4f5a63f5_ak_c524_addedWeightBeforeReps() throws {
        var store = try makeStore()
        let pullUp = exercise("Weighted Pull-Up", kind: .accessory, load: .bodyweightPlus, store: &store)
        let dip = exercise("Weighted Dip", kind: .accessory, load: .bodyweightPlus, store: &store)
        for index in 0..<2 {
            let cycle = week("W\(index + 1)", order: index, store: store)
            let trainingDay = day(cycle, 10 + index * 7, store: store)
            let pull = index == 0 ? Logged(weight: 5, reps: 8, rpe: 8) : Logged(weight: 20, reps: 5, rpe: 8)
            slot(pullUp, on: trainingDay, sets: [pull], store: store)
            slot(dip, on: trainingDay, sets: [Logged(weight: 10, reps: 8 + index * 2, rpe: 8)], store: store)
        }

        let accessories = review(store).progress.accessories
        let pull = try #require(accessories.first { $0.id == pullUp.id })
        #expect(pull.start == .addedWeight(weight: 5, reps: 8))
        #expect(pull.end == .addedWeight(weight: 20, reps: 5))
        #expect(close(pull.relativeChange, 3))
        #expect(pull.direction == .rising)
        let dips = try #require(accessories.first { $0.id == dip.id })
        #expect(close(dips.relativeChange, 0.25))
        #expect(dips.direction == .rising)
    }

    @Test("from 2 % a change counts as stronger or weaker")
    func sr_4f5a63f5_ak_vz7z_twoPercentThreshold() {
        #expect(BlockReview.direction(of: 0.02) == .rising)
        #expect(BlockReview.direction(of: 0.019) == .flat)
        #expect(BlockReview.direction(of: -0.02) == .falling)
        #expect(BlockReview.direction(of: nil) == .flat)
    }

    @Test("warm-ups are left out and each group is sorted by change, largest first")
    func sr_4f5a63f5_ak_j2my_warmUpsLeftOutGroupsSorted() throws {
        var store = try makeStore()
        let squat = exercise("Squat", kind: .mainLift, store: &store)
        let bench = exercise("Bench Press", kind: .mainLift, store: &store)
        let curl = exercise("Curl", kind: .accessory, store: &store)
        let raise = exercise("Lateral Raise", kind: .accessory, store: &store)
        let warmUp = exercise("Band Pull-Apart", kind: .warmUp, load: .loaded, store: &store)
        let plan: [(Double, Double, Double, Double, Double)] = [(100, 80, 10, 8, 5), (101, 90, 12, 8.5, 6)]
        for (index, values) in plan.enumerated() {
            let cycle = week("W\(index + 1)", order: index, store: store)
            let trainingDay = day(cycle, 10 + index * 7, store: store)
            slot(squat, on: trainingDay, sets: sets(values.0, 5, rpe: nil), store: store)
            slot(bench, on: trainingDay, sets: sets(values.1, 5, rpe: nil), store: store)
            slot(curl, on: trainingDay, sets: sets(values.2, 10), store: store)
            slot(raise, on: trainingDay, sets: sets(values.3, 10), store: store)
            slot(warmUp, on: trainingDay, sets: sets(values.4, 10), store: store)
        }

        let progress = review(store).progress
        #expect(progress.main.map(\.id) == [bench.id, squat.id])
        #expect(progress.accessories.map(\.id) == [curl.id, raise.id])
        #expect(!(progress.main + progress.accessories).contains { $0.id == warmUp.id })
    }

    // MARK: - RPE difference

    @Test("each exercise is the plain mean over its own sets, pooled over days, largest first")
    func sr_25502a7a_ak_sn4x_meanPerExercise() throws {
        var store = try makeStore()
        let squat = exercise("Squat", kind: .mainLift, store: &store)
        let curl = exercise("Curl", kind: .accessory, store: &store)
        let cycle = week("W1", order: 0, store: store)
        let first = day(cycle, 10, store: store)
        let second = day(cycle, 12, store: store)
        slot(squat, on: first, planned: 8, sets: [Logged(weight: 100, reps: 5, rpe: 9)], store: store)
        let secondSets = [Logged(weight: 100, reps: 5, rpe: 8), Logged(weight: 100, reps: 5, rpe: 8.5)]
        slot(squat, on: second, planned: 8, sets: secondSets, store: store)
        slot(curl, on: first, planned: 8, sets: [Logged(weight: 10, reps: 10, rpe: 8)], store: store)

        let exercises = PlanAdherence.rpeByExercise(days: store.block.allDays)
        #expect(exercises.map(\.id) == [squat.id, curl.id])
        #expect(close(exercises[0].rpeDeviation, 0.5))
        #expect(exercises[0].ratedSets == 3)
        #expect(exercises[0].group == .main)
        #expect(close(exercises[1].rpeDeviation, 0))
        #expect(exercises[1].group == .accessory)
    }

    @Test("warm-ups, sets without a logged RPE and planned days don't count")
    func sr_25502a7a_ak_v8gj_leftOutSets() throws {
        var store = try makeStore()
        let squat = exercise("Squat", kind: .mainLift, store: &store)
        let warmUp = exercise("Band Pull-Apart", kind: .warmUp, store: &store)
        let cycle = week("W1", order: 0, store: store)
        let done = day(cycle, 10, store: store)
        let planned = day(cycle, 12, status: .planned, store: store)
        let doneSets = [Logged(weight: 100, reps: 5, rpe: 9), Logged(weight: 100, reps: 5, rpe: nil)]
        slot(squat, on: done, sets: doneSets, store: store)
        slot(warmUp, on: done, sets: [Logged(reps: 10, rpe: 5)], store: store)
        slot(squat, on: planned, sets: [Logged(weight: 100, reps: 5, rpe: 6)], store: store)

        let exercises = PlanAdherence.rpeByExercise(days: store.block.allDays)
        #expect(exercises.count == 1)
        #expect(exercises.first?.ratedSets == 1)
        #expect(close(exercises.first?.rpeDeviation, 1))
    }

    @Test("a group's difference is the mean over all its sets, each set counting once")
    func sr_25502a7a_ak_rc0p_groupMeanOverSets() throws {
        var store = try makeStore()
        let squat = exercise("Squat", kind: .mainLift, store: &store)
        let paused = exercise("Paused Squat", kind: .variation, base: squat, store: &store)
        let cycle = week("W1", order: 0, store: store)
        let trainingDay = day(cycle, 10, store: store)
        slot(squat, on: trainingDay, planned: 8, sets: sets(100, 5, rpe: 9, count: 3), store: store)
        slot(paused, on: trainingDay, planned: 8, sets: sets(80, 5, rpe: 8, count: 1), store: store)

        let effort = review(store).effort
        // (3 × +1 + 1 × 0) / 4 sets, not the mean of the two exercises (+0.5).
        #expect(close(effort.main, 0.75))
        #expect(effort.mainSets == 4)
        #expect(effort.accessory == nil)
        #expect(effort.accessorySets == 0)
    }

    // MARK: - Sessions

    @Test("a week named Deload without the flag is a deload week in the sessions and the RPE weeks")
    func sr_f3a630b8_ak_k02f_deloadByNameEverywhere() throws {
        var store = try makeStore()
        let squat = exercise("Squat", kind: .mainLift, store: &store)
        for (index, name) in ["W1", "W2", "Deload"].enumerated() {
            let cycle = week(name, order: index, store: store)
            slot(squat, on: day(cycle, 10 + index * 7, store: store), sets: sets(100, 5), store: store)
        }

        let result = review(store)
        #expect(result.sessions.strip.weeks.map(\.isDeload) == [false, false, true])
        #expect(result.effort.weeks.map(\.isDeload) == [false, false, true])
    }

    @Test("skipped sessions come oldest first, named by the main lift or the ride")
    func sr_f3a630b8_ak_wjn5_skippedSessions() throws {
        var store = try makeStore()
        let curl = exercise("Curl", kind: .accessory, store: &store)
        let paused = exercise("Paused Bench", kind: .variation, store: &store)
        let cycle = week("W1", order: 0, store: store)
        let ride = day(cycle, 11, status: .skipped, ride: "Threshold 3 × 8", store: store)
        let strength = day(cycle, 10, status: .skipped, store: store)
        slot(curl, on: strength, sets: [], store: store)
        slot(paused, on: strength, sets: [], store: store)

        let skipped = review(store).sessions.skipped
        #expect(skipped.map(\.id) == [strength.id, ride.id])
        #expect(skipped.map(\.title) == ["Paused Bench", "Threshold 3 × 8"])
        #expect(skipped.map(\.isRide) == [false, true])
        #expect(skipped.first?.weekName == "W1")
    }

    @Test("the sessions per week leave out deload weeks, and without a session there is no mean")
    func sr_f3a630b8_ak_pcjm_sessionsPerWeek() throws {
        var store = try makeStore()
        #expect(review(store).sessions.perWeek == nil)

        let squat = exercise("Squat", kind: .mainLift, store: &store)
        let plan: [(name: String, deload: Bool?, sessions: Int)] = [("W1", nil, 2), ("W2", nil, 4), ("W3", true, 1)]
        for (index, entry) in plan.enumerated() {
            let cycle = week(entry.name, order: index, deload: entry.deload, store: store)
            for session in 0..<entry.sessions {
                slot(squat, on: day(cycle, 10 + index * 7 + session, store: store), sets: sets(100, 5), store: store)
            }
        }
        #expect(close(review(store).sessions.perWeek, 3))
    }

    @Test("a week of the plan counts as the whole weeks its sessions span, so a long one isn't one week")
    func sr_f3a630b8_ak_td4m_sessionsPerSevenDays() throws {
        // One week of the plan whose seven sessions span eleven days: two weeks.
        var long = try makeStore()
        let squat = exercise("Squat", kind: .mainLift, store: &long)
        let cycle = week("W1–2", order: 0, store: long)
        for number in [10, 11, 12, 14, 16, 18, 20] {
            slot(squat, on: day(cycle, number, store: long), sets: sets(100, 5), store: long)
        }
        #expect(close(review(long).sessions.perWeek, 3.5))

        // A block from a Thursday (day 7), three sessions a week, each week reaching into the
        // next calendar week, and the last session moved a day past its week's end: still three.
        var thursday = try makeStore()
        let bench = exercise("Bench Press", kind: .mainLift, store: &thursday)
        for index in 0..<3 {
            let cycle = week("W\(index + 1)", order: index, store: thursday)
            for offset in index == 2 ? [0, 2, 7] : [0, 2, 5] {
                slot(bench, on: day(cycle, 7 + index * 7 + offset, store: thursday), sets: sets(80, 5), store: thursday)
            }
        }
        #expect(close(review(thursday).sessions.perWeek, 3))
    }
}
