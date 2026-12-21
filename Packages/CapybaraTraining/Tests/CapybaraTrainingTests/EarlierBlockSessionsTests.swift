import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The result rows of an earlier block's sessions: the session summary's figures per day and a
/// mark only where the session left the plan or set a best of a main lift.
@Suite("EarlierBlockSessions")
@MainActor
struct EarlierBlockSessionsTests {

    // MARK: - Fixtures

    private struct Store {
        var container: ModelContainer
        var profile: AthleteProfile
        var block: TrainingBlock
        var context: ModelContext { container.mainContext }
    }

    private func makeStore() throws -> Store {
        let container = try TestSchema.makeContainer()
        let profile = AthleteProfile(); profile.name = "Alex"
        container.mainContext.insert(profile)
        let block = TrainingBlock(); block.profile = profile
        container.mainContext.insert(block)
        let cycle = TrainingCycle(); cycle.block = block; cycle.isRoot = true
        container.mainContext.insert(cycle)
        return Store(container: container, profile: profile, block: block)
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }

    private func date(_ day: Int) -> Date {
        Date(timeIntervalSince1970: Double(day) * 86_400 + 12 * 3_600)
    }

    private func makeExercise(_ name: String, store: Store, kind: ExerciseKind = .accessory) -> Exercise {
        let metric = Exercise()
        metric.name = name
        metric.kind = kind
        metric.target = .reps
        metric.load = .loaded
        metric.profile = store.profile
        store.context.insert(metric)
        return metric
    }

    private func makeDay(_ store: Store, day: Int, status: TrainingDayStatus = .completed) -> TrainingDay {
        let trainingDay = TrainingDay()
        trainingDay.date = date(day)
        trainingDay.sortOrder = day
        trainingDay.cycle = store.block.sortedCycles.first
        trainingDay.status = status
        store.context.insert(trainingDay)
        return trainingDay
    }

    @discardableResult
    private func plan(
        _ metric: Exercise, day: TrainingDay, store: Store, sets: Int = 3, reps: Int = 5, rpe: Double = 8
    ) -> PlannedExercise {
        let slot = PlannedExercise()
        slot.exercise = metric
        slot.plannedSets = sets
        slot.plannedReps = reps
        slot.targetRPE = rpe
        slot.sortOrder = day.exercises.count
        slot.day = day
        store.context.insert(slot)
        return slot
    }

    // swiftlint:disable large_tuple
    private func log(
        _ slot: PlannedExercise, _ sets: [(reps: Int, weight: Double, rpe: Double?)], day: Int, store: Store
    ) {
        for (index, entry) in sets.enumerated() {
            let set = LoggedSet()
            set.setIndex = index
            set.reps = entry.reps
            set.weight = entry.weight
            set.rpe = entry.rpe
            set.completedAt = date(day).addingTimeInterval(Double(index) * 180)
            set.exercise = slot
            store.context.insert(set)
        }
    }

    // swiftlint:enable large_tuple

    private func results(_ store: Store) -> [UUID: EarlierBlockSessions.Result] {
        EarlierBlockSessions.results(
            for: store.block, allMetrics: [], snapshots: [], increment: 2.5, oneRMIncrement: 2.5,
            calendar: calendar
        )
    }

    private func deviations(_ marks: [EarlierBlockSessions.Mark]) -> [EarlierBlockSessions.Mark] {
        marks.filter { $0 != .record }
    }

    // MARK: - Result

    @Test("A session's row gives the main lift's top set, its e1RM and the change since last time")
    func sr_7144be_ak_rc2f_topSetAndEstimate() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let first = makeDay(store, day: 1)
        log(plan(squat, day: first, store: store), [(5, 135, 8), (5, 135, 8), (5, 135, 8)], day: 1, store: store)
        let second = makeDay(store, day: 8)
        log(plan(squat, day: second, store: store), [(5, 140, 8), (5, 140, 8), (5, 140, 8)], day: 8, store: store)

        let row = try #require(results(store)[second.id])
        let topSet = try #require(row.topSet)
        #expect(topSet.name == "Squat" && topSet.sets == 3 && topSet.reps == 5 && topSet.weight == 140)
        let previous = try #require(OneRepMax.estimated(weight: 135, reps: 5, rpe: 8))
        let current = try #require(OneRepMax.estimated(weight: 140, reps: 5, rpe: 8))
        let estimate = try #require(row.estimatedOneRM)
        let change = try #require(row.oneRMChange)
        #expect(abs(estimate - current) < 0.001)
        #expect(abs(change - (current - previous)) < 0.001)
    }

    @Test("A session done as planned without a best carries no mark")
    func sr_7144be_ak_tqxt_asPlannedNoMark() throws {
        let store = try makeStore()
        let curl = makeExercise("Curl", store: store)
        let day = makeDay(store, day: 1)
        log(plan(curl, day: day, store: store, reps: 10), [(10, 20, 8), (10, 20, 8), (10, 20, 8)], day: 1, store: store)

        let row = try #require(results(store)[day.id])
        #expect(row.marks.isEmpty)
        #expect(row.hasSets)
        #expect(row.topSet?.name == "Curl")
        #expect(row.estimatedOneRM == nil)
    }

    @Test("A best of a main lift or of the lead is marked; another accessory's heaviest set is not")
    func sr_7144be_ak_xrnp_recordOnlyForMainLifts() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let curl = makeExercise("Curl", store: store)

        let first = makeDay(store, day: 1)
        log(plan(squat, day: first, store: store), [(5, 135, 8), (5, 135, 8), (5, 135, 8)], day: 1, store: store)
        log(plan(curl, day: first, store: store, reps: 10), [(10, 20, 8)], day: 1, store: store)

        // Heavier squat: a best of the main lift.
        let second = makeDay(store, day: 8)
        log(plan(squat, day: second, store: store), [(5, 140, 8), (5, 140, 8), (5, 140, 8)], day: 8, store: store)

        // A lighter squat, but the heaviest curl so far: no mark.
        let third = makeDay(store, day: 15)
        log(plan(squat, day: third, store: store), [(5, 120, 8), (5, 120, 8), (5, 120, 8)], day: 15, store: store)
        log(plan(curl, day: third, store: store, reps: 10), [(10, 25, 8)], day: 15, store: store)

        // Curl alone leads the session: its heaviest set is the session's best.
        let fourth = makeDay(store, day: 22)
        log(plan(curl, day: fourth, store: store, reps: 10), [(10, 30, 8)], day: 22, store: store)

        let rows = results(store)
        #expect(rows[second.id]?.marks.contains(.record) == true)
        #expect(rows[third.id]?.marks.contains(.record) == false)
        #expect(rows[fourth.id]?.marks.contains(.record) == true)
    }

    @Test("Sets left out, short reps and an RPE 0.5 above plan are each marked; 0.4 above is not")
    func sr_7144be_ak_r41h_deviationsMarked() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)

        let hard = makeDay(store, day: 1)
        log(
            plan(squat, day: hard, store: store, sets: 4),
            [(5, 140, 9), (5, 140, 9), (3, 140, 10)], day: 1, store: store
        )
        let slightlyHard = makeDay(store, day: 8)
        log(
            plan(squat, day: slightlyHard, store: store),
            [(5, 100, 8.4), (5, 100, 8.4), (5, 100, 8.4)], day: 8, store: store
        )
        let half = makeDay(store, day: 15)
        log(
            plan(squat, day: half, store: store),
            [(5, 100, 8.5), (5, 100, 8.5), (5, 100, 8.5)], day: 15, store: store
        )

        let rows = results(store)
        let hardMarks = deviations(try #require(rows[hard.id]).marks)
        #expect(hardMarks.count == 3)
        #expect(hardMarks.first == .setsMissing(done: 3, planned: 4))
        #expect(hardMarks.dropFirst().first == .setsShort(full: 2, compared: 3))
        guard case let .rpeAbovePlan(deviation)? = hardMarks.last else {
            Issue.record("expected an RPE mark, got \(hardMarks)")
            return
        }
        #expect(abs(deviation - 4.0 / 3.0) < 0.001)

        #expect(deviations(try #require(rows[slightlyHard.id]).marks).isEmpty)
        let halfMarks = deviations(try #require(rows[half.id]).marks)
        #expect(halfMarks.count == 1)
        let isRPEMark: Bool
        if case .rpeAbovePlan? = halfMarks.first { isRPEMark = true } else { isRPEMark = false }
        #expect(isRPEMark, "expected an RPE mark, got \(halfMarks)")
    }

    @Test("Skipped sessions and rides have no result; a completed session without sets has no figures")
    func sr_7144be_ak_dx2q_noResultWithoutTraining() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)

        let skipped = makeDay(store, day: 1, status: .skipped)
        plan(squat, day: skipped, store: store)
        let ride = makeDay(store, day: 2)
        ride.sessionType = .cycling
        let empty = makeDay(store, day: 3)
        plan(squat, day: empty, store: store)

        let rows = results(store)
        #expect(rows[skipped.id] == nil)
        #expect(rows[ride.id] == nil)
        let emptyRow = try #require(rows[empty.id])
        #expect(!emptyRow.hasSets)
        #expect(emptyRow.topSet == nil && emptyRow.estimatedOneRM == nil)
        #expect(emptyRow.marks.isEmpty)
    }

    @Test("Each row shows the same figures as its own session's summary")
    func sr_7144be_ak_xfbn_sameAsSessionSummary() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let bench = makeExercise("Bench Press", store: store, kind: .mainLift)
        var days: [TrainingDay] = []
        for (index, weight) in [130.0, 135, 132.5, 140].enumerated() {
            let number = 1 + index * 3
            let day = makeDay(store, day: number)
            log(plan(squat, day: day, store: store), [(5, weight, 8), (5, weight, 8.5)], day: number, store: store)
            log(plan(bench, day: day, store: store), [(5, weight - 40, 7.5)], day: number, store: store)
            days.append(day)
        }

        let rows = results(store)
        for day in days {
            let summary = StrengthSessionSummary.summary(
                of: day, allMetrics: [], snapshots: [], increment: 2.5, oneRMIncrement: 2.5, calendar: calendar
            )
            let row = try #require(rows[day.id])
            let lead = summary.mainLifts.first { $0.id == summary.headline.lead?.exerciseID }
            #expect(row.topSet == summary.headline.lead)
            #expect(row.estimatedOneRM == lead?.estimatedOneRM)
            #expect(row.oneRMChange == summary.headline.oneRMChange)
            #expect(row.marks.contains(.record) == !summary.records.isEmpty)
        }
    }
}
