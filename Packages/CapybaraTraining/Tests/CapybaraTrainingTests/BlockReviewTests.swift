import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The review of a finished block (issue #521): the main lifts' running 1RM estimate from start to
/// end (issue #745), the block's bests, its rides and what the deload did.
@Suite("BlockReview")
@MainActor
struct BlockReviewTests {

    private func date(_ day: Int) -> Date {
        Date(timeIntervalSince1970: Double(day) * 86_400 + 12 * 3_600)
    }

    private struct Store {
        var container: ModelContainer
        var profile: AthleteProfile
        var squat: Exercise
        var context: ModelContext { container.mainContext }
    }

    private func makeStore() throws -> Store {
        let container = try TestSchema.makeContainer()
        let profile = AthleteProfile(); profile.name = "Lifter"
        container.mainContext.insert(profile)
        let squat = Exercise()
        squat.name = "Squat"
        squat.kind = .mainLift
        squat.target = .reps
        squat.load = .loaded
        squat.profile = profile
        container.mainContext.insert(squat)
        return Store(container: container, profile: profile, squat: squat)
    }

    private struct Week {
        var name: String
        var day: Int
        var weight: Double
        var sets: Int = 3
        var rpe: Double = 8
    }

    /// A block with one cycle per week, each one completed squat day with `sets` planned and
    /// logged sets of 5 at `weight` @ `rpe`.
    @discardableResult
    private func makeBlock(_ store: Store, name: String = "Block", weeks: [Week]) -> TrainingBlock {
        let block = TrainingBlock(); block.profile = store.profile; block.name = name
        store.context.insert(block)
        for (index, week) in weeks.enumerated() {
            let cycle = TrainingCycle(); cycle.block = block; cycle.isRoot = index == 0
            cycle.name = week.name
            cycle.sortOrder = index
            store.context.insert(cycle)
            let day = TrainingDay(); day.date = date(week.day); day.cycle = cycle; day.status = .completed
            store.context.insert(day)
            let slot = PlannedExercise()
            slot.exercise = store.squat
            slot.plannedSets = week.sets
            slot.plannedReps = 5
            slot.targetRPE = 8
            slot.day = day
            store.context.insert(slot)
            for setIndex in 0..<week.sets {
                let set = LoggedSet()
                set.setIndex = setIndex
                set.reps = 5
                set.weight = week.weight
                set.rpe = week.rpe
                set.completedAt = date(week.day).addingTimeInterval(Double(setIndex) * 180)
                set.exercise = slot
                store.context.insert(set)
            }
        }
        return block
    }

    private func review(_ store: Store, _ block: TrainingBlock, blocks: [TrainingBlock]) -> BlockReview.Review {
        BlockReview.review(
            of: block, blocks: blocks, allMetrics: [store.squat], snapshots: [], profile: nil
        )
    }

    private let firstBlock = [
        Week(name: "W1", day: 60, weight: 100), Week(name: "W2", day: 67, weight: 102.5),
        Week(name: "W3", day: 74, weight: 105), Week(name: "Deload", day: 81, weight: 80, sets: 2)
    ]

    @Test("the lift change runs from the estimate after the first day to the one after the last, deload included")
    func sr_b06ddd8b_ak_x7xy_liftChange() throws {
        let store = try makeStore()
        let block = makeBlock(store, weeks: firstBlock)
        let result = review(store, block, blocks: [block])

        #expect(result.weeks == 4)
        #expect(result.completedDays == 4)
        #expect(result.firstDate == date(60))
        #expect(result.lastDate == date(81))
        let squat = try #require(result.lifts.first)
        #expect(result.lifts.count == 1)
        let states = OneRepMaxEstimate.states(for: store.squat)
        let first = try #require(states.first)
        let last = try #require(states.last)
        #expect(states.count == 4)
        // The first state is the first day's own reading; the last one is after the deload day.
        #expect(squat.start == .init(date: first.date, value: first.kilograms))
        #expect(squat.end == .init(date: last.date, value: last.kilograms))
        #expect(squat.startBand == first.band)
        #expect(squat.endBand == last.band)
        #expect(squat.change == last.kilograms - first.kilograms)
        #expect(abs((squat.relativeChange ?? 0) - (last.kilograms / first.kilograms - 1)) < 0.0001)
        #expect(result.adherence.planCompletion == 1)
        #expect(result.hardSets.total > 0)
        // The first block ever sets no weight record, and without a tracked 1RM no 1RM record.
        #expect(result.records.isEmpty)
        #expect(result.ride == nil)
    }

    @Test("a heavier top set than in any earlier block is a record")
    func sr_b06ddd8b_ak_h9fk_heaviestWeightRecord() throws {
        let store = try makeStore()
        let first = makeBlock(store, weeks: firstBlock)
        let second = makeBlock(store, name: "Next", weeks: [
            Week(name: "W1", day: 88, weight: 105), Week(name: "W2", day: 95, weight: 110)
        ])
        let result = review(store, second, blocks: [first, second])
        #expect(result.records.map(\.kind) == [.heaviestWeight(110, reps: 5)])
    }

    @Test("before and after the deload: the last day before it against the first day after it")
    func sr_b06ddd8b_ak_r6b0_deloadEffect() throws {
        let store = try makeStore()
        let first = makeBlock(store, weeks: firstBlock)

        // Deload at the very end: nothing after it yet.
        let pending = try #require(review(store, first, blocks: [first]).deload)
        #expect(pending.weekName == "Deload")
        #expect(pending.start == date(81))
        let pendingSquat = try #require(pending.lifts.first)
        #expect(pendingSquat.before.date == Calendar.current.startOfDay(for: date(74)))
        #expect(pendingSquat.before.topWeight == 105)
        #expect(pendingSquat.after == nil)
        #expect(pendingSquat.oneRMChange == nil)
        // A deload week without any lift to compare is no finding at all.
        #expect(BlockReview.deloadEffect(
            in: first, histories: [], deloadDays: [], allMetrics: [store.squat], snapshots: []
        ) == nil)

        // The next block's first day at the same 105 × 5 feels a point easier.
        let second = makeBlock(store, name: "Next", weeks: [Week(name: "W1", day: 88, weight: 105, rpe: 7)])
        let effect = try #require(review(store, first, blocks: [first, second]).deload)
        let squat = try #require(effect.lifts.first)
        #expect(squat.isSameSet)
        #expect(squat.rpeChange == -1)
        let before = try #require(OneRepMax.estimated(weight: 105, reps: 5, rpe: 8))
        let after = try #require(OneRepMax.estimated(weight: 105, reps: 5, rpe: 7))
        #expect(squat.oneRMChange == after - before)
    }

    @Test("a different top set after the deload compares only the estimate")
    func sr_b06ddd8b_ak_r6b0_deloadDifferentSet() throws {
        let store = try makeStore()
        let first = makeBlock(store, weeks: firstBlock)
        let second = makeBlock(store, name: "Next", weeks: [Week(name: "W1", day: 88, weight: 107.5)])
        let squat = try #require(review(store, first, blocks: [first, second]).deload?.lifts.first)
        #expect(!squat.isSameSet)
        #expect(squat.rpeChange == nil)
        #expect(squat.oneRMChange != nil)
    }

    @Test("a block without a deload week has no deload effect")
    func sr_b06ddd8b_ak_r6b0_noDeload() throws {
        let store = try makeStore()
        let block = makeBlock(store, weeks: Array(firstBlock.prefix(3)))
        #expect(review(store, block, blocks: [block]).deload == nil)
    }

    @Test("the block's rides add up, and the unit ridden most often carries the efficiency")
    func sr_b06ddd8b_ak_kb2k_rides() throws {
        let store = try makeStore()
        let block = makeBlock(store, weeks: Array(firstBlock.prefix(1)))
        let cycle = try #require(block.sortedCycles.first)
        let segment = RideSegment(name: "Endurance", seconds: 1_800, mode: .erg, power: .init(150, 170))
        for (offset, power) in [(1, 150.0), (3, 160.0)] {
            let ride = TrainingDay(); ride.cycle = cycle; ride.date = date(60 + offset)
            store.context.insert(ride)
            ride.sessionType = .cycling
            ride.rideName = "Endurance"
            ride.rideSegments = [segment]
            ride.status = .completed
            let start = date(60 + offset)
            ride.rideResult = RideResult(
                source: .manual, startedAt: start, finishedAt: start.addingTimeInterval(1_860),
                durationSeconds: 1_800, avgPower: power, avgHeartRate: 130, rpe: 6,
                segments: [.init(index: 0, seconds: 1_800, skipped: false)]
            )
        }
        let figures = try #require(review(store, block, blocks: [block]).ride)
        #expect(figures.rides == 2)
        #expect(figures.durationSeconds == 3_600)
    }

    /// Issue #748: a ride of the unit "Endurance" on day `60 + offset`, recorded for ten minutes at
    /// 200 W and `heartRate`, so its efficiency is 200 ÷ `heartRate` W per beat.
    private func recordedRide(_ store: Store, cycle: TrainingCycle, offset: Int, heartRate: Double) {
        let ride = TrainingDay(); ride.cycle = cycle; ride.date = date(60 + offset)
        store.context.insert(ride)
        ride.sessionType = .cycling
        ride.rideName = "Endurance"
        ride.rideSegments = [RideSegment(name: "Endurance", seconds: 600, mode: .erg, power: .init(190, 210))]
        ride.status = .completed
        let start = date(60 + offset)
        ride.rideResult = RideResult(
            source: .manual, startedAt: start, finishedAt: start.addingTimeInterval(600),
            durationSeconds: 600, avgPower: 200, avgHeartRate: heartRate, rpe: 6,
            segments: [.init(index: 0, seconds: 600, skipped: false)]
        )
        var samples = RideSamples()
        for second in 0..<600 {
            samples.record(
                second: second, power: RideLiveReadings.Value(value: 200, source: .trainer), cadence: nil,
                heartRate: RideLiveReadings.Value(value: heartRate, source: .strap)
            )
        }
        ride.rideSamples = samples
    }

    @Test("the block's efficiency change is better or worse only beyond the ride-to-ride noise")
    func sr_b06ddd8b_ak_kb2k_rideEfficiencyBeyondNoise() throws {
        // Two rides of the unit: 200 W at 140 bpm, then at `last` bpm.
        func change(last: Double) throws -> RideTrend.Change {
            let store = try makeStore()
            let block = makeBlock(store, weeks: Array(firstBlock.prefix(1)))
            let cycle = try #require(block.sortedCycles.first)
            recordedRide(store, cycle: cycle, offset: 1, heartRate: 140)
            recordedRide(store, cycle: cycle, offset: 3, heartRate: last)
            let figures = try #require(review(store, block, blocks: [block]).ride)
            #expect(figures.unitName == "Endurance")
            return try #require(figures.efficiency)
        }
        // +5.3 % W per beat: inside what two single rides scatter, so not better any more.
        let small = try change(last: 133)
        #expect(abs(small.first - 200.0 / 140) < 1e-9)
        #expect(abs(small.last - 200.0 / 133) < 1e-9)
        #expect(small.verdict == .same)
        // +6.9 % and −6.7 %: beyond the 6 % two single rides need.
        #expect(try change(last: 131).verdict == .better)
        #expect(try change(last: 150).verdict == .worse)
    }

    @Test("the block's latest completed day ends it once the block is closed")
    func sr_b06ddd8b_ak_x7xy_endsBlock() throws {
        let store = try makeStore()
        let block = makeBlock(store, weeks: firstBlock)
        let days = block.allDays.sorted { $0.date < $1.date }
        let last = try #require(days.last)
        #expect(BlockReview.endsBlock(last))
        #expect(!BlockReview.endsBlock(days[0]))

        // A day still planned keeps the block open.
        let cycle = try #require(block.sortedCycles.last)
        let planned = TrainingDay(); planned.cycle = cycle; planned.date = date(84)
        store.context.insert(planned)
        #expect(!BlockReview.endsBlock(last))

        // Closed by hand, the latest completed day ends it.
        block.isClosed = true
        #expect(BlockReview.endsBlock(last))
    }
}
