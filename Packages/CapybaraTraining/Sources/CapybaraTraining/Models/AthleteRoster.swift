import Foundation
import SwiftData

/// Adds, renames and removes coached athletes (issue #579): further profiles the athlete only
/// plans for. The athlete's own profile is never created, renamed into a coached one or deleted
/// here, so nothing in this type can touch their own training history.
public enum AthleteRoster {

    public enum RosterError: LocalizedError, Equatable {
        /// The name was empty after trimming whitespace.
        case emptyName
        /// The profile is the athlete's own; only coached athletes can be deleted.
        case ownProfile

        public var errorDescription: String? {
            switch self {
            case .emptyName:
                String(localized: "Enter a name.")
            case .ownProfile:
                String(localized: "Your own profile can't be deleted.")
            }
        }
    }

    /// `name` without surrounding whitespace, or nil when nothing is left.
    nonisolated public static func cleanedName(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Creates a coached athlete named `name`, listed after every existing profile, with their own
    /// copy of the exercise catalog, in one save. Works in a context of its own, so nothing else
    /// pending in the caller's context is saved or discarded with it. Returns the new profile's id;
    /// re-fetch it by id where the model is needed. Throws, with nothing created, when the name is
    /// empty or the save fails. Should the catalog seed itself fail, the launch seed
    /// (`ExerciseCatalog.seedDefaults(context:)`) fills the library in on the next start.
    @MainActor
    @discardableResult
    public static func addCoachedAthlete(
        named name: String, container: ModelContainer, now: Date = Date()
    ) throws -> UUID {
        guard let cleaned = cleanedName(name) else { throw RosterError.emptyName }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let existing = try context.fetch(FetchDescriptor<AthleteProfile>())
        let profile = AthleteProfile()
        profile.name = cleaned
        profile.createdAt = now
        profile.isCoachedAthlete = true
        profile.sortOrder = (existing.map(\.sortOrder).max() ?? -1) + 1
        context.insert(profile)
        ExerciseCatalog.seedDefaults(profile: profile, context: context)
        // The seed saves on its own when it adds anything; this commits the profile either way and
        // reports a failed save, which the seed only logs.
        try context.saveChangesOrThrow()
        return profile.id
    }

    /// Renames `profile` (own or coached) and saves. Throws when the name is empty or the save
    /// fails; the old name is put back then, so a later save can't write the rejected one.
    @MainActor
    public static func rename(_ profile: AthleteProfile, to name: String, context: ModelContext) throws {
        guard let cleaned = cleanedName(name) else { throw RosterError.emptyName }
        let old = profile.name
        guard cleaned != old else { return }
        profile.name = cleaned
        do {
            try context.saveChangesOrThrow()
        } catch {
            profile.name = old
            throw error
        }
    }

    /// Deletes the coached athlete `profileID` with everything that belongs to them: blocks (with
    /// their weeks, days, planned exercises and logged sets), 1RM history, exercises and
    /// categories. Matched by the profile's id on each model rather than through the profile's
    /// to-many lists, so nothing is left behind without an owner. One save in a context of its
    /// own, so a failure changes nothing and leaves the caller's context alone. Refuses the
    /// athlete's own profile; a missing id is a no-op.
    ///
    /// Returns the calendar event identifiers of the deleted days, for the caller to remove from
    /// the calendar.
    @MainActor
    @discardableResult
    public static func deleteCoachedAthlete(_ profileID: UUID, container: ModelContainer) throws -> [String] {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        guard let profile = try context.fetch(FetchDescriptor<AthleteProfile>()).first(where: { $0.id == profileID })
        else { return [] }
        guard profile.isCoachedAthlete else { throw RosterError.ownProfile }
        let blocks = try context.fetch(FetchDescriptor<TrainingBlock>()).filter { $0.profile?.id == profileID }
        let eventIdentifiers = blocks.flatMap(\.allDays).compactMap(\.calendarEventIdentifier)
        blocks.forEach { context.delete($0) }
        try context.fetch(FetchDescriptor<StrengthSnapshot>())
            .filter { $0.profile?.id == profileID }
            .forEach { context.delete($0) }
        try context.fetch(FetchDescriptor<Exercise>())
            .filter { $0.profile?.id == profileID }
            .forEach { context.delete($0) }
        try context.fetch(FetchDescriptor<ExerciseCategory>())
            .filter { $0.profile?.id == profileID }
            .forEach { context.delete($0) }
        context.delete(profile)
        try context.saveChangesOrThrow()
        return eventIdentifiers
    }
}
