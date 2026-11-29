import Testing
import Foundation
@testable import CapybaraTraining

@Suite("TrainingFocus")
struct TrainingFocusTests {
    let squat = UUID()
    let bench = UUID()
    let incline = UUID()
    let pullUp = UUID()

    var order: [UUID] { [squat, bench, incline, pullUp] }

    private func open(_ ids: UUID...) -> (UUID) -> Bool {
        let set = Set(ids)
        return { set.contains($0) }
    }

    // MARK: Switching

    @Test func sr_95bdef7c_ak_ngbc_leavingAnOpenExerciseRemembersIt() {
        let previous = TrainingFocus.previousAfterSwitch(
            from: squat, to: pullUp, previous: nil, isOpen: open(squat, bench, pullUp)
        )
        #expect(previous == squat)
    }

    @Test func sr_95bdef7c_ak_ngbc_leavingAFinishedExerciseKeepsTheOldMemory() {
        let previous = TrainingFocus.previousAfterSwitch(
            from: bench, to: pullUp, previous: squat, isOpen: open(squat, pullUp)
        )
        #expect(previous == squat)
    }

    @Test func sr_95bdef7c_ak_ngbc_switchingToTheRememberedExerciseClearsIt() {
        // Squat → pull-ups → back to squat: the pull-ups (still open) become the new "back to".
        let previous = TrainingFocus.previousAfterSwitch(
            from: pullUp, to: squat, previous: squat, isOpen: open(squat, pullUp)
        )
        #expect(previous == pullUp)
        // Leaving a finished one for the remembered one clears the memory.
        let cleared = TrainingFocus.previousAfterSwitch(
            from: pullUp, to: squat, previous: squat, isOpen: open(squat)
        )
        #expect(cleared == nil)
    }

    @Test func sr_95bdef7c_ak_ngbc_tappingTheCurrentExerciseChangesNothing() {
        let previous = TrainingFocus.previousAfterSwitch(
            from: squat, to: squat, previous: bench, isOpen: open(squat, bench)
        )
        #expect(previous == bench)
    }

    @Test func sr_95bdef7c_ak_ngbc_noCurrentExerciseRemembersNothingNew() {
        let previous = TrainingFocus.previousAfterSwitch(
            from: nil, to: bench, previous: nil, isOpen: open(squat, bench)
        )
        #expect(previous == nil)
    }

    // MARK: Advancing

    @Test func sr_95bdef7c_ak_md54_finishingGoesBackToTheInterruptedExercise() {
        let next = TrainingFocus.nextAfterResolving(
            pullUp, previous: squat, order: order, isOpen: open(squat, bench, incline)
        )
        #expect(next == squat)
    }

    @Test func sr_95bdef7c_ak_md54_finishingWithoutMemoryGoesToTheNextOpenInPlanOrder() {
        let next = TrainingFocus.nextAfterResolving(
            bench, previous: nil, order: order, isOpen: open(squat, pullUp)
        )
        #expect(next == pullUp)
    }

    @Test func sr_95bdef7c_ak_md54_finishingTheLastExerciseWrapsToAnEarlierOpenOne() {
        let next = TrainingFocus.nextAfterResolving(
            pullUp, previous: nil, order: order, isOpen: open(bench)
        )
        #expect(next == bench)
    }

    @Test func sr_95bdef7c_ak_md54_aFinishedMemoryIsIgnored() {
        let next = TrainingFocus.nextAfterResolving(
            bench, previous: squat, order: order, isOpen: open(pullUp)
        )
        #expect(next == pullUp)
    }

    @Test func sr_95bdef7c_ak_md54_nothingOpenMeansNoTarget() {
        let next = TrainingFocus.nextAfterResolving(
            bench, previous: squat, order: order, isOpen: open()
        )
        #expect(next == nil)
    }

    @Test func sr_95bdef7c_ak_md54_aResolvedIdOutsideTheOrderFallsBackToTheFirstOpen() {
        let next = TrainingFocus.nextAfterResolving(
            UUID(), previous: nil, order: order, isOpen: open(incline, pullUp)
        )
        #expect(next == incline)
    }

    // MARK: Lists

    @Test func sr_95bdef7c_ak_yphb_openQueueSkipsCurrentAndBackTo() {
        let queue = TrainingFocus.openQueue(
            order: order, current: pullUp, previous: squat, isOpen: open(squat, bench, incline, pullUp)
        )
        #expect(queue == [bench, incline])
    }

    @Test func sr_95bdef7c_ak_yphb_aFinishedMemoryIsNeitherShownNorHidden() {
        #expect(TrainingFocus.visiblePrevious(current: bench, previous: squat, isOpen: open(bench)) == nil)
        let queue = TrainingFocus.openQueue(
            order: order, current: bench, previous: squat, isOpen: open(bench, pullUp)
        )
        #expect(queue == [pullUp])
    }

    @Test func sr_95bdef7c_ak_md54_fallbackPrefersTheFirstOpenExercise() {
        #expect(TrainingFocus.fallback(order: order, isOpen: open(incline, pullUp)) == incline)
        #expect(TrainingFocus.fallback(order: order, isOpen: open()) == squat)
        #expect(TrainingFocus.fallback(order: [], isOpen: open()) == nil)
    }
}
