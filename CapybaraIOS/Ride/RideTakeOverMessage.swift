import SwiftUI
import CapybaraTraining

/// The take-over prompt of a ride that is about to take the stopwatch from another session.
enum RideTakeOver {
    /// The prompt's message for the session of `holder`, which holds `stopwatch`: a ride under
    /// way is saved as ridden (issue #1058), a strength day keeps its time
    /// (`RideDayActions.displace`), and a ride that ran under a minute is dropped.
    static func message(holder: TrainingDay?, stopwatch: ActiveWorkoutState?) -> Text {
        if RideDayActions.takeOverKeepsTime(of: holder) {
            return Text(String(localized: """
                Another session is still running and minimized. Starting this one stops its \
                timer. Its time so far is kept on that day.
                """))
        }
        // Issue #1112: a reopened ride ridden again for less than its saved ride keeps that one.
        if RideDayActions.takeOverKeepsEarlierRide(of: holder, stopwatch: stopwatch, now: Date()) {
            return Text(String(localized: """
                Another ride is still open. Starting this one ends it, and that ride keeps what \
                it was saved with before it was reopened.
                """))
        }
        // Issue #1058: a ride under way is saved as ridden (`SessionCoordinator.displace`).
        if RideDayActions.takeOverSavesRide(of: holder, stopwatch: stopwatch, now: Date()) {
            return Text(String(localized: """
                Another ride is still open. Starting this one ends it and saves it as ridden \
                with what it recorded so far.
                """))
        }
        return Text(String(localized: """
            Another session is still running and minimized. Starting this one stops its \
            timer, and its elapsed time will be lost.
            """))
    }
}

/// Issue #1112 (review CR3): the take-over couldn't save or read the ride that held the
/// stopwatch, so that ride keeps it and the new one doesn't start. Said, instead of a Start
/// that silently does nothing.
struct RideTakeOverFailureAlert: ViewModifier {
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        content.alert("Couldn't end the other ride", isPresented: $isPresented) {
            Button(String(localized: "OK"), role: .cancel) {}
        } message: {
            Text(String(localized: """
                It is kept as it was, and this ride hasn't started. Free some storage on the \
                iPhone and try again.
                """))
        }
    }
}
