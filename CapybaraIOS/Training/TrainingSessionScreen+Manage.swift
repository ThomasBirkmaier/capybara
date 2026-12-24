import SwiftUI
import SwiftData
import CapybaraTraining

// MARK: - The session's ⋯ menu and Finish (issues #569, #1095)

extension TrainingSessionScreen {

    /// The session's own menu in the navigation bar (issue #1095): while it runs, change its date
    /// and skip it; once finished, reopen it; reset an accidental start, delete the day. Every
    /// question these ask opens at this menu, not somewhere on the screen.
    func manageMenu(_ day: TrainingDay) -> some View {
        Menu {
            if !isReadOnly {
                Button {
                    presentDatePicker()
                } label: {
                    Label("Change date", systemImage: "calendar")
                    Text(day.date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                }
                if day.status == .planned {
                    Button("Skip session", systemImage: "forward.end") { showSkipConfirmation = true }
                }
            }
            if !readOnly, day.status == .completed {
                Button("Reopen session", systemImage: "arrow.uturn.backward") { reopen(day) }
            }
            if canResetStart(day) {
                Button("Reset session", systemImage: "arrow.counterclockwise") {
                    showResetConfirmation = true
                }
            }
            Button("Delete session", systemImage: "trash", role: .destructive) {
                dayToDelete = day
            }
        } label: {
            Label("Session", systemImage: "ellipsis")
        }
        .popover(isPresented: $showsDatePicker) {
            let bounds = dateBounds
            CapyCalendarPopover(
                selection: dateBinding(day),
                lowerBound: bounds.lower,
                upperBound: bounds.upper,
                onPick: { showsDatePicker = false }
            )
        }
        .confirmationDialog("Skip this session?", isPresented: $showSkipConfirmation, titleVisibility: .visible) {
            Button("Skip", role: .destructive) { skip(day) }
        } message: {
            Text("Logged sets are kept; it counts as skipped, not as trained.")
        }
        .confirmationDialog("Reset this session?", isPresented: $showResetConfirmation, titleVisibility: .visible) {
            Button("Reset", role: .destructive) {
                CapyHaptics.play(.deleteConfirmed)
                resetStart(day)
            }
        } message: {
            Text(verbatim: resetMessage(day))
        }
        .sessionDeleteConfirmation($dayToDelete)
    }

    /// "Change date" opens the calendar at the ⋯ once the menu has closed; asked for while it is
    /// still closing, the popover would not show.
    private func presentDatePicker() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            showsDatePicker = true
        }
    }

    /// What a reset throws away, in one line.
    private func resetMessage(_ day: TrainingDay) -> String {
        switch TrainingSessionModel.loggedSetCount(day) {
        case 0: String(localized: "The time is discarded and the session is planned again.")
        case 1: String(localized: "Its logged set and the time are discarded; the session is planned again.")
        case let count:
            String(localized: "Its \(count) logged sets and the time are discarded; the session is planned again.")
        }
    }

    /// "Finish", the session's one word in the bar (issue #1095). With sets still open it asks
    /// first, at this button, how many.
    func finishButton(_ day: TrainingDay) -> some View {
        Button("Finish") { finishTapped(day) }
            .fontWeight(.semibold)
            .confirmationDialog(
                finishQuestion(day), isPresented: $showFinishConfirmation, titleVisibility: .visible
            ) {
                Button("Finish") { finish(day) }
                Button("Keep training", role: .cancel) {}
            } message: {
                Text("Open sets stay unlogged.")
            }
    }

    private func finishQuestion(_ day: TrainingDay) -> Text {
        let open = TrainingSessionModel.openSetCount(day)
        return open == 1 ? Text("Finish with 1 open set?") : Text("Finish with \(open) open sets?")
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
