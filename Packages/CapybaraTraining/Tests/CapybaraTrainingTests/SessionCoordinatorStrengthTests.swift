import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The strength session's steps around the stopwatch slot and the staged draft
/// (`StrengthSessionFlow`, issue #676). The session walk plays their sequences against its rules;
/// these pin what each step writes.
@Suite("SessionCoordinator: strength")
@MainActor
struct SessionCoordinatorStrengthTests {

    private static let start = Date(timeIntervalSince1970: 1_800_000_000)

    private static func after(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    /// Two strength days with one exercise of two sets each, over slots and drafts of their own.
    private final class Bench {
        let slots = WalkSlots()
        let context: ModelContext
        let defaults: UserDefaults
        private let suiteName = "SessionCoordinatorStrength-\(UUID().uuidString)"
        private var metrics: [Exercise] = []
        private var cycle: TrainingCycle?
        /// The clock the stores stamp logged sets with.
        var clock = SessionCoordinatorStrengthTests.start

        init(context: ModelContext) throws {
            self.context = context
            defaults = try #require(UserDefaults(suiteName: suiteName))
        }

        func close() {
            defaults.removePersistentDomain(forName: suiteName)
        }

        var drafts: SessionDraftStore { SessionDraftStore(defaults: defaults) }

        var coordinator: SessionCoordinator {
            SessionCoordinator(slots: slots, recordings: nil, drafts: drafts, context: context)
        }

        var ctx: SessionContext {
            SessionContext(context: context, allMetrics: metrics, snapshots: [], increment: 2.5)
        }

        /// The block's one cycle, made with its athlete on first use.
        private func sharedCycle() -> TrainingCycle {
            if let cycle { return cycle }
            let profile = AthleteProfile()
            profile.name = "Lifter"
            context.insert(profile)
            let block = TrainingBlock()
            block.profile = profile
            context.insert(block)
            let made = TrainingCycle()
            made.block = block
            context.insert(made)
            cycle = made
            return made
        }

        func strengthDay() -> TrainingDay {
            let cycle = sharedCycle()
            let curl = Exercise()
            curl.name = "Curl"
            curl.profile = cycle.block?.profile
            context.insert(curl)
            metrics.append(curl)
            let day = TrainingDay()
            day.cycle = cycle
            day.date = SessionCoordinatorStrengthTests.start
            context.insert(day)
            let planned = PlannedExercise()
            planned.exercise = curl
            planned.plannedSets = 2
            planned.plannedReps = 5
            planned.targetRPE = 8
            planned.plannedWeightManual = 20
            planned.day = day
            context.insert(planned)
            context.saveChanges()
            return day
        }

        func rideDay() -> TrainingDay {
            let day = TrainingDay()
            day.sessionType = .cycling
            context.insert(day)
            context.saveChanges()
            return day
        }

        /// A screen's store, with its rows laid out.
        func store(for day: TrainingDay) -> SessionLogStore {
            let store = SessionLogStore()
            store.now = { [unowned self] in self.clock }
            store.materializeSets(for: day, in: ctx)
            return store
        }

        func flow(_ day: TrainingDay, store: SessionLogStore, isReadOnly: Bool = false) -> StrengthSessionFlow {
            coordinator.strength(day, store: store, in: ctx, isReadOnly: isReadOnly)
        }

        func openSet(_ day: TrainingDay) -> (set: LoggedSet, exercise: PlannedExercise)? {
            for exercise in day.sortedExercises {
                if let set = exercise.sortedLoggedSets.first(where: { !TrainingSessionModel.isCompleted($0) }) {
                    return (set, exercise)
                }
            }
            return nil
        }

        /// Logs the day's next open set at `seconds`.
        @discardableResult
        func log(_ day: TrainingDay, store: SessionLogStore, at seconds: TimeInterval) throws
            -> SessionLogStore.CompletionOutcome {
            let target = try #require(openSet(day))
            clock = SessionCoordinatorStrengthTests.after(seconds)
            return flow(day, store: store).toggleCompleted(target.set, exercise: target.exercise, now: clock)
        }

        func elapsed(at seconds: TimeInterval) -> TimeInterval? {
            slots.workout?.elapsed(at: SessionCoordinatorStrengthTests.after(seconds))
        }
    }

    // MARK: - Start

    @Test("Start arms the stopwatch and stamps the start; it is offered only until then")
    func sr_47f14f24_ak_nmkf_startArms() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let day = bench.strengthDay()
        let store = bench.store(for: day)
        let flow = bench.flow(day, store: store)

        #expect(flow.offersStart(now: Self.start))
        #expect(!flow.armTakesOver(now: Self.start))
        flow.arm(now: Self.start)
        #expect(bench.slots.workout?.dayId == day.id)
        #expect(bench.slots.workout?.isRunning == true)
        #expect(day.startedAt == Self.start)
        #expect(!flow.offersStart(now: Self.after(10)))
        #expect(flow.stopwatch != nil)

        // Arming again changes nothing.
        let stopwatch = bench.slots.workoutRaw
        flow.arm(now: Self.after(60))
        #expect(bench.slots.workoutRaw == stopwatch)
        #expect(day.startedAt == Self.start)
    }

    @Test("A read-only screen offers no Start and never arms")
    func sr_47f14f24_ak_nmkf_readOnlyNeverArms() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let day = bench.strengthDay()
        let store = bench.store(for: day)
        let flow = bench.flow(day, store: store, isReadOnly: true)

        #expect(!flow.offersStart(now: Self.start))
        flow.arm(now: Self.start)
        #expect(bench.slots.workoutRaw.isEmpty)
        #expect(day.startedAt == nil)
        #expect(!flow.canResetStart)
    }

    // MARK: - Sets

    @Test("The first logged set arms the stopwatch itself and records no time to the first set")
    func sr_47f14f24_ak_wy7s_firstSetArms() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let day = bench.strengthDay()
        let store = bench.store(for: day)

        let outcome = try bench.log(day, store: store, at: 0)
        #expect(!outcome.didReactivate)
        #expect(bench.slots.workout?.dayId == day.id)
        #expect(bench.slots.workout?.isRunning == true)
        #expect(bench.slots.workout?.firstSetElapsed == nil)
        #expect(day.startedAt == Self.start)
        #expect(day.latestCompletedAt == Self.start)
    }

    @Test("After Start the first logged set records the time to it, once")
    func sr_47f14f24_ak_wy7s_firstSetAfterStartIsMarked() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let day = bench.strengthDay()
        let store = bench.store(for: day)
        bench.flow(day, store: store).arm(now: Self.start)

        try bench.log(day, store: store, at: 90)
        #expect(bench.slots.workout?.firstSetElapsed == 90)
        let outcome = try bench.log(day, store: store, at: 240)
        #expect(bench.slots.workout?.firstSetElapsed == 90)
        // Both sets are logged: the caller finishes the day.
        #expect(outcome.shouldAutoFinishDay)
        #expect(day.status == .planned)
    }

    // MARK: - Take-over

    @Test("Arming takes another strength day's stopwatch and banks its time on that day")
    func sr_8951dff8_ak_v877_takesOverFromStrengthDay() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let first = bench.strengthDay()
        let second = bench.strengthDay()
        let firstStore = bench.store(for: first)
        let secondStore = bench.store(for: second)
        bench.flow(first, store: firstStore).arm(now: Self.start)

        let flow = bench.flow(second, store: secondStore)
        #expect(flow.offersStart(now: Self.after(600)))
        #expect(flow.armTakesOver(now: Self.after(600)))
        flow.arm(now: Self.after(600))
        #expect(bench.slots.workout?.dayId == second.id)
        #expect(bench.elapsed(at: 660) == 60)
        #expect(first.durationSeconds == 600)
        #expect(first.status == .planned)
        #expect(second.startedAt == Self.after(600))

        // The first day's next arm takes its banked time back.
        let back = bench.flow(first, store: firstStore)
        #expect(back.armTakesOver(now: Self.after(900)))
        back.arm(now: Self.after(900))
        #expect(bench.slots.workout?.dayId == first.id)
        #expect(bench.elapsed(at: 900) == 600)
        #expect(first.durationSeconds == nil)
        #expect(second.durationSeconds == 300)
    }

    @Test("A ride that holds the stopwatch keeps it: no Start, and a logged set arms nothing")
    func sr_8951dff8_ak_gjtt_rideKeepsTheStopwatch() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let ride = bench.rideDay()
        let day = bench.strengthDay()
        let store = bench.store(for: day)
        bench.slots.workoutRaw = ActiveWorkoutState.running(dayId: ride.id, startedAt: Self.start).encoded()
        let stopwatch = bench.slots.workoutRaw

        let flow = bench.flow(day, store: store)
        #expect(!flow.offersStart(now: Self.after(60)))
        #expect(!flow.armTakesOver(now: Self.after(60)))
        try bench.log(day, store: store, at: 60)
        #expect(bench.slots.workoutRaw == stopwatch)
        #expect(day.latestCompletedAt == Self.after(60))
        #expect(day.startedAt == nil)
    }

    @Test("A stopwatch whose day is gone is simply replaced")
    func sr_8951dff8_ak_jsr5_staleSlotIsReplaced() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let day = bench.strengthDay()
        let store = bench.store(for: day)
        bench.slots.workoutRaw = ActiveWorkoutState.running(dayId: UUID(), startedAt: Self.start).encoded()

        let flow = bench.flow(day, store: store)
        #expect(!flow.armTakesOver(now: Self.after(60)))
        flow.arm(now: Self.after(60))
        #expect(bench.slots.workout?.dayId == day.id)
    }

    // MARK: - The idle cap

    @Test("The tick caps a session left idle and lets it run on once a set is logged")
    func sr_4e5138c5_ak_x9hg_tickCapsAndResumes() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let day = bench.strengthDay()
        let store = bench.store(for: day)
        let flow = bench.flow(day, store: store)
        flow.arm(now: Self.start)

        flow.tick(now: Self.after(600))
        #expect(bench.slots.workout?.isRunning == true)

        // Live review K-2: the warm-up before the first set keeps the threshold.
        flow.tick(now: Self.after(3_600))
        #expect(bench.slots.workout?.isRunning == false)
        #expect(bench.elapsed(at: 3_600) == IdleSessionNormalizer.defaultIdleThreshold)
        let capped = bench.slots.workoutRaw
        flow.tick(now: Self.after(3_700))
        #expect(bench.slots.workoutRaw == capped)

        try bench.log(day, store: store, at: 4_000)
        flow.tick(now: Self.after(4_001))
        #expect(bench.slots.workout?.isRunning == true)

        // A read-only screen never writes the slot.
        let running = bench.slots.workoutRaw
        bench.flow(day, store: store, isReadOnly: true).tick(now: Self.after(9_000))
        #expect(bench.slots.workoutRaw == running)
    }

    // MARK: - Day lifecycle

    @Test("Finish stamps the stopwatch's time and frees the slot and the draft")
    func sr_a25d52b8_ak_v00w_finishFreesWhatTheDayHeld() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let day = bench.strengthDay()
        let store = bench.store(for: day)
        let flow = bench.flow(day, store: store)
        flow.arm(now: Self.start)
        try bench.log(day, store: store, at: 120)
        bench.drafts.save(TrainingSessionModel.Draft(touched: [UUID()]), dayID: day.id, now: Self.after(130))

        flow.finish(now: Self.after(900))
        #expect(day.status == .completed)
        #expect(day.durationSeconds == 900)
        #expect(day.timeToFirstSetSeconds == 120)
        #expect(bench.slots.workoutRaw.isEmpty)
        #expect(bench.drafts.load(dayID: day.id) == nil)
    }

    @Test("Finishing or skipping a day leaves another day's stopwatch alone")
    func sr_a25d52b8_ak_v00w_finishAndSkipKeepTheOtherStopwatch() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let running = bench.strengthDay()
        let finished = bench.strengthDay()
        let skipped = bench.strengthDay()
        bench.flow(running, store: bench.store(for: running)).arm(now: Self.start)
        let stopwatch = bench.slots.workoutRaw

        bench.flow(finished, store: bench.store(for: finished)).finish(now: Self.after(60))
        #expect(finished.status == .completed)
        #expect(finished.durationSeconds == nil)
        bench.flow(skipped, store: SessionLogStore()).skip()
        #expect(skipped.status == .skipped)
        #expect(bench.slots.workoutRaw == stopwatch)
    }

    @Test("Skip lets go of the day's stopwatch and draft")
    func sr_a25d52b8_ak_v00w_skipFreesWhatTheDayHeld() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let day = bench.strengthDay()
        let store = bench.store(for: day)
        let flow = bench.flow(day, store: store)
        flow.arm(now: Self.start)
        bench.drafts.save(TrainingSessionModel.Draft(touched: [UUID()]), dayID: day.id, now: Self.after(10))

        flow.skip()
        #expect(day.status == .skipped)
        #expect(day.startedAt == nil)
        #expect(bench.slots.workoutRaw.isEmpty)
        #expect(bench.drafts.load(dayID: day.id) == nil)
    }

    @Test("Reopen lets the stopwatch run on from the recorded time, unless another day holds it")
    func sr_a7fc38ca_ak_t0ts_reopenClaimsOnlyAFreeSlot() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let day = bench.strengthDay()
        let store = bench.store(for: day)
        let flow = bench.flow(day, store: store)
        flow.arm(now: Self.start)
        flow.finish(now: Self.after(900))

        bench.flow(day, store: store, isReadOnly: true).reopen(now: Self.after(2_000))
        #expect(day.status == .planned)
        #expect(day.durationSeconds == nil)
        #expect(bench.slots.workout?.dayId == day.id)
        #expect(bench.elapsed(at: 2_060) == 960)

        // Another day holds the stopwatch: the recorded time stays on the day.
        flow.finish(now: Self.after(2_100))
        #expect(day.durationSeconds == 1_000)
        let other = bench.strengthDay()
        bench.flow(other, store: bench.store(for: other)).arm(now: Self.after(2_200))
        let stopwatch = bench.slots.workoutRaw
        bench.flow(day, store: store, isReadOnly: true).reopen(now: Self.after(2_300))
        #expect(day.status == .planned)
        #expect(day.durationSeconds == 1_000)
        #expect(bench.slots.workoutRaw == stopwatch)
    }

    // MARK: - Reset

    @Test("Reset frees the day's stopwatch and draft and lays its rows out afresh")
    func sr_08033b1f_ak_v8n1_resetStart() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let day = bench.strengthDay()
        let store = bench.store(for: day)
        let flow = bench.flow(day, store: store)
        #expect(!flow.canResetStart)

        flow.arm(now: Self.start)
        #expect(flow.canResetStart)
        try bench.log(day, store: store, at: 60)
        bench.drafts.save(TrainingSessionModel.Draft(touched: [UUID()]), dayID: day.id, now: Self.after(70))

        flow.releaseForReset()
        #expect(bench.slots.workoutRaw.isEmpty)
        #expect(bench.drafts.load(dayID: day.id) == nil)
        // The closing screen stages once more for rows that are about to go.
        bench.drafts.save(TrainingSessionModel.Draft(touched: [UUID()]), dayID: day.id, now: Self.after(71))
        bench.coordinator.layOutAfterReset(dayID: day.id, in: bench.ctx)
        #expect(day.startedAt == nil)
        #expect(day.latestCompletedAt == nil)
        #expect(day.sortedExercises.first?.sortedLoggedSets.count == 2)
        #expect(bench.drafts.load(dayID: day.id) == nil)
        #expect(!bench.flow(day, store: bench.store(for: day)).canResetStart)
    }

    // MARK: - The staged draft

    @Test("A staged value outlives its screen; a read-only screen neither saves nor restores")
    func sr_373c24d0_ak_x81y_draftRoundTrip() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let day = bench.strengthDay()
        let store = bench.store(for: day)
        let target = try #require(bench.openSet(day))
        store.model.setRPE(9, set: target.set, exercise: target.exercise, suggestion: nil)

        bench.flow(day, store: store, isReadOnly: true).saveDraft(store.model.draft, now: Self.start)
        #expect(bench.drafts.load(dayID: day.id) == nil)
        bench.flow(day, store: store).saveDraft(store.model.draft, now: Self.start)
        #expect(bench.drafts.load(dayID: day.id)?.pending[target.set.id]?.rpe == 9)

        let readOnly = SessionLogStore()
        bench.flow(day, store: readOnly, isReadOnly: true).restoreDraft()
        #expect(readOnly.model.pending.isEmpty)
        let next = SessionLogStore()
        bench.flow(day, store: next).restoreDraft()
        #expect(next.model.pending[target.set.id]?.rpe == 9)
    }

    @Test("Reopening a finished day with a free stopwatch keeps its start")
    func sr_a7fc38ca_ak_s6cc_reopenKeepsTheStart() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let day = bench.strengthDay()
        let store = bench.store(for: day)
        let flow = bench.flow(day, store: store)
        flow.arm(now: Self.start)
        day.startedAt = Self.start
        flow.finish(now: Self.after(900))

        bench.flow(day, store: store, isReadOnly: true).reopen(now: Self.after(2_000))
        #expect(day.status == .planned)
        #expect(day.startedAt == Self.start)
    }
}
