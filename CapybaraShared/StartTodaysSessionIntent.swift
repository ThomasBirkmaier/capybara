import AppIntents
import Foundation

// Compiled into both the app and the widget extension (issue #1093): the extension's control
// ("Today's session" on the Lock Screen, in Control Center or on the Action button) runs it, and
// iOS opens the app for it only when both targets hold the intent. It runs in the app's process,
// in the foreground, where `TodaysSessionOpener` takes the request.

/// "Start today's session": opens Capybara on the session under way or today's first planned
/// one, a ride ready to start, else on Today (`TodaySessionLaunch`). It stops at the session's
/// start button: it never starts the stopwatch and logs nothing.
nonisolated struct StartTodaysSessionIntent: AppIntent {
    static let title: LocalizedStringResource = "Start today's session"
    /// The app comes to the foreground before `perform()` runs.
    static let supportedModes: IntentModes = .foreground

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await TodaysSessionOpener.shared.request()
        #endif
        return .result()
    }
}
