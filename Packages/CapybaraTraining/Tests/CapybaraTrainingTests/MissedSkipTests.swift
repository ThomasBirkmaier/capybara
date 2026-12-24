import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Today's "Skip" and "Skip all" over the missed days, without a question, and the "Undo" that
/// takes them back (issue #1099, `SessionCoordinator.skipFromToday`, `SessionLogStore.undoSkip`).
@Suite("Skip missed days from Today")
@MainActor
struct MissedSkipTests {

    private static let yesterday = Date(timeIntervalSince1970: 1_800_000_000)

    /// Missed days of one block, over slots of their own.
    private final class Bench {
        let slots = WalkSlots()
        let context: ModelContext
        let defaults: UserDefaults
        private let suiteName = "MissedSkip-\(UUID().uuidString)"
        private let cycle: TrainingCycle

        init(context: ModelContext) throws {
            self.context = context
            defaults = try #require(UserDefaults(suiteName: suiteName))
            let profile = AthleteProfile()
            profile.name = "Alex"
            context.insert(profile)
            let block = TrainingBlock()
            block.profile = profile
            context.insert(block)
            cycle = TrainingCycle()
            cycle.block = block
            context.insert(cycle)
        }

        func close() {
            defaults.removePersistentDomain(forName: suiteName)
        }

        var coordinator: SessionCoordinator {
            SessionCoordinator(
                slots: slots, recordings: nil, drafts: SessionDraftStore(defaults: defaults), context: context
            )
        }

        var ctx: SessionContext {
            SessionContext(context: context, allMetrics: [], snapshots: [], increment: 2.5)
        }

        func day(cycling: Bool = false, startedAt: Date? = nil) -> TrainingDay {
            let day = TrainingDay()
            if cycling { day.sessionType = .cycling }
            day.cycle = cycle
            day.date = MissedSkipTests.yesterday
            day.startedAt = startedAt
            context.insert(day)
            context.saveChanges()
            return day
        }
    }

    @Test("Skip all skips every missed day but leaves a ride already under way planned")
    func sr_1b63bc66_ak_hsys_skipAllLeavesRideUnderWay() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let strength = bench.day()
        let ride = bench.day(cycling: true)
        let rideUnderWay = bench.day(cycling: true, startedAt: Self.yesterday)
        let started = bench.day(startedAt: Self.yesterday)

        let skipped = bench.coordinator.skipFromToday([strength, ride, rideUnderWay, started], in: bench.ctx)

        #expect(skipped.map(\.dayID) == [strength.id, ride.id, started.id])
        #expect(strength.status == .skipped)
        #expect(ride.status == .skipped)
        #expect(started.status == .skipped)
        #expect(rideUnderWay.status == .planned)
        #expect(rideUnderWay.startedAt == Self.yesterday)
        #expect(!rideUnderWay.skipsFromToday)
    }

    @Test("Skip from Today lets go of the skipped day's own stopwatch, never another day's")
    func sr_1b63bc66_ak_hsys_skipReleasesOwnStopwatch() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let missed = bench.day(startedAt: Self.yesterday)
        let other = bench.day()
        bench.slots.workoutRaw = ActiveWorkoutState(dayId: missed.id, accumulated: 600, runningSince: nil).encoded()

        _ = bench.coordinator.skipFromToday([missed], in: bench.ctx)
        #expect(bench.slots.workout == nil)

        bench.slots.workoutRaw = ActiveWorkoutState(dayId: other.id, accumulated: 60, runningSince: nil).encoded()
        let next = bench.day()
        _ = bench.coordinator.skipFromToday([next], in: bench.ctx)
        #expect(bench.slots.workout?.dayId == other.id)
    }

    @Test("A day already skipped or trained is not skipped again")
    func sr_1b63bc66_ak_hsys_onlyPlannedDaysSkip() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let done = bench.day()
        done.status = .completed
        done.durationSeconds = 3_000

        let skipped = bench.coordinator.skipFromToday([done], in: bench.ctx)

        #expect(skipped.isEmpty)
        #expect(done.status == .completed)
        #expect(done.durationSeconds == 3_000)
    }

    @Test("Undo puts each skipped day back as it was before the skip")
    func sr_1b63bc66_ak_z8vj_undoRestoresDays() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let strength = bench.day(startedAt: Self.yesterday)
        strength.durationSeconds = 1_200
        strength.timeToFirstSetSeconds = 90
        strength.averageSetGapSeconds = 150
        strength.setGapSampleCount = 4
        let ride = bench.day(cycling: true)

        let skipped = bench.coordinator.skipFromToday([strength, ride], in: bench.ctx)
        #expect(strength.durationSeconds == nil)
        #expect(strength.startedAt == nil)

        let restored = bench.coordinator.undoSkipFromToday(skipped)

        #expect(restored == 2)
        #expect(strength.status == .planned)
        #expect(strength.startedAt == Self.yesterday)
        #expect(strength.durationSeconds == 1_200)
        #expect(strength.timeToFirstSetSeconds == 90)
        #expect(strength.averageSetGapSeconds == 150)
        #expect(strength.setGapSampleCount == 4)
        #expect(ride.status == .planned)
    }

    @Test("Undo leaves a day alone that was reopened or trained since the skip")
    func sr_1b63bc66_ak_z8vj_undoLeavesChangedDays() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let trained = bench.day()
        let reopened = bench.day()
        let skipped = bench.coordinator.skipFromToday([trained, reopened], in: bench.ctx)

        trained.status = .completed
        trained.durationSeconds = 2_400
        reopened.status = .planned
        reopened.startedAt = Self.yesterday.addingTimeInterval(86_400)

        let restored = bench.coordinator.undoSkipFromToday(skipped)

        #expect(restored == 0)
        #expect(trained.status == .completed)
        #expect(trained.durationSeconds == 2_400)
        #expect(reopened.startedAt == Self.yesterday.addingTimeInterval(86_400))
    }

    @Test("Undo brings back the day's own stopwatch and the values staged on its open sets")
    func sr_1b63bc66_ak_z8vj_undoRestoresStopwatchAndDraft() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let missed = bench.day(startedAt: Self.yesterday)
        let stopwatch = ActiveWorkoutState(dayId: missed.id, accumulated: 600, runningSince: nil)
        let draft = TrainingSessionModel.Draft(touched: [UUID()])
        bench.slots.workoutRaw = stopwatch.encoded()
        bench.coordinator.drafts.save(draft, dayID: missed.id)

        let skipped = bench.coordinator.skipFromToday([missed], in: bench.ctx)
        #expect(bench.slots.workout == nil)
        #expect(bench.coordinator.drafts.load(dayID: missed.id) == nil)

        #expect(bench.coordinator.undoSkipFromToday(skipped) == 1)
        #expect(bench.slots.workout == stopwatch)
        #expect(bench.coordinator.drafts.load(dayID: missed.id) == draft)
    }

    @Test("Undo never takes the stopwatch from a day that claimed it after the skip")
    func sr_1b63bc66_ak_z8vj_undoKeepsAnotherDaysStopwatch() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let missed = bench.day(startedAt: Self.yesterday)
        let other = bench.day()
        bench.slots.workoutRaw = ActiveWorkoutState(dayId: missed.id, accumulated: 600, runningSince: nil).encoded()
        let skipped = bench.coordinator.skipFromToday([missed], in: bench.ctx)

        let othersTime = ActiveWorkoutState(dayId: other.id, accumulated: 30, runningSince: nil)
        bench.slots.workoutRaw = othersTime.encoded()

        #expect(bench.coordinator.undoSkipFromToday(skipped) == 1)
        #expect(missed.status == .planned)
        #expect(bench.slots.workout == othersTime)
    }

    @Test("Undo of a day that is gone does nothing")
    func sr_1b63bc66_ak_z8vj_undoOfDeletedDay() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let day = bench.day()
        let skipped = bench.coordinator.skipFromToday([day], in: bench.ctx)
        bench.context.delete(day)
        bench.context.saveChanges()

        #expect(bench.coordinator.undoSkipFromToday(skipped) == 0)
    }
}
