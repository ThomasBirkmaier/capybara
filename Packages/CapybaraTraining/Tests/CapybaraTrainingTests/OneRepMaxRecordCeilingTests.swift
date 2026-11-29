import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issues #704, #708: a set is a record only when it also stands out above the running 1RM
/// estimate and, after an adopted estimate, above the best of the last six weeks, in the session,
/// in the history's ★ and in a block's progression alike.
@Suite("OneRepMax record ceiling")
@MainActor
struct OneRepMaxRecordCeilingTests {

    // MARK: - Helpers

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }

    /// Noon UTC of the `n`th day after the epoch.
    private func date(_ day: Int) -> Date {
        Date(timeIntervalSince1970: Double(day) * 86_400 + 12 * 3_600)
    }

    private func state(_ day: Int, _ kilograms: Double) -> OneRepMaxEstimate.State {
        .init(
            date: calendar.startOfDay(for: date(day)), kilograms: kilograms,
            relativeDeviation: 0.02, dayReading: kilograms
        )
    }

    private struct Store {
        var container: ModelContainer
        var profile: AthleteProfile
        var block: TrainingBlock
        var lift: Exercise
        var context: ModelContext { container.mainContext }
    }

    private func makeStore() throws -> Store {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = "Lifter"
        context.insert(profile)
        let block = TrainingBlock(); block.profile = profile
        context.insert(block)
        let cycle = TrainingCycle(); cycle.block = block; cycle.isRoot = true
        context.insert(cycle)
        let lift = Exercise(); lift.name = "Bench Press"; lift.kind = .mainLift; lift.profile = profile
        lift.load = .loaded
        context.insert(lift)
        return Store(container: container, profile: profile, block: block, lift: lift)
    }

    /// A day of `store.block` on `date` with one slot of the lift; completed with one triple at
    /// RPE 8 of `weight`, or planned (3 × 3 at RPE 8) without one.
    @discardableResult
    private func day(_ store: Store, on date: Date, triple weight: Double?) -> (TrainingDay, PlannedExercise) {
        let trainingDay = TrainingDay()
        trainingDay.date = date
        trainingDay.sortOrder = store.block.allDays.count
        trainingDay.cycle = store.block.sortedCycles.first
        trainingDay.status = weight == nil ? .planned : .completed
        store.context.insert(trainingDay)
        let slot = PlannedExercise()
        slot.exercise = store.lift
        slot.plannedSets = weight == nil ? 3 : 1
        slot.plannedReps = 3
        slot.targetRPE = 8
        slot.day = trainingDay
        store.context.insert(slot)
        if let weight {
            let set = LoggedSet()
            set.setIndex = 0
            set.weight = weight
            set.reps = 3
            set.rpe = 8
            set.completedAt = date
            set.exercise = slot
            store.context.insert(set)
        }
        return (trainingDay, slot)
    }

    private func snapshot(
        _ store: Store, on date: Date, oneRM: Double, source: OneRMSource = .entered
    ) -> StrengthSnapshot {
        let snapshot = StrengthSnapshot()
        snapshot.effectiveDate = date
        snapshot.oneRepMaxes = [store.lift.id: oneRM]
        snapshot.oneRMSources = [store.lift.id: source]
        snapshot.profile = store.profile
        store.context.insert(snapshot)
        return snapshot
    }

    // MARK: - The ceiling

    @Test("the ceiling is the estimate's upper edge as of before the day")
    func sr_55091f4e_ak_hdb2_ceiling() throws {
        let states = [state(0, 106), state(4, 106), state(8, 106)]
        let value = try #require(OneRepMaxEstimate.recordCeiling(states, before: date(9), calendar: calendar))
        // One day on, the spread has grown by one day's drift.
        let deviation = (0.02 * 0.02 + 0.004 * 0.004).squareRoot()
        #expect(abs(value - 106 * (1 + 1.28 * deviation)) < 1e-9)
    }

    @Test("no ceiling without three measured days before the day, or when the last is over four weeks old")
    func sr_55091f4e_ak_hdb2_ceilingNeedsSupport() {
        let states = [state(0, 106), state(4, 106), state(8, 106)]
        // On the third measured day itself only two days came before.
        #expect(OneRepMaxEstimate.recordCeiling(states, before: date(8), calendar: calendar) == nil)
        #expect(OneRepMaxEstimate.recordCeiling(states, before: date(36), calendar: calendar) != nil)
        #expect(OneRepMaxEstimate.recordCeiling(states, before: date(37), calendar: calendar) == nil)
        #expect(OneRepMaxEstimate.recordCeiling([], before: date(8), calendar: calendar) == nil)
    }

    @Test("the day's own sets don't move the ceiling they are measured against")
    func sr_55091f4e_ak_hdb2_ceilingLeavesOutTheDay() throws {
        let states = [state(0, 106), state(4, 106), state(6, 106), state(8, 200)]
        let value = try #require(OneRepMaxEstimate.recordCeiling(states, before: date(8), calendar: calendar))
        #expect(value < 115)
    }

    @Test("a set stands out when the 1RM it implies lies above the ceiling; always without one")
    func sr_55091f4e_ak_dwgh_standsOut() {
        #expect(OneRepMaxEstimate.standsOut(weight: 100, reps: 1, rpe: 10, above: nil))
        #expect(OneRepMaxEstimate.standsOut(weight: 110, reps: 1, rpe: 10, above: 108))
        #expect(!OneRepMaxEstimate.standsOut(weight: 108, reps: 1, rpe: 10, above: 108))
        // A triple at RPE 8 reads as weight / 0.863.
        #expect(!OneRepMaxEstimate.standsOut(weight: 92.5, reps: 3, rpe: 8, above: 110))
        #expect(OneRepMaxEstimate.standsOut(weight: 100, reps: 3, rpe: 8, above: 110))
        #expect(!OneRepMaxEstimate.standsOut(weight: 0, reps: 3, rpe: 8, above: 110))
    }

    // MARK: - The session

    private func sessionContext(_ store: Store, _ tracked: StrengthSnapshot) -> SessionContext {
        SessionContext(context: store.context, allMetrics: [store.lift], snapshots: [tracked], increment: 2.5)
    }

    /// Logs the first open set of `slot` with a triple at RPE 8 and returns the record offer.
    private func log(
        _ weight: Double, slot: PlannedExercise, day: TrainingDay, session: SessionLogStore, in ctx: SessionContext
    ) throws -> SessionLogStore.OneRepMaxPR? {
        session.materializeSets(for: day, in: ctx)
        let set = try #require(slot.sortedLoggedSets.first { !TrainingSessionModel.isCompleted($0) })
        session.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: weight, reps: 3, rpe: 8)
        return session.toggleCompleted(set, exercise: slot, day: day, in: ctx).newRecord
    }

    @Test("in the session an ordinary set above the tracked max is no record once the estimate says so")
    func sr_55091f4e_ak_vh4k_sessionNeedsAnOutlier() throws {
        let store = try makeStore()
        let now = Date()
        // The tracked max of 100 kg sits below what the last three sessions show (about 106 kg).
        let tracked = snapshot(store, on: now.addingTimeInterval(-30 * 86_400), oneRM: 100)
        for daysAgo in [9.0, 5.0, 2.0] {
            day(store, on: now.addingTimeInterval(-daysAgo * 86_400), triple: 91.5)
        }
        let (today, slot) = day(store, on: now, triple: nil)
        try store.context.save()
        let session = SessionLogStore()
        let ctx = sessionContext(store, tracked)

        // 92.5 × 3 @ 8 reads as 107 kg: above the tracked max, within the estimate's spread.
        let ordinary = try log(92.5, slot: slot, day: today, session: session, in: ctx)
        #expect(ordinary == nil)
        // 100 × 3 @ 8 reads as 116 kg: above the spread. The set before didn't use up the prompt.
        let outlier = try log(100, slot: slot, day: today, session: session, in: ctx)
        #expect(outlier?.currentValue == 100)
        #expect((outlier?.newValue ?? 0) > 110)
    }

    @Test("without a supported estimate the session keeps the old test")
    func sr_55091f4e_ak_vh4k_sessionWithoutEstimate() throws {
        let store = try makeStore()
        let now = Date()
        let tracked = snapshot(store, on: now.addingTimeInterval(-30 * 86_400), oneRM: 100)
        // Two measured days are not enough for a ceiling.
        for daysAgo in [5.0, 2.0] {
            day(store, on: now.addingTimeInterval(-daysAgo * 86_400), triple: 91.5)
        }
        let (today, slot) = day(store, on: now, triple: nil)
        try store.context.save()

        let record = try log(
            92.5, slot: slot, day: today, session: SessionLogStore(), in: sessionContext(store, tracked)
        )
        #expect(record != nil)
    }

    // MARK: - The ★

    @Test("the ★ of the history and of the block's progression follow the same rule")
    func sr_55091f4e_ak_b9mr_starNeedsAnOutlier() throws {
        let store = try makeStore()
        let tracked = snapshot(store, on: date(-10), oneRM: 100)
        // Three days at about 106 kg (each above the tracked 100, no ceiling yet), an ordinary
        // day at 107 kg (within the spread), then an outlier at 116 kg.
        for (offset, weight) in [(0, 91.5), (4, 91.5), (8, 91.5), (12, 92.5), (16, 100)] {
            day(store, on: date(offset), triple: weight)
        }
        try store.context.save()

        let history = ExerciseHistory.points(
            for: store.lift, allMetrics: [store.lift], snapshots: [tracked], increment: 2.5, calendar: calendar
        )
        #expect(history.map(\.isRecord) == [true, true, true, false, true])
        let progression = LiftProgression.points(
            in: store.block, exerciseID: store.lift.id, allMetrics: [store.lift], snapshots: [tracked],
            increment: 2.5, calendar: calendar
        )
        #expect(progression.map(\.isRecord) == [true, true, true, false, true])
    }

    // MARK: - After an adopted estimate (issue #708)

    private func measurement(_ day: Int, _ weight: Double, reps: Int, rpe: Double) -> OneRepMaxEstimate.Measurement {
        .init(date: calendar.startOfDay(for: date(day)), weight: weight, reps: reps, rpe: rpe)
    }

    @Test("the recent best is the highest reliable set of the six weeks before the day")
    func sr_55091f4e_ak_jk1z_recentBest() {
        let history = OneRepMaxEstimate.RecordHistory(
            measurements: [
                measurement(0, 100, reps: 1, rpe: 10),
                // Ten reps and an RPE of 6 are no reliable estimate, however high they read.
                measurement(10, 120, reps: 10, rpe: 8),
                measurement(20, 110, reps: 5, rpe: 6),
                measurement(30, 95, reps: 1, rpe: 10)
            ],
            calendar: calendar
        )
        #expect(history.recentBest(before: date(40), calendar: calendar) == 100)
        // The day itself is left out, and day 0 has left the window 42 days later.
        #expect(history.recentBest(before: date(30), calendar: calendar) == 100)
        #expect(history.recentBest(before: date(42), calendar: calendar) == 95)
        #expect(history.recentBest(before: date(80), calendar: calendar) == nil)
        #expect(OneRepMaxEstimate.RecordHistory.none.recentBest(before: date(40), calendar: calendar) == nil)
    }

    @Test("only a max adopted from the estimate raises the baseline to the recent best")
    func sr_55091f4e_ak_jk1z_barBaseline() {
        let history = OneRepMaxEstimate.RecordHistory(
            measurements: [measurement(0, 110, reps: 1, rpe: 10)], calendar: calendar
        )
        func baseline(_ tracked: Double, _ source: OneRMSource?) -> Double {
            history.bar(tracked: tracked, source: source, before: date(10), calendar: calendar).baseline
        }
        #expect(baseline(100, .entered) == 100)
        #expect(baseline(100, .projected) == 100)
        #expect(baseline(100, nil) == 100)
        #expect(baseline(100, .estimated) == 110)
        #expect(baseline(115, .estimated) == 115)
    }

    @Test("after an adopted estimate the session compares with the best of the last six weeks")
    func sr_55091f4e_ak_jk1z_sessionAfterAnAdoptedEstimate() throws {
        // A strong day (116 kg) and two weaker ones (102 kg): estimate about 106, ceiling about 110.
        func offer(source: OneRMSource) throws -> SessionLogStore.OneRepMaxPR? {
            let store = try makeStore()
            let now = Date()
            let tracked = snapshot(store, on: now.addingTimeInterval(-30 * 86_400), oneRM: 100, source: source)
            for (daysAgo, weight) in [(9.0, 100.0), (5.0, 88.0), (2.0, 88.0)] {
                day(store, on: now.addingTimeInterval(-daysAgo * 86_400), triple: weight)
            }
            let (today, slot) = day(store, on: now, triple: nil)
            try store.context.save()
            // 97.5 × 3 @ 8 reads as 113 kg: above the tracked 100 and above the estimate's spread,
            // below the 116 kg of nine days ago.
            return try log(
                97.5, slot: slot, day: today, session: SessionLogStore(), in: sessionContext(store, tracked)
            )
        }
        #expect(try offer(source: .entered) != nil)
        #expect(try offer(source: .estimated) == nil)
    }

    @Test("the ★ follows: an adopted estimate in force, and one adopted the morning of a record")
    func sr_55091f4e_ak_jk1z_starAfterAnAdoptedEstimate() throws {
        func stars(_ sets: [(Int, Double)], snapshots: (Store) -> [StrengthSnapshot]) throws -> [Bool] {
            let store = try makeStore()
            for (offset, weight) in sets {
                day(store, on: date(offset), triple: weight)
            }
            let tracked = snapshots(store)
            try store.context.save()
            return ExerciseHistory.points(
                for: store.lift, allMetrics: [store.lift], snapshots: tracked, increment: 2.5, calendar: calendar
            ).map(\.isRecord)
        }
        // 87.5 × 3 @ 8 is exactly what a max of 100 prescribes, so days 4 and 8 are no records.
        let ordinary = [(0, 100.0), (4, 87.5), (8, 87.5), (12, 97.5)]
        // An entered max of 100: day 12 (113 kg) beats it and the spread.
        #expect(try stars(ordinary) { [snapshot($0, on: date(-10), oneRM: 100)] } == [true, false, false, true])
        // The same max adopted from the estimate: day 12 doesn't beat the 116 kg of day 0.
        #expect(try stars(ordinary) { [snapshot($0, on: date(-10), oneRM: 100, source: .estimated)] }
            == [true, false, false, false])

        // Day 12: the estimate (106) was adopted in the morning, then 105 × 3 @ 8 (122 kg) was
        // celebrated and adopted, overwriting the morning's value in place. The max from before
        // the day was 125; the ★ still shows, measured against the best of the last six weeks.
        let record = [(0, 100.0), (4, 87.5), (8, 87.5), (12, 105.0)]
        let adopted = try stars(record) { store in
            [
                snapshot(store, on: date(-10), oneRM: 125),
                snapshot(store, on: date(12).addingTimeInterval(-3_600), oneRM: 122.5, source: .projected)
            ]
        }
        #expect(adopted == [false, false, false, true])
    }
}
