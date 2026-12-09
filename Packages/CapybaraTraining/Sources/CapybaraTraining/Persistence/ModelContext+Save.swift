import Foundation
import OSLog
import SwiftData

extension Logger {
    /// Persistence-layer log channel.
    nonisolated static let persistence = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "Capybara",
        category: "Persistence"
    )
}

public extension ModelContext {
    /// Saves pending changes, logging any failure instead of silently discarding it via `try?`.
    /// Use this for all UI-initiated saves.
    /// Issue #894: a failure is also recorded in `SaveHealth`, which the app shows until this
    /// context saves again.
    nonisolated func saveChanges(_ function: String = #function) {
        do {
            try save()
            SaveHealth.record(self, succeeded: true)
        } catch {
            SaveHealth.record(self, succeeded: false)
            let detail = error.localizedDescription
            // Keep the call site public for diagnosis, but let the error detail follow the
            // unified-log redaction default — it may echo user-entered field values.
            Logger.persistence.error(
                "SwiftData save failed in \(function, privacy: .public): \(detail)"
            )
        }
    }

    /// `saveChanges()` for callers that must react to a failure (e.g. the all-or-nothing plan
    /// import): logs the same way, then rethrows.
    nonisolated func saveChangesOrThrow(_ function: String = #function) throws {
        do {
            try save()
            SaveHealth.record(self, succeeded: true)
        } catch {
            // Not recorded in `SaveHealth`: the caller reacts itself (usually by rolling back and
            // showing the error), so no change is left waiting unseen.
            let detail = error.localizedDescription
            Logger.persistence.error(
                "SwiftData save failed in \(function, privacy: .public): \(detail)"
            )
            throw error
        }
    }
}
