import Foundation

/// The coach notebook (issue #662): what Claude should remember about an athlete between
/// planning conversations — current complaints, the work week, standing agreements, decisions
/// from block reviews and exercise preferences. Format `capybara.notes` v1, one file per athlete at
/// `Coach/coach-notes.json` in their exchange folder (`InterchangeFolderLayout`).
///
/// The Claude Desktop extension writes the file, the app only reads and shows it. Fixed sections
/// instead of free text keep the file small and the page tidy (`CoachNotesValidator` holds the
/// limits). Calendar days are plain `yyyy-MM-dd` strings, so no time zone can shift them; only
/// `updatedAt` is a timestamp. Decoding is lenient: a missing section is empty, an unknown status
/// or weekday value falls back, so a newer extension never makes the page disappear.
nonisolated public struct CoachNotes: Codable, Equatable, Sendable {
    public static let format = "capybara.notes"
    public static let currentVersion = 1
    public static let fileName = "coach-notes.json"

    public var format: String
    public var version: Int
    public var athleteId: UUID?
    public var updatedAt: Date
    public var issues: [Issue]
    public var week: Week?
    public var agreements: [Agreement]
    public var decisions: [Decision]
    public var preferences: Preferences?

    public init(
        athleteId: UUID? = nil, updatedAt: Date, issues: [Issue] = [], week: Week? = nil,
        agreements: [Agreement] = [], decisions: [Decision] = [], preferences: Preferences? = nil
    ) {
        self.format = Self.format
        self.version = Self.currentVersion
        self.athleteId = athleteId
        self.updatedAt = updatedAt
        self.issues = issues
        self.week = week
        self.agreements = agreements
        self.decisions = decisions
        self.preferences = preferences
    }

    private enum CodingKeys: String, CodingKey {
        case format, version, athleteId, updatedAt, issues, week, agreements, decisions, preferences
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        format = try container.decode(String.self, forKey: .format)
        version = try container.decode(Int.self, forKey: .version)
        athleteId = try container.decodeIfPresent(String.self, forKey: .athleteId).flatMap(UUID.init(uuidString:))
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        // One entry this build can't read (a field missing, a newer shape) is left out; the rest
        // of the notebook still shows. The same goes for a second entry with an id already used.
        issues = try Self.readable(container.decodeIfPresent([Lenient<Issue>].self, forKey: .issues))
        week = try container.decodeIfPresent(Lenient<Week>.self, forKey: .week)?.value
        agreements = try Self.readable(
            container.decodeIfPresent([Lenient<Agreement>].self, forKey: .agreements)
        )
        decisions = try Self.readable(container.decodeIfPresent([Lenient<Decision>].self, forKey: .decisions))
        preferences = try container.decodeIfPresent(Lenient<Preferences>.self, forKey: .preferences)?.value
    }

    /// Decodes to nil instead of throwing, so one unreadable entry doesn't fail its array.
    nonisolated private struct Lenient<Value: Decodable>: Decodable {
        var value: Value?

        init(from decoder: any Decoder) throws {
            value = try? Value(from: decoder)
        }
    }

    private static func readable<Entry: Identifiable>(_ entries: [Lenient<Entry>]?) -> [Entry]
    where Entry.ID == String {
        var seen: Set<String> = []
        return (entries ?? []).compactMap(\.value).filter { seen.insert($0.id).inserted }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(format, forKey: .format)
        try container.encode(version, forKey: .version)
        try container.encodeIfPresent(athleteId?.uuidString, forKey: .athleteId)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(issues, forKey: .issues)
        try container.encodeIfPresent(week, forKey: .week)
        try container.encode(agreements, forKey: .agreements)
        try container.encode(decisions, forKey: .decisions)
        try container.encodeIfPresent(preferences, forKey: .preferences)
    }

    /// Nothing to show: no complaint, week, agreement, decision or preference.
    public var isEmpty: Bool {
        issues.isEmpty && week == nil && agreements.isEmpty && decisions.isEmpty
            && (preferences?.isEmpty ?? true)
    }

    // MARK: - Sections

    nonisolated public enum IssueStatus: String, Codable, Sendable, CaseIterable {
        /// Training is restricted because of it.
        case limited
        /// Fine at the moment, but kept an eye on.
        case watch
        /// Over; kept for the history.
        case resolved
    }

    /// What kind of day a weekday usually is.
    nonisolated public enum DayKind: String, Codable, Sendable, CaseIterable {
        case office, home, free
        /// Anything else (shift work, travel); the week's note explains it.
        case other
    }

    /// A complaint or injury and what it means for training.
    nonisolated public struct Issue: Codable, Equatable, Identifiable, Sendable {
        /// A short stable key Claude picks, e.g. `left-knee`; edits address the entry by it.
        public var id: String
        public var title: String
        public var status: IssueStatus
        /// What is and isn't possible right now, one or two sentences.
        public var summary: String
        /// `yyyy-MM-dd`.
        public var since: String?
        public var helps: String?
        /// When to look at it again, as words ("At the end of this block").
        public var check: String?
        /// `yyyy-MM-dd`; set with `resolved`.
        public var resolvedOn: String?
        public var updatedAt: Date

        public init(
            id: String, title: String, status: IssueStatus, summary: String, since: String? = nil,
            helps: String? = nil, check: String? = nil, resolvedOn: String? = nil, updatedAt: Date
        ) {
            self.id = id
            self.title = title
            self.status = status
            self.summary = summary
            self.since = since
            self.helps = helps
            self.check = check
            self.resolvedOn = resolvedOn
            self.updatedAt = updatedAt
        }

        // `CodingKeys` is the synthesized one (encoding is synthesized).
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            title = try container.decode(String.self, forKey: .title)
            // A status this build doesn't know reads as "watch": shown, never as a restriction
            // nobody set.
            let rawStatus = try container.decodeIfPresent(String.self, forKey: .status) ?? ""
            status = IssueStatus(rawValue: rawStatus) ?? .watch
            summary = try container.decodeIfPresent(String.self, forKey: .summary) ?? ""
            since = try container.decodeIfPresent(String.self, forKey: .since)
            helps = try container.decodeIfPresent(String.self, forKey: .helps)
            check = try container.decodeIfPresent(String.self, forKey: .check)
            resolvedOn = try container.decodeIfPresent(String.self, forKey: .resolvedOn)
            updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        }
    }

    /// The usual work week: what kind of day each weekday is.
    nonisolated public struct Week: Codable, Equatable, Sendable {
        /// The weekdays in the order the page shows them, Monday first, with their file keys.
        public static let dayKeys = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]

        /// By `dayKeys`; a weekday left out isn't shown as any kind.
        public var days: [String: DayKind]
        public var note: String?
        public var updatedAt: Date

        public init(days: [String: DayKind], note: String? = nil, updatedAt: Date) {
            self.days = days
            self.note = note
            self.updatedAt = updatedAt
        }

        // `CodingKeys` is the synthesized one (encoding is synthesized).
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let rawDays = try container.decodeIfPresent([String: String].self, forKey: .days) ?? [:]
            var known: [String: DayKind] = [:]
            for (key, value) in rawDays where Self.dayKeys.contains(key) {
                known[key] = DayKind(rawValue: value) ?? .other
            }
            days = known
            note = try container.decodeIfPresent(String.self, forKey: .note)
            updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        }
    }

    /// A standing rule the athlete and Claude agreed on.
    nonisolated public struct Agreement: Codable, Equatable, Identifiable, Sendable {
        public var id: String
        public var text: String
        /// `yyyy-MM-dd`.
        public var since: String?
        public var updatedAt: Date

        public init(id: String, text: String, since: String? = nil, updatedAt: Date) {
            self.id = id
            self.text = text
            self.since = since
            self.updatedAt = updatedAt
        }
    }

    /// A decision from a block review or a planning conversation, with its reason.
    nonisolated public struct Decision: Codable, Equatable, Identifiable, Sendable {
        public var id: String
        /// `yyyy-MM-dd`.
        public var date: String
        public var title: String
        public var reason: String?
        public var updatedAt: Date

        public init(id: String, date: String, title: String, reason: String? = nil, updatedAt: Date) {
            self.id = id
            self.date = date
            self.title = title
            self.reason = reason
            self.updatedAt = updatedAt
        }
    }

    /// Exercises and sessions the athlete likes or wants left out.
    nonisolated public struct Preferences: Codable, Equatable, Sendable {
        public var likes: [String]
        public var avoids: [String]
        public var updatedAt: Date

        public init(likes: [String] = [], avoids: [String] = [], updatedAt: Date) {
            self.likes = likes
            self.avoids = avoids
            self.updatedAt = updatedAt
        }

        public var isEmpty: Bool { likes.isEmpty && avoids.isEmpty }

        /// Without entries that repeat an earlier one (ignoring case).
        private static func distinct(_ entries: [String]) -> [String] {
            var seen: Set<String> = []
            return entries.filter { seen.insert($0.lowercased()).inserted }
        }

        // `CodingKeys` is the synthesized one (encoding is synthesized).
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            likes = try Self.distinct(container.decodeIfPresent([String].self, forKey: .likes) ?? [])
            avoids = try Self.distinct(container.decodeIfPresent([String].self, forKey: .avoids) ?? [])
            updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        }
    }

    // MARK: - Coding

    /// Reads a notebook file. Throws `ReadError.unsupported` for another format or a newer major
    /// version, so the page can say "update the app" instead of showing half a notebook.
    public static func decode(_ data: Data) throws -> CoachNotes {
        struct Header: Decodable {
            var format: String?
            var version: Int?
        }
        let header = try JSONDecoder().decode(Header.self, from: data)
        guard header.format == format, let version = header.version, version >= 1 else {
            throw ReadError.notANotebook
        }
        guard version <= currentVersion else { throw ReadError.unsupported(version: version) }
        return try InterchangeExportEncoder.makeDecoder().decode(CoachNotes.self, from: data)
    }

    /// Pretty-printed with sorted keys, like the v1 export: the file is small and a person may
    /// open it.
    public func encoded(timeZone: TimeZone = .current) throws -> Data {
        try InterchangeExportEncoder.makeEncoder(timeZone: timeZone).encode(self)
    }

    nonisolated public enum ReadError: Error, Equatable {
        case notANotebook
        case unsupported(version: Int)
    }

    // MARK: - Calendar days

    /// A `yyyy-MM-dd` day as the start of that day in `calendar`'s time zone; nil when the string
    /// isn't a real date.
    public static func date(fromDay day: String, calendar: Calendar = .current) -> Date? {
        let parts = day.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let dayOfMonth = Int(parts[2]) else {
            return nil
        }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = dayOfMonth
        guard components.isValidDate(in: calendar) else { return nil }
        return calendar.date(from: components)
    }

    /// `date` as the `yyyy-MM-dd` day it falls on in `calendar`'s time zone.
    public static func day(from date: Date, calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 0, components.day ?? 0
        )
    }
}
