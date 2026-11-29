import Foundation

/// A revision of a running block that Claude writes with the athlete (issue #762): the same
/// `capybara.plan` file, version 1, with `kind: "revision"`. Where a week plan (#518) only moves
/// days, a revision changes what the open days of the block plan: their exercises or ride, date,
/// week and note; it removes open days, adds new ones and may append weeks at the end. It names only
/// the days it touches, each existing one by the id and fingerprint (`InterchangeDayChecksum`)
/// of the context file. Everything already trained stays exactly as it is: a day that is trained,
/// skipped, started, logged, in the past, or changed since the export rejects the whole revision.
/// See `docs/interchange/plan-v1.md`, "Adjusting the running block".
nonisolated public struct InterchangeBlockRevision: Codable, Equatable, Sendable {
    /// The `kind` value of a revision.
    public static let kind = "revision"

    public var format: String
    public var formatVersion: Int
    public var kind: String
    public var createdAt: Date?
    public var createdBy: String?
    /// `exportedAt` of the context file the revision was derived from.
    public var basedOnExportAt: Date?
    /// The athlete the revision is for, as in `InterchangePlan.athleteId` (issue #579).
    public var athleteId: UUID?
    /// The running (open) block it changes.
    public var blockId: UUID
    /// Why the block changes; shown in the preview, not stored.
    public var note: String?
    /// Exercises the library doesn't have yet, as in a block plan (e.g. a rehab exercise).
    public var newExercises: [InterchangePlan.NewExercise]?
    /// New own ride templates, as in a block plan.
    public var rideTemplates: [RideTemplate]?
    /// New 1RM factors for variations, as in a block plan (issue #603).
    public var exerciseAdjustments: [InterchangePlan.ExerciseAdjustment]?
    /// Weeks appended after the block's last week, in order; days reach them by `key`.
    public var newWeeks: [NewWeek]?
    public var days: [Day]

    nonisolated public struct NewWeek: Codable, Equatable, Sendable {
        /// Revision-local identifier the days name in `week`.
        public var key: String
        /// The cycle name; empty or absent = "W<n>".
        public var name: String?
        public var deload: Bool?
        public var rideScalePercent: Int?
    }

    /// One touched day. With `dayId` an existing day of the block (and its `checksum`), without
    /// one a new day (`week`, `date` and its content are then required).
    nonisolated public struct Day: Codable, Equatable, Sendable {
        public var dayId: UUID?
        /// The day's `checksum` from the context file.
        public var checksum: String?
        /// The week the day belongs to: a week's `id` from the context file or a `newWeeks` key.
        /// Absent for an existing day = it stays in its week.
        public var week: String?
        /// The day's (new) date; only the calendar day counts. Absent for an existing day = it stays.
        public var date: Date?
        /// Replaces the note when given (`""` clears it); absent = it stays.
        public var note: String?
        /// `"strength"` or `"cycling"`, for a new day; an existing day keeps its kind.
        public var sessionType: String?
        /// The day's whole exercise list (replaces the existing one), as in a block plan.
        public var exercises: [InterchangePlan.Slot]?
        /// The ride (replaces the existing one), as in a block plan.
        public var cycling: InterchangeCyclingSession?
        /// true removes the existing day.
        public var remove: Bool?

        var removes: Bool { remove == true }
        var hasContent: Bool { exercises != nil || cycling != nil }
    }
}

/// What a validated revision does to one day (issue #762).
nonisolated public struct InterchangeBlockRevisionOperation: Equatable, Sendable {
    nonisolated public enum Kind: String, Equatable, Sendable {
        case change, remove, add
    }

    /// The new content of a day, or nil when it keeps its own.
    nonisolated public enum Content: Equatable, Sendable {
        case exercises([InterchangePlan.Slot])
        case ride(InterchangeCyclingSession)
    }

    public var kind: Kind
    /// The existing day, nil for a new one.
    public var dayId: UUID?
    public var isRide: Bool
    /// Index into the block's weeks followed by the new weeks (`weekNames`).
    public var weekIndex: Int
    /// The week an existing day was in.
    public var oldWeekIndex: Int?
    public var oldDate: Date?
    /// The date it ends up on (for a removal its current date). A moved day keeps its time.
    public var newDate: Date
    /// The new note; nil = it stays.
    public var newNote: String?
    public var content: Content?

    public var movesDate: Bool { oldDate.map { $0 != newDate } ?? false }
    public var changesWeek: Bool { oldWeekIndex.map { $0 != weekIndex } ?? false }
}

/// A revision that passed `InterchangeBlockRevisionValidator`, resolved into what it does to each
/// day. The only input `InterchangeBlockRevisionImporter.apply` accepts — which checks everything
/// again against the store before it writes.
nonisolated public struct InterchangeValidatedBlockRevision: Equatable, Sendable {
    /// What the revision does to one day.
    public typealias Operation = InterchangeBlockRevisionOperation

    public let plan: InterchangeBlockRevision
    public let blockId: UUID
    public let blockName: String
    /// The names of the block's weeks, then those of the new weeks.
    public let weekNames: [String]
    /// How many weeks the block has now; `weekNames` beyond it are appended.
    public let existingWeekCount: Int
    /// In the order of their new dates.
    public let operations: [Operation]
    public let warnings: [InterchangePlanIssue]
    public var factorChanges: [InterchangeFactorChange] = []
    public var templateReplacements: [InterchangeTemplateReplacement] = []
    /// Days of the block that hold training (or lie in the past) and stay as they are.
    public var lockedDayCount: Int = 0
    /// Nothing open is left in the block afterwards: it is done.
    public var endsBlock: Bool = false
    /// Per week and day old → new, when the state carried the days' content (the app).
    public var diff: InterchangeBlockDiff?

    /// The new weeks' names.
    public var newWeekNames: [String] { Array(weekNames.dropFirst(existingWeekCount)) }
    public var extendsBlock: Bool { weekNames.count > existingWeekCount }
}

nonisolated public enum InterchangeBlockRevisionValidation: Equatable, Sendable {
    case valid(InterchangeValidatedBlockRevision)
    case invalid(errors: [InterchangePlanIssue], warnings: [InterchangePlanIssue])
}
