import Foundation

/// The power profile over time (issue #631), like the 1RM snapshots for strength: dated entries,
/// each holding the values that applied from its day on. A ride is evaluated with the values of
/// its day (`PowerProfileTimeline`), so a ride from years ago isn't measured against today's FTP.
///
/// - **Saving the profile** (Progress › Bike) records the whole profile from its test day on (an entry
///   of the same day is replaced).
/// - **Applying a best** (issue #469) records that one value from the ride's start.
/// - **Earlier values** the athlete enters later only hold what they know (say, an old FTP);
///   the other values of that time come from older entries or are estimated.
/// - **Before #631** there was no history. A store without one reads as a single entry: the
///   profile as entered, from its test day (else the athlete's creation). The first change writes
///   that entry down with it, so it isn't lost.
///
/// Persisted as JSON in `AthleteProfile.powerProfileHistoryData`; pure value logic here.
nonisolated public struct PowerProfileHistory: Codable, Equatable, Sendable {

    nonisolated public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public var id: UUID
        /// From when the values apply.
        public var validFrom: Date
        /// The values known from `validFrom` on; a missing value is taken from an older entry.
        /// Never carries a test date.
        public var values: PowerProfile

        public init(id: UUID = UUID(), validFrom: Date, values: PowerProfile) {
            self.id = id
            self.validFrom = validFrom
            self.values = values.valuesOnly
        }
    }

    /// Oldest first.
    public private(set) var entries: [Entry]

    public init(entries: [Entry] = []) {
        self.entries = Self.sorted(entries)
    }

    private enum CodingKeys: String, CodingKey {
        case entries
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        entries = Self.sorted(try container.decodeIfPresent([Entry].self, forKey: .entries) ?? [])
    }

    /// The history of a store from before #631: the entered profile as one entry from its test
    /// day, else from `fallback` (the athlete's creation). Empty without a profile. The entry's
    /// id is `id` (the athlete's), so it stays the same every time it's read until it is stored.
    public static func seeded(
        from profile: PowerProfile?, since fallback: Date, id: UUID = UUID(), calendar: Calendar = .current
    ) -> PowerProfileHistory {
        guard let profile, !profile.isEmpty else { return PowerProfileHistory() }
        let start = profile.testedAt.map { calendar.startOfDay(for: $0) } ?? fallback
        return PowerProfileHistory(entries: [Entry(id: id, validFrom: start, values: profile)])
    }

    /// The history after saving `profile` in its form: the whole profile from its test day on
    /// (today without one), replacing an entry of that day. Unchanged when the profile, test day
    /// included, is the one already saved (`previous`).
    public func recording(
        _ profile: PowerProfile, previous: PowerProfile?, now: Date = Date(), calendar: Calendar = .current
    ) -> PowerProfileHistory {
        guard profile != previous, !profile.isEmpty else { return self }
        let start = calendar.startOfDay(for: profile.testedAt ?? now)
        var updated = entries
        if let index = updated.firstIndex(where: { calendar.isDate($0.validFrom, inSameDayAs: start) }) {
            updated[index].validFrom = start
            updated[index].values = profile.valuesOnly
        } else {
            updated.append(Entry(validFrom: start, values: profile))
        }
        return PowerProfileHistory(entries: updated)
    }

    /// The history with `values` known from `date` on: merged into an entry of the same day
    /// (which then starts at the earlier of the two), else a new entry. For a best applied from
    /// a ride (its start) and for earlier values entered by hand (start of their day).
    public func adding(_ values: PowerProfile, from date: Date, calendar: Calendar = .current) -> PowerProfileHistory {
        guard !values.isEmpty else { return self }
        var updated = entries
        if let index = updated.firstIndex(where: { calendar.isDate($0.validFrom, inSameDayAs: date) }) {
            var merged = updated[index].values
            for value in PowerProfile.Value.allCases {
                if let amount = values.value(value) { merged.setValue(amount, for: value) }
            }
            updated[index].values = merged
            updated[index].validFrom = min(updated[index].validFrom, date)
        } else {
            updated.append(Entry(validFrom: date, values: values))
        }
        return PowerProfileHistory(entries: updated)
    }

    /// The history without the entry `id`.
    public func removing(_ id: UUID) -> PowerProfileHistory {
        PowerProfileHistory(entries: entries.filter { $0.id != id })
    }

    /// The values `entry` changes against what applied right before it (all of them for the
    /// first entry), in `PowerProfile.Value` order — what the history list shows.
    public func changes(in entry: Entry) -> [(value: PowerProfile.Value, amount: Int)] {
        let earlier = entries.filter { $0.validFrom < entry.validFrom && $0.id != entry.id }
        return PowerProfile.Value.allCases.compactMap { value in
            guard let amount = entry.values.value(value) else { return nil }
            let before = earlier.last { $0.values.value(value) != nil }?.values.value(value)
            return before == amount ? nil : (value, amount)
        }
    }

    private static func sorted(_ entries: [Entry]) -> [Entry] {
        entries.sorted { ($0.validFrom, $0.id.uuidString) < ($1.validFrom, $1.id.uuidString) }
    }
}
