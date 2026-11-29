import Foundation
import SwiftData

/// Applies a validated focus file (issue #658): the focus becomes the newest version of the
/// athlete's `AthleteFocusHistory`. Nothing else changes, no block and no training.
///
/// Like the other imports, right before writing the file is validated again against the store as
/// it is now, in a dedicated `ModelContext`, so a failure leaves the store as it was. A stored
/// history that can't be read (say, from a newer app) is never overwritten: the import is refused.
@MainActor
public enum InterchangeFocusImporter {

    nonisolated public enum ImportError: LocalizedError, Equatable {
        /// The data changed since the preview; nothing was applied.
        case noLongerValid([InterchangePlanIssue])
        /// The stored focus history can't be read; applying would erase it.
        case unreadableHistory
        case saveFailed(String)

        public var errorDescription: String? {
            switch self {
            case .noLongerValid(let issues):
                let first = issues.first?.line ?? ""
                return "The focus no longer fits the data on this iPhone and wasn't applied. \(first)"
            case .unreadableHistory:
                return "The focus stored on this iPhone can't be read by this version of the app, "
                    + "so the new one wasn't applied. Update the app first."
            case .saveFailed(let reason):
                return "The focus couldn't be saved: \(reason)"
            }
        }
    }

    /// The validator's library for `profile`, from the store as it is now.
    public static func library(for profile: AthleteProfile, context: ModelContext) throws -> InterchangePlanLibrary {
        let blocks = try context.fetch(FetchDescriptor<TrainingBlock>())
        return InterchangePlanLibrary.make(
            profile: profile,
            exercises: try context.fetch(FetchDescriptor<Exercise>()),
            categories: try context.fetch(FetchDescriptor<ExerciseCategory>()),
            blocks: blocks,
            snapshots: try context.fetch(FetchDescriptor<StrengthSnapshot>())
        )
    }

    /// Re-validates `validated.plan` for the profile `profileID` against the store as it is now
    /// and, when it still holds, stores it as the newest focus in one save.
    public static func apply(
        _ validated: InterchangeValidatedFocus, profileID: UUID, container: ModelContainer,
        now: Date = Date(), calendar: Calendar = .current
    ) throws {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        guard let profile = try context.fetch(FetchDescriptor<AthleteProfile>()).first(where: { $0.id == profileID })
        else { throw InterchangePlanImporter.ImportError.profileMissing }
        guard let history = storedHistory(of: profile) else { throw ImportError.unreadableHistory }
        let recheck = InterchangeFocusValidator.validate(
            validated.plan, library: try library(for: profile, context: context),
            current: history.current?.focus, now: now, calendar: calendar
        )
        guard let fresh = recheck.validatedFocus else { throw ImportError.noLongerValid(recheck.errors) }
        profile.focusHistory = history.applying(fresh.focus, createdBy: fresh.plan.createdBy, at: now)
        do {
            try context.saveChangesOrThrow()
        } catch {
            throw ImportError.saveFailed(error.localizedDescription)
        }
        // Issue #692: the main context holds the profile with its old focus.
        container.rereadInMainContext(AthleteProfile.self)
    }

    /// The stored history; empty without one, nil when there is one that can't be decoded.
    static func storedHistory(of profile: AthleteProfile) -> AthleteFocusHistory? {
        guard let data = profile.focusHistoryData else { return AthleteFocusHistory() }
        return try? JSONDecoder().decode(AthleteFocusHistory.self, from: data)
    }
}
