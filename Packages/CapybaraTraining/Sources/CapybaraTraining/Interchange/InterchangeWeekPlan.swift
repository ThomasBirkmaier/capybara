import Foundation

/// A week plan Claude writes for the running block (issue #518): the same `capybara.plan` file,
/// version 1, with `kind: "week"`. Instead of a new block it names existing days of one week of an
/// open block — by the ids and fingerprints (`InterchangeDayChecksum`) of the context file — and
/// gives each a new date and optionally a new note. It may also carry `exerciseAdjustments`
/// (issue #603), new 1RM factors for variations. See `docs/interchange/plan-v1.md`, "Week plan".
///
/// It is the first import that changes an existing block, so it is strict: a day that is no
/// longer planned, has anything logged, was changed since the export, or would leave its
/// Monday-to-Sunday week rejects the whole plan. Changing a day's exercises isn't part of this
/// version; a plan that tries is rejected with a message saying so.
nonisolated public struct InterchangeWeekPlan: Codable, Equatable, Sendable {
    /// The `kind` value of a week plan. A block plan has no `kind` (or `"block"`).
    public static let kind = "week"

    public var format: String
    public var formatVersion: Int
    public var kind: String
    public var createdAt: Date?
    public var createdBy: String?
    /// `exportedAt` of the context file the plan was derived from.
    public var basedOnExportAt: Date?
    /// Issue #579: the athlete the week plan is for, as in `InterchangePlan.athleteId`.
    public var athleteId: UUID?
    public var blockId: UUID
    /// The week (cycle) every day belongs to.
    public var weekId: UUID
    /// Free text: why the week is laid out like this. Shown in the preview, not stored.
    public var note: String?
    public var days: [Day]
    /// Issue #603: new 1RM factors for existing variations, as in a block plan. A week plan may
    /// carry only these and no day.
    public var exerciseAdjustments: [InterchangePlan.ExerciseAdjustment]?

    nonisolated public struct Day: Codable, Equatable, Sendable {
        public var dayId: UUID
        /// The day's `checksum` from the context file.
        public var checksum: String
        /// The new date; its time of day is kept from the day, only the calendar day counts.
        public var date: Date
        /// Replaces the day's note when given (an empty string clears it).
        public var note: String?
        /// Not supported in this version — present only to reject it with a clear message.
        public var exercises: [InterchangePlan.Slot]?
        /// Not supported in this version — present only to reject it with a clear message.
        public var cycling: InterchangeCyclingSession?
        /// Issue #942: the session's new start time, `"HH:mm"`; `""` removes it, absent = it stays.
        public var startTime: String?
    }
}

/// What kind of `capybara.plan` a file holds, read from its header before the full decode.
nonisolated public enum InterchangePlanKind: Equatable, Sendable {
    case block
    case week
    /// Issue #590: past training with its performed sets (`InterchangeHistoryPlan`).
    case history
    /// Issue #589: performed sets for open days of one week (`InterchangeTrainingLog`).
    case log
    /// Issue #658: the athlete's focus per main lift and the bike (`InterchangeFocusPlan`).
    case focus
    /// Issue #762: changes to the open days of a running block (`InterchangeBlockRevision`).
    case revision

    nonisolated private struct Header: Decodable {
        var kind: String?
    }

    /// `.week` for `kind: "week"`, `.history` for `kind: "history"`, `.log` for `kind: "log"`,
    /// `.focus` for `kind: "focus"`, `.revision` for `kind: "revision"`, else `.block` (which then
    /// reports any decoding problem).
    public static func detect(_ data: Data) -> InterchangePlanKind {
        let header = try? JSONDecoder().decode(Header.self, from: data)
        switch header?.kind {
        case InterchangeWeekPlan.kind: return .week
        case InterchangeHistoryPlan.kind: return .history
        case InterchangeTrainingLog.kind: return .log
        case InterchangeFocusPlan.kind: return .focus
        case InterchangeBlockRevision.kind: return .revision
        default: return .block
        }
    }
}

/// The phone's current view of the block a week plan targets — plain values, so the validator
/// stays pure. Built by `InterchangeWeekPlanImporter.state(blocks:profileID:)`.
nonisolated public struct InterchangeWeekPlanState: Equatable, Sendable {
    nonisolated public struct Block: Equatable, Sendable {
        public var id: UUID
        public var name: String
        public var isOpen: Bool
        public var weeks: [Week]
        /// Issue #762: the main lifts the block froze a 1RM for (`TrainingBlock.plannedOneRepMaxes`).
        public var pinnedOneRepMaxIDs: Set<UUID>
        /// Issue #762: weeks of the block's form that were never rolled out (#499); a revision
        /// can't see them, so it is refused until they are.
        public var hasPendingWeeks: Bool

        public init(
            id: UUID, name: String, isOpen: Bool, weeks: [Week], pinnedOneRepMaxIDs: Set<UUID> = [],
            hasPendingWeeks: Bool = false
        ) {
            self.id = id
            self.name = name
            self.isOpen = isOpen
            self.weeks = weeks
            self.pinnedOneRepMaxIDs = pinnedOneRepMaxIDs
            self.hasPendingWeeks = hasPendingWeeks
        }
    }

    nonisolated public struct Week: Equatable, Sendable {
        public var id: UUID
        public var name: String
        public var days: [Day]
        /// Issue #762: the week's ride scaling (`TrainingCycle.rideScalePercent`), for a revised ride.
        public var rideScalePercent: Int?
        /// Issue #855: week 1 (the block's root) or, in a block without a root marker, its only
        /// authored week — never removed, as "Delete week" never offers it (`isProtected(…)`).
        public var isProtected: Bool
        /// Issue #855: the week this one was created from ("Create weeks"), if any. A week others were
        /// created from is never removed while they stay.
        public var generatedFromWeekId: UUID?

        public init(
            id: UUID, name: String, days: [Day], rideScalePercent: Int? = nil, isProtected: Bool = false,
            generatedFromWeekId: UUID? = nil
        ) {
            self.id = id
            self.name = name
            self.days = days
            self.rideScalePercent = rideScalePercent
            self.isProtected = isProtected
            self.generatedFromWeekId = generatedFromWeekId
        }

        /// `BlockPlanner.canDeleteCycle` negated, on plain values: a generated week is never
        /// protected; among the authored ones the root is, or, without a root marker, the last one.
        /// `authoredRootFlags` holds `isRoot` of every authored (not generated) week of the block.
        public static func isProtected(isRoot: Bool, isGenerated: Bool, authoredRootFlags: [Bool]) -> Bool {
            if isGenerated { return false }
            if authoredRootFlags.contains(true) { return isRoot }
            return authoredRootFlags.count <= 1
        }
    }

    nonisolated public struct Day: Equatable, Sendable {
        public var id: UUID
        public var date: Date
        public var status: TrainingDayStatus
        public var isStarted: Bool
        /// Logged sets, or a ride result.
        public var hasLog: Bool
        public var isCycling: Bool
        /// The ride's name, or nil for strength.
        public var rideName: String?
        public var note: String
        public var checksum: String
        /// Issue #589: the library id of each exercise on the day in order (the substitute where
        /// one was performed), so a training log tells planned exercises from extra ones.
        public var exerciseIDs: [UUID]
        /// Issue #762: what the day plans, in the preview's terms — the old side of a revised day.
        /// Only the app fills it; without it a revision's preview shows no differences.
        public var content: InterchangePlanSummary.DayLine?
        /// The fingerprints older exports carried for this day where they differ from `checksum`:
        /// with the empty rows of an opened session (before issue #919) and with the day's place in
        /// its week (before review import 6). Empty otherwise.
        public var formerChecksums: [String] = []
        /// Issue #942: the day's planned start time in minutes after midnight; nil = none. The app
        /// fills it from the day, the MCP server from the export's `startTime`, never from `date`.
        public var startMinute: Int?

        /// Whether `sent` is this day's fingerprint, now or as an older export wrote it.
        public func matches(checksum sent: String?) -> Bool {
            guard let sent else { return false }
            return sent == checksum || formerChecksums.contains(sent)
        }

        /// Nothing of it is trained: still planned (not skipped or done), not started, nothing logged.
        public var isOpen: Bool { status == .planned && !isStarted && !hasLog }

        public init(
            id: UUID, date: Date, status: TrainingDayStatus, isStarted: Bool, hasLog: Bool,
            isCycling: Bool, rideName: String?, note: String, checksum: String, exerciseIDs: [UUID] = [],
            content: InterchangePlanSummary.DayLine? = nil
        ) {
            self.id = id
            self.date = date
            self.status = status
            self.isStarted = isStarted
            self.hasLog = hasLog
            self.isCycling = isCycling
            self.rideName = rideName
            self.note = note
            self.checksum = checksum
            self.exerciseIDs = exerciseIDs
            self.content = content
        }
    }

    /// The profile's blocks (without the free-rides container).
    public var blocks: [Block]
    /// The latest logged set across the profile — the "stale export" warning.
    public var lastLoggedSetAt: Date?
    /// Issue #579: whose blocks these are, checked against the plan's `athleteId`; nil skips it.
    public var athlete: InterchangeAthlete?

    /// Issue #603: the profile's library, for the plan's `exerciseAdjustments`.
    public var exercises: [InterchangePlanLibrary.ExerciseInfo]

    public init(
        blocks: [Block], lastLoggedSetAt: Date?, athlete: InterchangeAthlete? = nil,
        exercises: [InterchangePlanLibrary.ExerciseInfo] = []
    ) {
        self.blocks = blocks
        self.lastLoggedSetAt = lastLoggedSetAt
        self.athlete = athlete
        self.exercises = exercises
    }
}

/// A week plan that passed `InterchangeWeekPlanValidator`, with the before/after rows the preview
/// shows. The only input `InterchangeWeekPlanImporter.apply` accepts — which checks everything
/// again against the store before it writes.
nonisolated public struct InterchangeValidatedWeekPlan: Equatable, Sendable {
    nonisolated public struct Change: Equatable, Sendable {
        public var dayId: UUID
        public var isCycling: Bool
        public var rideName: String?
        public var oldDate: Date
        public var newDate: Date
        public var oldNote: String
        /// nil = the note stays.
        public var newNote: String?
        /// Issue #942: the start time before and after, in minutes after midnight; nil = none.
        public var oldStartMinute: Int?
        public var newStartMinute: Int?

        public var movesDate: Bool { oldDate != newDate }
        public var changesStart: Bool { oldStartMinute != newStartMinute }
    }

    public let plan: InterchangeWeekPlan
    public let blockName: String
    public let weekName: String
    /// In the order of the new dates.
    public let changes: [Change]
    public let warnings: [InterchangePlanIssue]
    /// Issue #603: the plan's `exerciseAdjustments`, resolved against the library.
    public var factorChanges: [InterchangeFactorChange] = []
}

nonisolated public enum InterchangeWeekPlanValidation: Equatable, Sendable {
    case valid(InterchangeValidatedWeekPlan)
    case invalid(errors: [InterchangePlanIssue], warnings: [InterchangePlanIssue])
}

/// Strict, pure check of a week plan against the phone's current data (issue #518). Every finding
/// is collected; any error rejects the whole plan.
nonisolated public enum InterchangeWeekPlanValidator {

    public static func validate(
        data: Data, state: InterchangeWeekPlanState, now: Date, calendar: Calendar = .current
    ) -> InterchangeWeekPlanValidation {
        let decoder = InterchangeExportEncoder.makePlanDecoder(calendar: calendar)
        let plan: InterchangeWeekPlan
        do {
            plan = try decoder.decode(InterchangeWeekPlan.self, from: data)
        } catch let error as DecodingError {
            return .invalid(errors: [InterchangePlanDecoder.describe(error)], warnings: [])
        } catch {
            return .invalid(
                errors: [.error(.unreadableFile, path: "", error.localizedDescription)], warnings: []
            )
        }
        return validate(plan, state: state, now: now, calendar: calendar)
    }

    public static func validate(
        _ plan: InterchangeWeekPlan, state: InterchangeWeekPlanState, now: Date, calendar: Calendar = .current
    ) -> InterchangeWeekPlanValidation {
        // Final review: the entry limits hold for every kind of plan (#892, L28), so a hand-made
        // week can't hang the checks in `validateEntries` either.
        if let issue = InterchangePlanLimits.oversized(
            plan.days.map { ($0.exercises ?? []).map(\.sets.count) },
            adjustments: plan.exerciseAdjustments?.count ?? 0,
            segments: plan.days.compactMap { $0.cycling?.segments.count }
        ) {
            return .invalid(errors: [issue], warnings: [])
        }
        return validateEntries(plan, state: state, now: now, calendar: calendar)
    }

    private static func validateEntries(
        _ plan: InterchangeWeekPlan, state: InterchangeWeekPlanState, now: Date, calendar: Calendar
    ) -> InterchangeWeekPlanValidation {
        // Before the early returns below, so every finding comes back in one round trip.
        let adjustments = adjustmentOutcome(plan, state: state)
        var errors = headerErrors(plan) + adjustments.errors
        if let issue = state.athlete?.issue(forPlanAthleteID: plan.athleteId) { errors.append(issue) }
        var warnings = adjustments.warnings
        if let basedOn = plan.basedOnExportAt, let logged = state.lastLoggedSetAt, basedOn < logged {
            warnings.append(.warning(
                .staleExport, path: "basedOnExportAt",
                "The plan is based on an export older than the last logged set — newer training isn't considered."
            ))
        }
        guard let block = state.blocks.first(where: { $0.id == plan.blockId }) else {
            errors.append(.error(
                .weekUnknownBlock, path: "blockId", "No block with this id — use a block id from the context file."
            ))
            return .invalid(errors: errors, warnings: warnings)
        }
        if !block.isOpen {
            errors.append(.error(
                .weekBlockClosed, path: "blockId",
                "“\(block.name)” is closed; a week plan only changes an open block."
            ))
        }
        guard let week = block.weeks.first(where: { $0.id == plan.weekId }) else {
            errors.append(.error(.weekUnknownWeek, path: "weekId", "“\(block.name)” has no week with this id."))
            return .invalid(errors: errors, warnings: warnings)
        }
        var seen = Set<UUID>()
        var changes: [InterchangeValidatedWeekPlan.Change] = []
        for (index, planned) in plan.days.enumerated() {
            let path = "days[\(index)]"
            guard seen.insert(planned.dayId).inserted else {
                errors.append(.error(.weekDuplicateDay, path: path, "This day is named twice."))
                continue
            }
            guard let day = week.days.first(where: { $0.id == planned.dayId }) else {
                errors.append(.error(.weekUnknownDay, path: path, "No day with this id in \(week.name)."))
                continue
            }
            let (change, dayErrors) = check(planned, against: day, week: week, now: now, calendar: calendar)
            errors += dayErrors
            changes.append(change)
        }
        guard errors.isEmpty else { return .invalid(errors: errors, warnings: warnings) }
        warnings += sameDayStrengthWarnings(week: week, changes: changes, calendar: calendar)
        let ordered = changes.sorted { ($0.newDate, $0.isCycling ? 1 : 0) < ($1.newDate, $1.isCycling ? 1 : 0) }
        return .valid(InterchangeValidatedWeekPlan(
            plan: plan, blockName: block.name, weekName: week.name, changes: ordered, warnings: warnings,
            factorChanges: adjustments.changes
        ))
    }

    /// Issue #603: the plan's factor changes — and the empty-plan error, as a plan that adjusts a
    /// factor needs no day.
    private static func adjustmentOutcome(
        _ plan: InterchangeWeekPlan, state: InterchangeWeekPlanState
    ) -> InterchangeExerciseAdjustments.Outcome {
        var outcome = InterchangeExerciseAdjustments.check(plan.exerciseAdjustments ?? [], exercises: state.exercises)
        if plan.days.isEmpty && (plan.exerciseAdjustments ?? []).isEmpty {
            outcome.errors.append(.error(
                .emptyWeek, path: "days", "The week plan names no day and adjusts no exercise."
            ))
        }
        return outcome
    }

    private static func headerErrors(_ plan: InterchangeWeekPlan) -> [InterchangePlanIssue] {
        var errors: [InterchangePlanIssue] = []
        if plan.format != InterchangePlan.formatIdentifier {
            errors.append(.error(.unknownFormat, path: "format", "Expected \"\(InterchangePlan.formatIdentifier)\"."))
        }
        if plan.formatVersion != InterchangePlan.currentFormatVersion {
            errors.append(.error(
                .unsupportedVersion, path: "formatVersion",
                "This app reads version \(InterchangePlan.currentFormatVersion), found \(plan.formatVersion)."
            ))
        }
        return errors
    }

    /// A warning for every day that ends up with two strength sessions (skipped ones don't count).
    private static func sameDayStrengthWarnings(
        week: InterchangeWeekPlanState.Week, changes: [InterchangeValidatedWeekPlan.Change], calendar: Calendar
    ) -> [InterchangePlanIssue] {
        let newDates = Dictionary(changes.map { ($0.dayId, $0.newDate) }, uniquingKeysWith: { first, _ in first })
        let strengthDays = week.days
            .filter { !$0.isCycling && $0.status != .skipped }
            .map { calendar.startOfDay(for: newDates[$0.id] ?? $0.date) }
        let doubled = Dictionary(grouping: strengthDays, by: { $0 }).filter { $0.value.count > 1 }.keys.sorted()
        return doubled.map { date in
            InterchangePlanIssue.warning(
                .weekSameDayStrength,
                path: InterchangePlanPath.join(week.name, InterchangePlanValidator.dayLabel(date, calendar: calendar)),
                "Two strength sessions land on this day."
            )
        }
    }

    /// The rules for one named day, and the change it makes when they all hold.
    private static func check(
        _ planned: InterchangeWeekPlan.Day, against day: InterchangeWeekPlanState.Day,
        week: InterchangeWeekPlanState.Week, now: Date, calendar: Calendar
    ) -> (InterchangeValidatedWeekPlan.Change, [InterchangePlanIssue]) {
        var errors: [InterchangePlanIssue] = []
        let label = InterchangePlanPath.join(week.name, InterchangePlanValidator.dayLabel(day.date, calendar: calendar))
        if planned.exercises != nil || planned.cycling != nil {
            errors.append(.error(
                .weekContentNotSupported, path: label,
                "A week plan only moves days and sets notes; it can't change exercises or rides yet."
            ))
        }
        if day.status != .planned || day.isStarted || day.hasLog {
            errors.append(.error(
                .weekDayLocked, path: label, "This day is already trained, skipped or started; it can't move."
            ))
        }
        if !day.matches(checksum: planned.checksum) {
            errors.append(.error(
                .weekDayChanged, path: label,
                "This day changed on the phone after the export. Export again and plan from the new file."
            ))
        }
        let newDate = WeekPlan.moved(day.date, to: planned.date, calendar: calendar)
        let sameWeek = WeekPlan.weekStart(of: newDate, calendar: calendar)
            == WeekPlan.weekStart(of: day.date, calendar: calendar)
        if !sameWeek {
            errors.append(.error(
                .weekDateOutsideWeek, path: label, "The new date leaves the day's Monday-to-Sunday week."
            ))
        }
        if newDate != day.date, calendar.startOfDay(for: newDate) < calendar.startOfDay(for: now) {
            errors.append(.error(.weekDateInPast, path: label, "The new date lies in the past."))
        }
        let newNote = planned.note.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let startChange = PlannedStartTime.Change(field: planned.startTime)
        if startChange == nil, let text = planned.startTime {
            errors.append(.error(
                .invalidStartTime, path: InterchangePlanPath.join(label, "startTime"),
                "\"startTime\" \"\(text)\" is no time of day — write it as HH:mm (00:00 to 23:59), "
                    + "or \"\" to remove it."
            ))
        }
        let change = InterchangeValidatedWeekPlan.Change(
            dayId: day.id, isCycling: day.isCycling, rideName: day.rideName, oldDate: day.date,
            newDate: newDate, oldNote: day.note, newNote: newNote == day.note ? nil : newNote,
            oldStartMinute: day.startMinute,
            newStartMinute: (startChange ?? .keep).applied(to: day.startMinute)
        )
        return (change, errors)
    }
}
