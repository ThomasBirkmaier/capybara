import SwiftUI
import CapybaraTraining

/// The take-over prompt of a ride that is about to take the stopwatch from another session.
enum RideTakeOver {
    /// The prompt's message for the session of `holder`: a ride that held the stopwatch loses
    /// its time (review R-11), a strength day keeps it (`RideDayActions.displace`).
    static func message(holder: TrainingDay?) -> Text {
        if RideDayActions.takeOverKeepsTime(of: holder) {
            return Text(String(localized: """
                Another session is still running and minimized. Starting this one stops its \
                timer. Its time so far is kept on that day.
                """))
        }
        return Text(String(localized: """
            Another session is still running and minimized. Starting this one stops its \
            timer, and its elapsed time will be lost.
            """))
    }
}
