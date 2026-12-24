import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Review 27: a block planned ahead plans with the 1RMs valid until anything of it is trained,
/// so a test between planning and the first session reaches it.
@Suite("1RMs of a block not trained yet")
@MainActor
struct UnstartedBlockOneRepMaxTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }()

    private func date(_ day: Int) -> Date {
        Date(timeIntervalSince1970: Double(day) * 86_400 + 12 * 3_600)
    }

    private struct Store {
        let container: ModelContainer
        let profile: AthleteProfile
        let lift: Exercise
        let history: StrengthSnapshot
        var context: ModelContext { container.mainContext }
    }

    /// Alex's squat at 150 kg from day 0 on.
    private func makeStore() throws -> Store {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = "Alex"
        context.insert(profile)
        let lift = Exercise(); lift.name = "Squat"; lift.kind = .mainLift; lift.profile = profile
        lift.load = .loaded
        context.insert(lift)
        let history = StrengthSnapshot()
        history.effectiveDate = date(0)
        history.oneRepMaxes = [lift.id: 150]
        history.profile = profile
        context.insert(history)
        return Store(container: container, profile: profile, lift: lift, history: history)
    }

    /// A block of `store` from `start`, pinning `pin`; `trained` adds a completed first day.
    private func block(_ store: Store, start: Int, pin: Double, trained: Bool = false) -> TrainingBlock {
        let block = TrainingBlock()
        block.startDate = calendar.startOfDay(for: date(start))
        block.plannedOneRepMaxes = [store.lift.id: pin]
        block.profile = store.profile
        store.context.insert(block)
        let cycle = TrainingCycle(); cycle.block = block; cycle.isRoot = true
        store.context.insert(cycle)
        let day = TrainingDay()
        day.date = date(start)
        day.cycle = cycle
        day.status = trained ? .completed : .planned
        store.context.insert(day)
        return block
    }

    @Test("A 1RM recorded before the first session reaches the block; one deleted again goes back")
    func sr_f78ae9ac_ak_r5n7_followsUntilTrained() throws {
        let store = try makeStore()
        let planned = block(store, start: 10, pin: 150)
        let fromClaude = block(store, start: 10, pin: 140)
        let running = block(store, start: 2, pin: 150, trained: true)

        // Friday's test, three days before the planned block starts.
        let test = OneRepMax.record(
            165, for: store.lift.id, profile: store.profile, snapshots: [store.history],
            context: store.context, at: date(7), calendar: calendar, now: date(7)
        )
        #expect(planned.plannedOneRepMaxes[store.lift.id] == 165)
        #expect(fromClaude.plannedOneRepMaxes[store.lift.id] == 140)
        #expect(running.plannedOneRepMaxes[store.lift.id] == 150)

        OneRepMax.removeChangePoint(
            for: store.lift.id, at: date(7), snapshots: [store.history, test], context: store.context,
            calendar: calendar
        )
        #expect(planned.plannedOneRepMaxes[store.lift.id] == 150)
        #expect(fromClaude.plannedOneRepMaxes[store.lift.id] == 140)
        #expect(running.plannedOneRepMaxes[store.lift.id] == 150)
    }

    @Test("A block whose start has passed but holds nothing trained follows a 1RM recorded today")
    func sr_f78ae9ac_ak_r5n7_startPassedNothingTrained() throws {
        let store = try makeStore()
        let waiting = block(store, start: 5, pin: 150)

        OneRepMax.record(
            160, for: store.lift.id, profile: store.profile, snapshots: [store.history],
            context: store.context, calendar: calendar, now: date(8)
        )
        #expect(waiting.plannedOneRepMaxes[store.lift.id] == 160)
    }

    @Test("Once a session is logged, a new 1RM leaves the block's frozen value alone")
    func sr_f78ae9ac_ak_cps2_frozenOnceTrained() throws {
        let store = try makeStore()
        let planned = block(store, start: 10, pin: 150)
        let firstDay = try #require(planned.sortedCycles.first?.days.first)
        firstDay.status = .completed

        OneRepMax.record(
            165, for: store.lift.id, profile: store.profile, snapshots: [store.history],
            context: store.context, calendar: calendar, now: date(11)
        )
        #expect(planned.plannedOneRepMaxes[store.lift.id] == 150)
    }
}
