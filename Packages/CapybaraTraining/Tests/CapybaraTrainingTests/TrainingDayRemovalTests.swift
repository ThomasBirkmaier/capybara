import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #569: deleting one session, and what the confirmation says it takes with it.
@Suite("TrainingDayRemoval")
@MainActor
struct TrainingDayRemovalTests {

    /// A block with one cycle holding a strength day (one exercise, `logged` recorded sets plus
    /// one open row) and a planned ride on the same date.
    private func makeDays(
        in context: ModelContext, logged: Int
    ) throws -> (cycle: TrainingCycle, strength: TrainingDay, ride: TrainingDay) {
        let block = TrainingBlock(); context.insert(block)
        let cycle = TrainingCycle(); cycle.block = block; context.insert(cycle)

        let strength = TrainingDay(); strength.cycle = cycle; context.insert(strength)
        let exercise = PlannedExercise(); exercise.plannedSets = logged + 1; exercise.day = strength
        context.insert(exercise)
        for index in 0...logged {
            let set = LoggedSet()
            set.setIndex = index
            set.reps = 5
            if index < logged {
                set.weight = 80
                set.completedAt = Date()
            }
            set.exercise = exercise
            context.insert(set)
        }

        let ride = TrainingDay(); ride.cycle = cycle; ride.sessionType = .cycling; ride.rideName = "Z2"
        ride.sortOrder = 1
        context.insert(ride)
        try context.save()
        return (cycle, strength, ride)
    }

    @Test("delete removes the day with its exercises and sets, and leaves the other day alone")
    func sr_e7c60af8_ak_mnxp_deleteCascades() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let days = try makeDays(in: context, logged: 2)
        let rideID = days.ride.id

        #expect(TrainingDayRemoval.delete(days.strength, context: context))

        #expect(try context.fetchCount(FetchDescriptor<PlannedExercise>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<LoggedSet>()) == 0)
        let remaining = try context.fetch(FetchDescriptor<TrainingDay>())
        #expect(remaining.map(\.id) == [rideID])
        #expect(days.cycle.sortedDays.map(\.id) == [rideID])
    }

    @Test("delete takes a finished ride too")
    func sr_e7c60af8_ak_mnxp_deleteFinishedRide() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let days = try makeDays(in: context, logged: 0)
        days.ride.status = .completed
        days.ride.startedAt = Date()
        try context.save()

        #expect(TrainingDayRemoval.delete(days.ride, context: context))

        #expect(try context.fetch(FetchDescriptor<TrainingDay>()).map(\.id) == [days.strength.id])
    }

    @Test("loss counts only the sets the athlete recorded, not the pre-filled rows")
    func sr_e7c60af8_ak_h48k_lossCountsRecordedSets() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let logged = try makeDays(in: context, logged: 2)
        #expect(TrainingDayRemoval.loss(of: logged.strength) == .sets(2))

        let fresh = try makeDays(in: context, logged: 0)
        #expect(TrainingDayRemoval.loss(of: fresh.strength) == .nothing)
    }

    @Test("loss of a ride: nothing while only planned, the ride once started or ridden")
    func sr_e7c60af8_ak_q7gc_lossOfRide() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let days = try makeDays(in: context, logged: 0)
        #expect(TrainingDayRemoval.loss(of: days.ride) == .nothing)

        days.ride.startedAt = Date()
        #expect(TrainingDayRemoval.loss(of: days.ride) == .ride)

        days.ride.startedAt = nil
        days.ride.status = .completed
        #expect(TrainingDayRemoval.loss(of: days.ride) == .ride)
    }

    private struct DiskFull: Error {}

    @Test("With saves failing, a delete and an activity import change nothing and keep the sets that wait")
    func sr_e7c60af8_ak_zn53_failedDeleteKeepsWaitingSets() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let day = TrainingDay()
        let slot = PlannedExercise()
        context.insert(day)
        context.insert(slot)
        slot.day = day
        try context.save()
        let set = LoggedSet()
        set.weight = 100
        set.exercise = slot
        context.insert(set)

        #expect(!TrainingDayRemoval.delete(day, context: context) { _ in throw DiskFull() })
        #expect(slot.loggedSets.map(\.weight) == [100])
        #expect(SaveHealth.isFailing(context))
        #expect(throws: DiskFull.self) {
            try ActivityImport.insert([], into: context) { _ in throw DiskFull() }
        }
        #expect(slot.loggedSets.map(\.weight) == [100])

        // Space again: what waited is stored, and a delete that fails only then undoes just itself.
        var saves = 0
        #expect(!TrainingDayRemoval.delete(day, context: context) { context in
            saves += 1
            guard saves == 1 else { throw DiskFull() }
            try context.save()
        })
        #expect(!SaveHealth.isFailing(context))
        #expect(try context.fetch(FetchDescriptor<LoggedSet>()).map(\.weight) == [100])
        #expect(try context.fetchCount(FetchDescriptor<TrainingDay>()) == 1)
    }
}
