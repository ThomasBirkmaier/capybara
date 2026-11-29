import Foundation

/// Keeps each live strength day's `TrainingSessionModel.Draft` in `UserDefaults` (live review
/// K-3, K-5), so staged values survive the screen, a relaunch and an app kill. One entry per day;
/// the screen saves on every change, removes the entry when the day is finished, skipped, reset
/// or deleted, and only the newest `maxEntries` are kept so a day nobody finishes can't pile up.
/// Stays on the device like the stopwatch slot; not part of the backup.
public struct SessionDraftStore {
    public static let storageKey = "trainingSession.drafts.v1"
    static let maxEntries = 8

    nonisolated struct Entry: Codable, Equatable {
        var dayID: UUID
        var savedAt: Date
        var draft: TrainingSessionModel.Draft
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load(dayID: UUID) -> TrainingSessionModel.Draft? {
        entries().first { $0.dayID == dayID }?.draft
    }

    /// Stores `draft` for `dayID`; an empty draft removes the entry.
    public func save(_ draft: TrainingSessionModel.Draft, dayID: UUID, now: Date = Date()) {
        var list = entries().filter { $0.dayID != dayID }
        if !draft.isEmpty {
            list.append(Entry(dayID: dayID, savedAt: now, draft: draft))
        }
        list.sort { $0.savedAt > $1.savedAt }
        write(Array(list.prefix(Self.maxEntries)))
    }

    public func remove(dayID: UUID) {
        let list = entries()
        guard list.contains(where: { $0.dayID == dayID }) else { return }
        write(list.filter { $0.dayID != dayID })
    }

    private func entries() -> [Entry] {
        guard let data = defaults.data(forKey: Self.storageKey),
              let list = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return list
    }

    private func write(_ list: [Entry]) {
        guard !list.isEmpty else {
            defaults.removeObject(forKey: Self.storageKey)
            return
        }
        guard let data = try? JSONEncoder().encode(list) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
