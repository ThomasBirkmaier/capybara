import Foundation

/// What the athlete is working towards right now (issue #658): the level above the blocks. For
/// each main lift and for the bike a stance (build, maintain, or limited with a note, e.g. an
/// injury) and optionally a goal by a date and a floor; plus weekly goals of the form "at least
/// every week" (ride hours, rides, strength sessions).
///
/// The athlete sets it with Claude: it arrives as a `capybara.plan` with `kind: "focus"`
/// (`InterchangeFocusPlan`), and the app only shows it ("Where you stand" in Progress) and checks
/// block plans against it (`FocusPlanCheck`, hints only). The same struct is the file's `focus`
/// object and what the app stores (`AthleteFocusHistory`), so a focus reads back exactly as Claude
/// wrote it. Strength values are estimated 1RMs in kg, bike values the best 20-minute power in W.
nonisolated public struct AthleteFocus: Codable, Equatable, Sendable {

    /// Where a lift or the bike stands.
    nonisolated public enum Stance: String, Codable, CaseIterable, Sendable {
        /// Getting it up.
        case build
        /// Keeping it where it is.
        case maintain
        /// Held back on purpose (an injury, say): shown without a verdict.
        case limited
    }

    /// A value to reach, optionally by a date.
    nonisolated public struct Goal: Codable, Equatable, Sendable {
        public var value: Double
        /// The calendar day it should be reached by; absent = no date. Named as in the file.
        public var by: Date? // swiftlint:disable:this identifier_name

        public init(value: Double, by: Date? = nil) { // swiftlint:disable:this identifier_name
            self.value = value
            self.by = by
        }
    }

    /// One main lift (by its library id) or the bike.
    nonisolated public struct Entry: Codable, Equatable, Sendable {
        public var stance: Stance
        /// Why, above all for `limited` (e.g. "Knee, no deep squats").
        public var note: String?
        /// Since when the stance applies (for `limited`: since when it's limited). Absent = since
        /// the focus was applied.
        public var since: Date?
        public var goal: Goal?
        /// The value it shouldn't fall below.
        public var floor: Double?

        public init(stance: Stance, note: String? = nil, since: Date? = nil, goal: Goal? = nil, floor: Double? = nil) {
            self.stance = stance
            self.note = note
            self.since = since
            self.goal = goal
            self.floor = floor
        }
    }

    nonisolated public struct LiftEntry: Codable, Equatable, Sendable {
        /// A main lift of the athlete's library.
        public var exerciseId: UUID
        public var stance: Stance
        public var note: String?
        public var since: Date?
        /// Estimated 1RM in kg.
        public var goal: Goal?
        /// Estimated 1RM in kg.
        public var floor: Double?

        public init(
            exerciseId: UUID, stance: Stance, note: String? = nil, since: Date? = nil,
            goal: Goal? = nil, floor: Double? = nil
        ) {
            self.exerciseId = exerciseId
            self.stance = stance
            self.note = note
            self.since = since
            self.goal = goal
            self.floor = floor
        }

        public var entry: Entry {
            Entry(stance: stance, note: note, since: since, goal: goal, floor: floor)
        }
    }

    /// What a weekly goal counts.
    nonisolated public enum WeeklyMeasure: String, Codable, CaseIterable, Sendable {
        /// Hours on the bike (own rides and imported ones).
        case rideHours
        /// Rides.
        case rideSessions
        /// Strength sessions.
        case strengthSessions
    }

    /// "At least `minimum` every week."
    nonisolated public struct WeeklyGoal: Codable, Equatable, Sendable {
        public var measure: WeeklyMeasure
        public var minimum: Double

        public init(measure: WeeklyMeasure, minimum: Double) {
            self.measure = measure
            self.minimum = minimum
        }
    }

    /// Free text about the focus as a whole; shown on the card.
    public var note: String?
    public var lifts: [LiftEntry]
    /// The bike; values in W of the best 20 minutes.
    public var ride: Entry?
    public var weekly: [WeeklyGoal]

    public init(note: String? = nil, lifts: [LiftEntry] = [], ride: Entry? = nil, weekly: [WeeklyGoal] = []) {
        self.note = note
        self.lifts = lifts
        self.ride = ride
        self.weekly = weekly
    }

    private enum CodingKeys: String, CodingKey {
        case note, lifts, ride, weekly
    }

    /// Tolerant: `lifts` and `weekly` may be left out.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        note = try container.decodeIfPresent(String.self, forKey: .note)
        lifts = try container.decodeIfPresent([LiftEntry].self, forKey: .lifts) ?? []
        ride = try container.decodeIfPresent(Entry.self, forKey: .ride)
        weekly = try container.decodeIfPresent([WeeklyGoal].self, forKey: .weekly) ?? []
    }

    public var isEmpty: Bool { lifts.isEmpty && ride == nil && weekly.isEmpty }

    public func lift(_ id: UUID) -> LiftEntry? {
        lifts.first { $0.exerciseId == id }
    }

    public func weeklyGoal(_ measure: WeeklyMeasure) -> WeeklyGoal? {
        weekly.first { $0.measure == measure }
    }
}

/// Every focus the athlete applied, oldest first (issue #658). The newest one applies; the older
/// ones stay with their date so the way there remains visible (and in the backup). Persisted as
/// JSON in `AthleteProfile.focusHistoryData`.
nonisolated public struct AthleteFocusHistory: Codable, Equatable, Sendable {

    nonisolated public struct Version: Codable, Equatable, Identifiable, Sendable {
        public var id: UUID
        /// When the athlete tapped Apply.
        public var appliedAt: Date
        /// Who wrote it, from the plan file (e.g. "Claude").
        public var createdBy: String?
        public var focus: AthleteFocus

        public init(id: UUID = UUID(), appliedAt: Date, createdBy: String? = nil, focus: AthleteFocus) {
            self.id = id
            self.appliedAt = appliedAt
            self.createdBy = createdBy
            self.focus = focus
        }
    }

    /// Oldest first.
    public private(set) var versions: [Version]

    public init(versions: [Version] = []) {
        self.versions = versions.sorted { ($0.appliedAt, $0.id.uuidString) < ($1.appliedAt, $1.id.uuidString) }
    }

    private enum CodingKeys: String, CodingKey {
        case versions
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(versions: try container.decodeIfPresent([Version].self, forKey: .versions) ?? [])
    }

    /// The focus that applies now; nil before the first one.
    public var current: Version? { versions.last }

    /// The history with `focus` applied at `appliedAt` as the newest version.
    public func applying(_ focus: AthleteFocus, createdBy: String?, at appliedAt: Date) -> AthleteFocusHistory {
        // Always after the version it replaces, even with a clock set back.
        let stamp = versions.last.map { max(appliedAt, $0.appliedAt.addingTimeInterval(1)) } ?? appliedAt
        return AthleteFocusHistory(
            versions: versions + [Version(appliedAt: stamp, createdBy: createdBy, focus: focus)]
        )
    }
}
