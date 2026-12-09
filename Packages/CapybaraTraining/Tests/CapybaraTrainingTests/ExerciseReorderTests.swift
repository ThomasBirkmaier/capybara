import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Step-reorder math for exercise cards (issue #267): `moved` computes one ±1 step over an id
/// list, `apply` re-packs `PlannedExercise.sortOrder` to match a resolved order.
@Suite("ExerciseReorder")
@MainActor
struct ExerciseReorderTests {

    private let a = UUID()
    private let b = UUID()
    private let c = UUID()
    private var order: [UUID] { [a, b, c] }

    // MARK: - moved

    @Test("steps the middle element down")
    func sr_3b77659c_ak_zj5f_stepsMiddleDown() {
        #expect(ExerciseReorder.moved(order: order, id: b, by: 1) == [a, c, b])
    }

    @Test("steps the middle element up")
    func sr_3b77659c_ak_zj5f_stepsMiddleUp() {
        #expect(ExerciseReorder.moved(order: order, id: b, by: -1) == [b, a, c])
    }

    @Test("clamps at the start — first item can't move further up")
    func sr_3b77659c_ak_bs4m_clampsAtStart() {
        #expect(ExerciseReorder.moved(order: order, id: a, by: -1) == nil)
    }

    @Test("clamps at the end — last item can't move further down")
    func sr_3b77659c_ak_bs4m_clampsAtEnd() {
        #expect(ExerciseReorder.moved(order: order, id: c, by: 1) == nil)
    }

    @Test("unknown id returns nil")
    func sr_3b77659c_ak_bs4m_unknownIdReturnsNil() {
        #expect(ExerciseReorder.moved(order: order, id: UUID(), by: 1) == nil)
    }

    @Test("delta 0 is a no-op")
    func sr_3b77659c_ak_bs4m_deltaZeroReturnsNil() {
        #expect(ExerciseReorder.moved(order: order, id: b, by: 0) == nil)
    }

    @Test("non-moved elements keep their relative order")
    func sr_3b77659c_ak_zj5f_preservesRelativeOrderOfOthers() {
        let d = UUID()
        let wide = [a, b, c, d]
        #expect(ExerciseReorder.moved(order: wide, id: a, by: 2) == [b, c, a, d])
    }

    // MARK: - several steps (issue #898: every exercise shows, none is hidden any more)

    @Test("Moved two steps in a row, an exercise ends two places on and every exercise stays once")
    func sr_3b77659c_ak_ymcq_severalSteps() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let exercises = (0..<4).map { makeExercise(context, sortOrder: $0) }
        var ids = exercises.map(\.id)
        let moving = ids[0]
        for _ in 0..<2 {
            let next = try #require(ExerciseReorder.moved(order: ids, id: moving, by: 1))
            ExerciseReorder.apply(order: next, to: exercises)
            ids = exercises.sorted { $0.sortOrder < $1.sortOrder }.map(\.id)
        }
        #expect(ids == [exercises[1].id, exercises[2].id, moving, exercises[3].id])
        #expect(Set(ids).count == 4)
        #expect(exercises.map(\.sortOrder).sorted() == [0, 1, 2, 3])
    }

    // MARK: - apply

    private func makeExercise(_ context: ModelContext, sortOrder: Int) -> PlannedExercise {
        let exercise = PlannedExercise()
        exercise.sortOrder = sortOrder
        context.insert(exercise)
        return exercise
    }

    @Test("re-packs contiguous 0..<n per the given order, even over gapped sortOrders")
    func sr_3b77659c_ak_csqg_repacksContiguousFromGappedOrder() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        // Deliberately gapped sortOrders (0, 3, 7), like a day whose earlier removals never
        // repacked.
        let first = makeExercise(context, sortOrder: 0)
        let second = makeExercise(context, sortOrder: 3)
        let third = makeExercise(context, sortOrder: 7)

        // Move `third` to the front.
        let resolved = [third.id, first.id, second.id]
        ExerciseReorder.apply(order: resolved, to: [first, second, third])

        #expect(third.sortOrder == 0)
        #expect(first.sortOrder == 1)
        #expect(second.sortOrder == 2)
    }

    @Test("an exercise absent from the order keeps its existing sortOrder")
    func sr_3b77659c_ak_csqg_absentExerciseKeepsSortOrder() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let first = makeExercise(context, sortOrder: 0)
        let second = makeExercise(context, sortOrder: 1)
        let untouched = makeExercise(context, sortOrder: 99)

        ExerciseReorder.apply(order: [second.id, first.id], to: [first, second, untouched])

        #expect(second.sortOrder == 0)
        #expect(first.sortOrder == 1)
        #expect(untouched.sortOrder == 99)
    }
}
