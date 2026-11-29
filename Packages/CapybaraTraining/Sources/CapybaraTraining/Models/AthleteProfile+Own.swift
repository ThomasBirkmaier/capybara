import Foundation

extension Array where Element == AthleteProfile {
    /// The athlete's own profile (issue #579): the profile everything that trains, rides, syncs the
    /// calendar, shows progress (unless another athlete is picked there, issue #714) or exports to Claude works on. The lowest `sortOrder` among the
    /// profiles that aren't coached athletes, ties broken by earliest `createdAt`, so resolution
    /// stays deterministic even if a store somehow holds two own profiles. Coached athletes are
    /// never returned, whatever their `sortOrder`.
    nonisolated public var ownProfile: AthleteProfile? {
        self.filter { !$0.isCoachedAthlete }
            .min { ($0.sortOrder, $0.createdAt) < ($1.sortOrder, $1.createdAt) }
    }

    /// The coached athletes (issue #579) in their list order: `sortOrder`, then `createdAt`.
    nonisolated public var coachedAthletes: [AthleteProfile] {
        self.filter(\.isCoachedAthlete)
            .sorted { ($0.sortOrder, $0.createdAt) < ($1.sortOrder, $1.createdAt) }
    }

    /// The profile a screen works on (issue #579): the one with `id`, or the own profile when `id`
    /// is nil. An id that matches no profile resolves to nil, never to the own profile, so a
    /// screen opened for a deleted coached athlete can't write into the athlete's own data.
    nonisolated public func profile(id: UUID?) -> AthleteProfile? {
        guard let id else { return ownProfile }
        return first { $0.id == id }
    }

    /// The profile the Progress tab shows (issue #714): the athlete picked there, or the own
    /// profile when none is picked or the picked one was deleted meanwhile. Unlike
    /// `profile(id:)` it falls back to the own profile, since the tab only reads; a screen pushed
    /// from it that writes (the 1RMs) resolves its own profile through `profile(id:)`.
    nonisolated public func progressProfile(selected id: UUID?) -> AthleteProfile? {
        id.flatMap { id in first { $0.id == id } } ?? ownProfile
    }
}

extension Array where Element == ExternalActivity {
    /// The imported activities that count for `profile` (issue #714): all of them for the own
    /// profile, none for a coached athlete, since every import belongs to the own profile (as in
    /// the coached athlete's export, `InterchangeExportBuilder`).
    nonisolated public func counted(for profile: AthleteProfile?) -> [ExternalActivity] {
        profile?.isCoachedAthlete == true ? [] : self
    }
}
