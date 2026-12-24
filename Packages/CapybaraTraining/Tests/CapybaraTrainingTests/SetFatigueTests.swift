import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #1091: a later set at the same reps and RPE is planned lighter, by the lift's fatigue
/// per set, and every reader of a planned row counts the sets before it the same way.
@Suite("Set fatigue")
@MainActor
struct SetFatigueTests {

    private struct Fixture {
        let container: ModelContainer
        let squat: Exercise
        let bench: Exercise
        let snapshot: StrengthSnapshot
        let day: TrainingDay
        var context: ModelContext { container.mainContext }
    }

    private func makeFixture(squatOneRM: Double = 200) throws -> Fixture {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); context.insert(profile)
        let squat = Exercise(); squat.name = "Squat"; squat.kind = .mainLift; squat.profile = profile
        context.insert(squat)
        let bench = Exercise(); bench.name = "Bench Press"; bench.kind = .mainLift; bench.profile = profile
        context.insert(bench)
        let snapshot = StrengthSnapshot()
        snapshot.oneRepMaxes = [squat.id: squatOneRM, bench.id: 100]
        snapshot.profile = profile
        context.insert(snapshot)
        let block = TrainingBlock(); block.profile = profile; context.insert(block)
        let cycle = TrainingCycle(); cycle.block = block; context.insert(cycle)
        let day = TrainingDay(); day.cycle = cycle; context.insert(day)
        return Fixture(container: container, squat: squat, bench: bench, snapshot: snapshot, day: day)
    }

    @discardableResult
    private func slot(
        _ exercise: Exercise, sets: Int, reps: Int = 5, rpe: Double = 8, order: Int, in fixture: Fixture
    ) -> PlannedExercise {
        let planned = PlannedExercise()
        planned.exercise = exercise
        planned.plannedSets = sets
        planned.plannedReps = reps
        planned.targetRPE = rpe
        planned.sortOrder = order
        planned.day = fixture.day
        fixture.day.exercises.append(planned)
        fixture.context.insert(planned)
        return planned
    }

    /// Materializes row `index` of `planned`; `skipped` checks it off without a value.
    @discardableResult
    private func row(_ index: Int, of planned: PlannedExercise, skipped: Bool = false, in fixture: Fixture) -> LoggedSet {
        let set = LoggedSet()
        set.setIndex = index
        set.exercise = planned
        if skipped { set.completedAt = Date() }
        planned.loggedSets.append(set)
        fixture.context.insert(set)
        return set
    }

    private func range(_ planned: PlannedExercise, row: Int, in fixture: Fixture) -> WeightSuggestion.Range? {
        SessionSuggestions.range(
            for: planned, row: row, allMetrics: [fixture.squat, fixture.bench], snapshot: fixture.snapshot,
            block: nil, increment: 2.5
        )
    }

    @Test("3 × 5 at RPE 8: the second set is about 2 % and the third about 4 % lighter")
    func sr_8d9c897d_ak_q2k5_laterSetsLighter() throws {
        let fixture = try makeFixture()
        let squat = slot(fixture.squat, sets: 3, order: 0, in: fixture)
        let mids = (0..<3).map { WeightSuggestion.midpoint(oneRM: 200, reps: 5, targetRPE: 8, priorSets: $0) }
        #expect(abs(mids[1] / mids[0] - exp(-0.02)) < 1e-12)
        #expect(abs(mids[2] / mids[0] - exp(-0.04)) < 1e-12)
        let weights = (0..<3).map { range(squat, row: $0, in: fixture)?.mid }
        #expect(weights == mids.map { WeightSuggestion.rounded($0, to: 2.5) })
        // 162.2 → 162.5, 159.0 → 160, 155.8 → 155.
        #expect(weights == [162.5, 160, 155])
        // A fresh set reads the table, as before.
        #expect(mids[0] == 200 * RPETable.fraction(reps: 5, rpe: 8))
    }

    @Test("a second slot of the same exercise counts the first slot's sets, without skipped ones")
    func sr_8d9c897d_ak_fmfh_countsEarlierSlots() throws {
        let fixture = try makeFixture()
        let first = slot(fixture.squat, sets: 3, order: 0, in: fixture)
        row(0, of: first, in: fixture)
        row(1, of: first, skipped: true, in: fixture)
        row(2, of: first, in: fixture)
        slot(fixture.bench, sets: 4, order: 1, in: fixture)
        let second = slot(fixture.squat, sets: 2, rpe: 7, order: 2, in: fixture)

        // Within the slot: the skipped row doesn't count for the one after it.
        #expect(SetPosition.priorSets(beforeRow: 1, of: first) == 1)
        #expect(SetPosition.priorSets(beforeRow: 2, of: first) == 1)
        // Two squat sets came before (three rows, one skipped); the bench press doesn't count.
        #expect(SetPosition.priorSets(beforeRow: 0, of: second) == 2)
        #expect(SetPosition.priorSets(beforeRow: 1, of: second) == 3)
        #expect(range(second, row: 0, in: fixture)?.mid == WeightSuggestion.range(
            oneRM: 200, reps: 5, targetRPE: 7, increment: 2.5, priorSets: 2
        )?.mid)

        // A skipped earlier slot counts only what was lifted in it.
        first.status = .skipped
        first.sortedLoggedSets[0].weight = 150
        first.sortedLoggedSets[0].reps = 5
        first.sortedLoggedSets[0].completedAt = Date()
        #expect(SetPosition.priorSets(beforeRow: 0, of: second) == 1)
        // A substitute counts for the exercise done, not the one planned.
        second.loggedExercise = fixture.bench
        #expect(SetPosition.priorSets(beforeRow: 0, of: second) == 4)
    }

    @Test("a ramp-up row planned without a target RPE tires nothing")
    func sr_8d9c897d_ak_fmfh_rampUpRowsDontCount() throws {
        let fixture = try makeFixture()
        let squat = slot(fixture.squat, sets: 4, order: 0, in: fixture)
        squat.updateSetPlans([SetPlan(reps: 5, rpe: 0), SetPlan(reps: 5, rpe: 8), SetPlan(reps: 5, rpe: 8),
                              SetPlan(reps: 5, rpe: 8)])
        #expect((0..<4).map { SetPosition.priorSets(beforeRow: $0, of: squat) } == [0, 0, 1, 2])
        let later = slot(fixture.squat, sets: 1, order: 1, in: fixture)
        #expect(SetPosition.priorSets(beforeRow: 0, of: later) == 3)
    }

    @Test("the session's suggestion and the planned tonnage use the same weight for each set")
    func sr_8d9c897d_ak_qbj2_sameWeightEverywhere() throws {
        let fixture = try makeFixture()
        let squat = slot(fixture.squat, sets: 4, order: 0, in: fixture)
        squat.updateSetPlans([SetPlan(reps: 3, rpe: 9), SetPlan(reps: 5, rpe: 8), SetPlan(reps: 5, rpe: 8),
                              SetPlan(reps: 5, rpe: 8)])
        for index in 0..<4 { row(index, of: squat, in: fixture) }
        let store = SessionLogStore()
        let session = SessionContext(
            context: fixture.context, allMetrics: [fixture.squat, fixture.bench], snapshots: [fixture.snapshot],
            increment: 2.5
        )
        var sessionSum = 0.0
        for set in squat.sortedLoggedSets {
            let suggested = try #require(store.suggestion(for: squat, set: set, on: fixture.day.date, in: session))
            #expect(suggested == range(squat, row: set.setIndex, in: fixture))
            sessionSum += Double(squat.plan(forSet: set.setIndex).reps) * suggested.mid
        }
        let tonnage = TonnageDistribution.plannedTonnage(
            squat, allMetrics: [fixture.squat, fixture.bench], snapshot: fixture.snapshot, increment: 2.5
        )
        #expect(tonnage == sessionSum)
        let daySum = SessionSuggestions.plannedTonnage(
            day: fixture.day, allMetrics: [fixture.squat, fixture.bench], snapshots: [fixture.snapshot],
            block: nil, increment: 2.5
        )
        #expect(daySum == sessionSum)
    }

    // MARK: - Rated per set

    @Test("a day logged in the app is rated per set; one an import wrote is rated per row")
    func sr_cb9bc84b_ak_m3cj_ratedPerSetDetection() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let date = Date(timeIntervalSince1970: 86_400 * 10)
        let noon = date.addingTimeInterval(12 * 3_600)
        // An import: never started, the sets stamped a minute apart from noon.
        let imported: [Date?] = [noon, noon.addingTimeInterval(60), noon.addingTimeInterval(120), nil]
        #expect(!SetPosition.isRatedPerSet(startedAt: nil, date: date, completedAt: imported, calendar: calendar))
        // Started in the app, or a set with its own seconds.
        #expect(SetPosition.isRatedPerSet(startedAt: noon, date: date, completedAt: imported, calendar: calendar))
        let logged: [Date?] = [noon.addingTimeInterval(60), noon.addingTimeInterval(187)]
        #expect(SetPosition.isRatedPerSet(startedAt: nil, date: date, completedAt: logged, calendar: calendar))
        // Nothing logged yet counts as rated per set.
        #expect(SetPosition.isRatedPerSet(startedAt: nil, date: date, completedAt: [nil, nil], calendar: calendar))
    }
}
