import Testing
@testable import CapybaraTraining

/// `SetRowPresentation`: how a set row renders on a training card. The regression it guards —
/// a read-only session mapped EVERY row to `.completed`, so a never-completed set printed its
/// stored defaults (e.g. 10 reps) as if they had been performed.
@Suite("SetRowPresentation")
struct SetRowPresentationTests {

    @Test("live card: completed, active and upcoming rows resolve as before")
    func sr_fd85c76d_ak_kxkc_liveCard() {
        #expect(SetRowPresentation.resolve(isCompleted: true, isActive: false, isLoggable: true) == .completed)
        #expect(SetRowPresentation.resolve(isCompleted: false, isActive: true, isLoggable: true) == .active)
        #expect(SetRowPresentation.resolve(isCompleted: false, isActive: false, isLoggable: true) == .upcoming)
    }

    @Test("read-only or skipped: a never-completed row is upcoming, never completed or active")
    func sr_fd85c76d_ak_kntk_notLoggableOpenRow() {
        #expect(SetRowPresentation.resolve(isCompleted: false, isActive: true, isLoggable: false) == .upcoming)
        #expect(SetRowPresentation.resolve(isCompleted: false, isActive: false, isLoggable: false) == .upcoming)
    }

    @Test("read-only or skipped: a completed row keeps the completed style")
    func sr_fd85c76d_ak_kntk_notLoggableCompletedRow() {
        #expect(SetRowPresentation.resolve(isCompleted: true, isActive: false, isLoggable: false) == .completed)
    }

    @Test("live card: the active row and touched upcoming rows show pending values")
    func sr_fd85c76d_ak_kxkc_livePendingValues() {
        #expect(SetRowPresentation.active.showsPendingValues(isTouched: false, isLoggable: true))
        #expect(SetRowPresentation.upcoming.showsPendingValues(isTouched: true, isLoggable: true))
        #expect(!SetRowPresentation.upcoming.showsPendingValues(isTouched: false, isLoggable: true))
    }

    @Test("read-only or skipped: pending values left over from before the finish/skip stay hidden")
    func sr_fd85c76d_ak_kntk_notLoggablePendingValues() {
        #expect(!SetRowPresentation.upcoming.showsPendingValues(isTouched: true, isLoggable: false))
        #expect(!SetRowPresentation.upcoming.showsPendingValues(isTouched: false, isLoggable: false))
    }
}
