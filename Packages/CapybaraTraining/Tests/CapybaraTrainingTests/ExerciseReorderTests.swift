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

    // MARK: - movedAmongVisible (issue #391)

    private let d = UUID()
    private let e = UUID()
    /// [a, b, c, d, e] with b and d hidden — the visible run is [a, c, e].
    private var fullOrder: [UUID] { [a, b, c, d, e] }
    private var visibleOrder: [UUID] { [a, c, e] }

    @Test("down past a visible neighbor lands right after it, hidden ids keep their positions")
    func sr_3b77659c_ak_ymcq_movedAmongVisibleStepsDownPastNeighbor() {
        // a → past c (its visible neighbor): lands at [b, c, a, d, e] — b stays before c, d
        // stays right after (both hidden ids keep their relative order).
        let result = ExerciseReorder.movedAmongVisible(
            order: fullOrder, visible: visibleOrder, id: a, by: 1
        )
        #expect(result == [b, c, a, d, e])
    }

    @Test("up past a visible neighbor lands right before it, hidden ids keep their positions")
    func sr_3b77659c_ak_ymcq_movedAmongVisibleStepsUpPastNeighbor() {
        // c → past a (its visible neighbor): lands at [c, a, b, d, e].
        let result = ExerciseReorder.movedAmongVisible(
            order: fullOrder, visible: visibleOrder, id: c, by: -1
        )
        #expect(result == [c, a, b, d, e])
    }

    @Test("clamps at the start of the VISIBLE run, even with hidden ids ahead in the full order")
    func sr_3b77659c_ak_ymcq_movedAmongVisibleClampsAtVisibleStart() {
        #expect(ExerciseReorder.movedAmongVisible(
            order: fullOrder, visible: visibleOrder, id: a, by: -1
        ) == nil)
    }

    @Test("clamps at the end of the VISIBLE run, even with hidden ids trailing in the full order")
    func sr_3b77659c_ak_ymcq_movedAmongVisibleClampsAtVisibleEnd() {
        #expect(ExerciseReorder.movedAmongVisible(
            order: fullOrder, visible: visibleOrder, id: e, by: 1
        ) == nil)
    }

    @Test("delta 0 is a no-op")
    func sr_3b77659c_ak_ymcq_movedAmongVisibleDeltaZeroReturnsNil() {
        #expect(ExerciseReorder.movedAmongVisible(
            order: fullOrder, visible: visibleOrder, id: a, by: 0
        ) == nil)
    }

    @Test("an id absent from the visible list (hidden) returns nil")
    func sr_3b77659c_ak_ymcq_movedAmongVisibleIdAbsentFromVisibleReturnsNil() {
        #expect(ExerciseReorder.movedAmongVisible(
            order: fullOrder, visible: visibleOrder, id: b, by: 1
        ) == nil)
    }

    @Test("equivalent to moved when nothing is hidden — same result, same nils")
    func sr_3b77659c_ak_ymcq_movedAmongVisibleEquivalentToMovedWhenNothingHidden() {
        let cases: [(id: UUID, delta: Int)] = [
            (b, 1), (b, -1), (a, -1), (c, 1), (b, 0), (UUID(), 1)
        ]
        for testCase in cases {
            #expect(
                ExerciseReorder.movedAmongVisible(
                    order: order, visible: order, id: testCase.id, by: testCase.delta
                ) == ExerciseReorder.moved(order: order, id: testCase.id, by: testCase.delta)
            )
        }
    }

    @Test("the result is a permutation of the full order — every hidden id retained")
    func sr_3b77659c_ak_ymcq_movedAmongVisibleResultIsPermutationOfFullOrder() {
        let result = ExerciseReorder.movedAmongVisible(
            order: fullOrder, visible: visibleOrder, id: a, by: 1
        )
        #expect(result != nil)
        #expect(Set(result ?? []) == Set(fullOrder))
        #expect(result?.count == fullOrder.count)
        #expect(result?.contains(b) == true)
        #expect(result?.contains(d) == true)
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
