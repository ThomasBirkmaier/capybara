import SwiftUI
import CapybaraTraining

// MARK: - Staged draft and reset gate (live review K-3, K-5, K-10)

extension TrainingSessionScreen {
    /// Live review K-10: this day is still being reset by a screen that just closed.
    var isResetPending: Bool { SessionResetGate.shared.isPending(dayID) }

    /// Live review K-3, K-5: everything staged and not logged yet outlives the screen, but only
    /// once the stored draft was merged in (an earlier save would overwrite it unread).
    func saveDraft(_ draft: TrainingSessionModel.Draft) {
        guard draftRestored, let day else { return }
        flow(day).saveDraft(draft, now: Date())
    }

    /// Live review K-3, K-5: once per screen, brings back what an earlier screen of this day
    /// staged (`StrengthSessionFlow.restoreDraft`).
    func restoreDraftIfNeeded() {
        guard !draftRestored else { return }
        defer { draftRestored = true }
        guard let day else { return }
        flow(day).restoreDraft()
    }
}
