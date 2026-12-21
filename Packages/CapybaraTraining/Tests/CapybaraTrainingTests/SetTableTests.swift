import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The one exercise card of a planned and a trained session (issue #1030): its columns, the plan
/// under a done set that departed from it, and the short form in the heading.
@Suite("SetTable")
@MainActor
struct SetTableTests {

    private let range = WeightSuggestion.Range(min: 72.5, mid: 73.75, max: 75)

    private func shows(
        _ done: SetTable.Done?, _ plan: SetPlan?, range: WeightSuggestion.Range? = nil,
        load: SetLoad = .loaded, target: SetTarget = .reps
    ) -> Bool {
        SetTable.showsPlan(done: done, plan: plan, range: range, load: load, target: target)
    }

    // MARK: - Columns

    @Test("columns follow how an exercise is measured")
    func sr_d1369a_ak_ntmh_columnsFollowTheMeasurement() {
        #expect(SetTable.columns(load: .loaded, target: .reps) == [.weight, .reps, .rpe])
        #expect(SetTable.columns(load: .bodyweightPlus, target: .reps) == [.weight, .reps, .rpe])
        #expect(SetTable.columns(load: .bodyweight, target: .reps) == [.reps, .rpe])
        #expect(SetTable.columns(load: .bodyweight, target: .time) == [.time, .rpe])
        #expect(SetTable.columns(load: .loaded, target: .time) == [.time, .rpe])
    }

    // MARK: - Plan under a done set

    @Test("a set done as planned shows no plan")
    func sr_d1369a_ak_sh3j_doneAsPlannedShowsNoPlan() {
        let plan = SetPlan(reps: 6, rpe: 6)
        #expect(!shows(.init(weight: 72.5, reps: 6, rpe: 6), plan, range: range))
        #expect(!shows(.init(weight: 75, reps: 6, rpe: 6.1), plan, range: range))
        // A set without an RPE logged has nothing to compare there.
        #expect(!shows(.init(weight: 73.75, reps: 6, rpe: nil), plan, range: range))
    }

    @Test("a weight outside the range or apart from the planned weight shows the plan")
    func sr_d1369a_ak_sh3j_weightDeparture() {
        let plan = SetPlan(reps: 8, rpe: 7)
        #expect(shows(.init(weight: 70, reps: 8, rpe: 7), plan, range: range))
        #expect(shows(.init(weight: 77.5, reps: 8, rpe: 7), plan, range: range))
        let manual = SetPlan(reps: 10, rpe: 8, weight: 20)
        #expect(!shows(.init(weight: 20, reps: 10, rpe: 8), manual))
        #expect(shows(.init(weight: 22.5, reps: 10, rpe: 8), manual))
        // Bodyweight + weight: none planned means bodyweight only.
        let pullUp = SetPlan(reps: 8, rpe: 8)
        #expect(!shows(.init(weight: 0, reps: 8, rpe: 8), pullUp, load: .bodyweightPlus))
        #expect(shows(.init(weight: 5, reps: 8, rpe: 8), pullUp, load: .bodyweightPlus))
    }

    @Test("reps, AMRAP, hold time and RPE departures show the plan")
    func sr_d1369a_ak_sh3j_repsTimeAndRPEDeparture() {
        let plan = SetPlan(reps: 5, rpe: 8)
        #expect(shows(.init(weight: 0, reps: 4, rpe: 8), plan, load: .bodyweight))
        #expect(shows(.init(weight: 0, reps: 5, rpe: 8.5), plan, load: .bodyweight))
        #expect(!shows(.init(weight: 0, reps: 5, rpe: 8.2), plan, load: .bodyweight))
        let amrap = SetPlan(reps: 5, rpe: 8, isAMRAP: true)
        #expect(!shows(.init(weight: 0, reps: 9, rpe: 8), amrap, load: .bodyweight))
        #expect(shows(.init(weight: 0, reps: 4, rpe: 8), amrap, load: .bodyweight))
        let hold = SetPlan(reps: 0, rpe: 0, durationSeconds: 45)
        let heldFull = SetTable.Done(weight: 0, reps: 0, rpe: nil, durationSeconds: 45)
        let heldShort = SetTable.Done(weight: 0, reps: 0, rpe: nil, durationSeconds: 30)
        #expect(!shows(heldFull, hold, load: .bodyweight, target: .time))
        #expect(shows(heldShort, hold, load: .bodyweight, target: .time))
    }

    @Test("a set not done and a set added at the gym show no plan")
    func sr_d1369a_ak_sh3j_notDoneOrGymAddedShowsNoPlan() {
        #expect(!shows(nil, SetPlan(reps: 5, rpe: 8), range: range))
        #expect(!shows(.init(weight: 100, reps: 3, rpe: 9.5), nil, range: range))
    }

    // MARK: - Short form

    @Test("planned sets read sets × reps or hold time, else the number of sets")
    func sr_d1369a_ak_r158_plannedShortForm() {
        let five = SetPlan(reps: 5, rpe: 6)
        #expect(SetTable.plannedShortForm([five, five, five], target: .reps) == .setsReps(sets: 3, reps: 5))
        #expect(SetTable.plannedShortForm([five, SetPlan(reps: 3, rpe: 8)], target: .reps) == .sets(2))
        let amrap = SetPlan(reps: 5, rpe: 8, isAMRAP: true)
        #expect(SetTable.plannedShortForm([five, amrap], target: .reps) == .sets(2))
        let hold = SetPlan(reps: 0, rpe: 0, durationSeconds: 45)
        #expect(SetTable.plannedShortForm([hold, hold], target: .time) == .setsTime(sets: 2, seconds: 45))
        #expect(SetTable.plannedShortForm([], target: .reps) == nil)
    }

    @Test("a done loaded exercise reads its top set, any other its number of done sets")
    func sr_d1369a_ak_r158_doneShortForm() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let bench = Exercise(); bench.name = "Bench Press"; bench.kind = .mainLift
        bench.target = .reps; bench.load = .loaded
        context.insert(bench)
        let benchSlot = slot(bench, sets: [(6, 72.5), (6, 72.5), (6, 72.5), (5, 72.5)], context: context)
        #expect(SetTable.doneShortForm(of: benchSlot) == .topSet(sets: 3, reps: 6, weight: 72.5))

        let plank = Exercise(); plank.name = "Plank"; plank.kind = .accessory
        plank.target = .reps; plank.load = .bodyweight
        context.insert(plank)
        let plankSlot = slot(plank, sets: [(12, 0), (10, 0)], context: context)
        #expect(SetTable.doneShortForm(of: plankSlot) == .sets(2))

        let untouched = slot(bench, sets: [], context: context)
        #expect(SetTable.doneShortForm(of: untouched) == nil)
    }

    private func slot(_ exercise: Exercise, sets: [(Int, Double)], context: ModelContext) -> PlannedExercise {
        let slot = PlannedExercise()
        slot.exercise = exercise
        slot.plannedSets = sets.count
        context.insert(slot)
        for (index, entry) in sets.enumerated() {
            let set = LoggedSet()
            set.setIndex = index
            set.reps = entry.0
            set.weight = entry.1
            set.rpe = 7
            set.completedAt = Date(timeIntervalSince1970: Double(index) * 60)
            set.exercise = slot
            context.insert(set)
        }
        return slot
    }
}
