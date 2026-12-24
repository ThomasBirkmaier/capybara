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

extension ModelContext {
    /// Makes `change` and saves it: all of it or, when the save fails, nothing (rolled back, the
    /// error rethrown). A rollback drops everything pending in the context, so what an earlier
    /// failed save left waiting (issue #894) is stored first. When that fails too, `change` isn't
    /// made and what waits keeps waiting (issue #1114).
    @MainActor
    func allOrNothing<Result>(
        save: (ModelContext) throws -> Void = { try $0.save() }, _ change: () throws -> Result
    ) throws -> Result {
        do {
            if hasChanges { try save(self) }
            SaveHealth.record(self, succeeded: true)
        } catch {
            SaveHealth.record(self, succeeded: false)
            Logger.persistence.error("SwiftData save failed before a change: \(error.localizedDescription)")
            throw error
        }
        do {
            let result = try change()
            try save(self)
            return result
        } catch {
            Logger.persistence.error("SwiftData change rolled back: \(error.localizedDescription)")
            rollback()
            throw error
        }
    }
}
