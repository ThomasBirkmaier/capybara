import SwiftUI
import SwiftData
import CapybaraTraining

// MARK: - Reset and delete (issue #569)

extension TrainingSessionScreen {

    /// The session's own menu in the navigation bar: reset an accidental start, delete the day.
    func manageMenu(_ day: TrainingDay) -> some View {
        Menu {
            if canResetStart(day) {
                Button("Reset session", systemImage: "arrow.counterclockwise") {
                    showResetConfirmation = true
                }
            }
            Button("Delete session", systemImage: "trash", role: .destructive) {
                dayToDelete = day
            }
        } label: {
            Label("Session", systemImage: "ellipsis.circle")
        }
    }

    /// A live, still planned day that carries anything of a start.
    func canResetStart(_ day: TrainingDay) -> Bool {
        flow(day).canResetStart
    }

    /// Back to planned, as if never started: frees this day's stopwatch, rest timer and staged
    /// draft, leaves the screen, and only then lays the set rows out afresh — the cards must not
    /// read the rows the reset deletes. A fresh store does it; this screen's pending values die
    /// with it. Live review K-10: until the rows are new, `SessionResetGate` holds the day, so a
    /// screen opened again in that moment waits instead of showing rows that are about to go.
    func resetStart(_ day: TrainingDay) {
        flow(day).releaseForReset()
        RestTimerController.shared.endSession(dayID: dayID)
        let ctx = makeCtx()
        let id = day.id
        // The screen is gone by then: the second half works on the stored slots, not on its own.
        let coordinator = SessionCoordinator(recordings: nil, context: ctx.context)
        SessionResetGate.shared.begin(id)
        dismiss()
        Task { @MainActor in
            defer { SessionResetGate.shared.end(id) }
            try? await Task.sleep(for: .milliseconds(600))
            coordinator.layOutAfterReset(dayID: id, in: ctx)
        }
    }
}

/// Live review K-10: the days whose reset is still running after their screen closed. A training
/// screen of such a day shows a spinner and lays its rows out only once the reset is through.
@MainActor @Observable
final class SessionResetGate {
    static let shared = SessionResetGate()

    private var pending: Set<UUID> = []

    func isPending(_ dayID: UUID) -> Bool { pending.contains(dayID) }
    func begin(_ dayID: UUID) { _ = pending.insert(dayID) }
    func end(_ dayID: UUID) { _ = pending.remove(dayID) }
}
