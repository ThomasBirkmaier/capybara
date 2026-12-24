import Foundation

/// The athlete's focus as Claude writes it (issue #658): the same `capybara.plan` file, version 1,
/// with `kind: "focus"` and one `focus` object (`AthleteFocus`). It creates and changes no block
/// and no training: once the athlete taps Apply after the preview, the app keeps it as the newest
/// version of the focus (`AthleteFocusHistory`). See `docs/interchange/plan-v1.md`, "Focus".
nonisolated public struct InterchangeFocusPlan: Codable, Equatable, Sendable {
    /// The `kind` value of a focus file.
    public static let kind = "focus"

    public var format: String
    public var formatVersion: Int
    public var kind: String
    public var createdAt: Date?
    /// Free text, e.g. "Claude".
    public var createdBy: String?
    /// Issue #579: the athlete the focus is for, as in `InterchangePlan.athleteId`.
    public var athleteId: UUID?
    public var focus: AthleteFocus

    public init(
        format: String = InterchangePlan.formatIdentifier,
        formatVersion: Int = InterchangePlan.currentFormatVersion,
        createdAt: Date? = nil, createdBy: String? = nil, athleteId: UUID? = nil, focus: AthleteFocus
    ) {
        self.format = format
        self.formatVersion = formatVersion
        kind = Self.kind
        self.createdAt = createdAt
        self.createdBy = createdBy
        self.athleteId = athleteId
        self.focus = focus
    }

    /// Reads a focus file: version header first (as `InterchangePlanDecoder`), then the full
    /// decode, so a newer version is rejected with a version message instead of a schema error.
    public static func decode(_ data: Data) -> Result<InterchangeFocusPlan, InterchangePlanDecoder.Failure> {
        if case .failure(let failure) = InterchangePlanDecoder.checkHeader(data) { return .failure(failure) }
        do {
            return .success(try InterchangeExportEncoder.makeDecoder().decode(InterchangeFocusPlan.self, from: data))
        } catch let error as DecodingError {
            return .failure(.init(issue: InterchangePlanDecoder.describe(error)))
        } catch {
            return .failure(.init(issue: .error(.invalidSchema, path: "", error.localizedDescription)))
        }
    }
}

/// A focus file that passed `InterchangeFocusValidator`, with the rows of the preview ("old →
/// new"). The only input `InterchangeFocusImporter.apply` accepts.
nonisolated public struct InterchangeValidatedFocus: Equatable, Sendable {
    /// One lift or the bike, before and after.
    nonisolated public struct EntryChange: Equatable, Sendable, Identifiable {
        public var subject: FocusStanding.Subject
        /// The lift's name; empty for the bike.
        public var name: String
        public var old: AthleteFocus.Entry?
        public var new: AthleteFocus.Entry?

        public var id: FocusStanding.Subject { subject }
        public var isChanged: Bool { old != new }
    }

    /// One weekly goal, before and after.
    nonisolated public struct WeeklyChange: Equatable, Sendable, Identifiable {
        public var measure: AthleteFocus.WeeklyMeasure
        public var old: Double?
        public var new: Double?

        public var id: AthleteFocus.WeeklyMeasure { measure }
        public var isChanged: Bool { old != new }
    }

    public let plan: InterchangeFocusPlan
    /// The focus it replaces; nil for the first one.
    public let previous: AthleteFocus?
    /// The new focus's lifts in its order, then lifts it drops, then the bike.
    public let entries: [EntryChange]
    public let weekly: [WeeklyChange]
    public let warnings: [InterchangePlanIssue]

    public var focus: AthleteFocus { plan.focus }
    public var noteChanged: Bool { Self.trimmed(previous?.note) != Self.trimmed(plan.focus.note) }
    /// Issue #1146: whether the start day differs from the previous focus's.
    public var startChanged: Bool { previous?.from != plan.focus.from }

    static func trimmed(_ text: String?) -> String? {
        guard let value = text?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
}

nonisolated public enum InterchangeFocusValidation: Equatable, Sendable {
    case valid(InterchangeValidatedFocus)
    case invalid(errors: [InterchangePlanIssue], warnings: [InterchangePlanIssue])

    public var errors: [InterchangePlanIssue] {
        if case .invalid(let errors, _) = self { return errors }
        return []
    }

    public var warnings: [InterchangePlanIssue] {
        switch self {
        case .valid(let focus): return focus.warnings
        case .invalid(_, let warnings): return warnings
        }
    }

    public var validatedFocus: InterchangeValidatedFocus? {
        if case .valid(let focus) = self { return focus }
        return nil
    }
}

/// Strict, pure check of a focus file (issue #658) against the athlete's library. Any error
/// rejects the whole file.
///
/// Errors: the header (format, version, kind, athlete); an empty focus; a lift that isn't a main
/// lift of the library, or appears twice; a weekly goal measured twice; a value outside its range
/// (`liftRange` kg, `rideRange` W, weekly `rideHoursRange` h or `sessionsRange`); a floor above the
/// goal. Warnings: a goal date in the past, a limited entry without a note, a focus identical to
/// the current one, a start day (`from`) before today.
nonisolated public enum InterchangeFocusValidator {
    public static let liftRange = 1.0...600.0
    public static let rideRange = 30.0...1_500.0
    public static let rideHoursRange = 0.1...40.0
    public static let sessionsRange = 1.0...14.0

    public static func validate(
        data: Data, library: InterchangePlanLibrary, current: AthleteFocus?, now: Date, calendar: Calendar = .current
    ) -> InterchangeFocusValidation {
        switch InterchangeFocusPlan.decode(data) {
        case .success(let plan):
            return validate(plan, library: library, current: current, now: now, calendar: calendar)
        case .failure(let failure):
            return .invalid(errors: [failure.issue], warnings: [])
        }
    }

    public static func validate(
        _ plan: InterchangeFocusPlan, library: InterchangePlanLibrary, current: AthleteFocus?, now: Date,
        calendar: Calendar = .current
    ) -> InterchangeFocusValidation {
        var errors = headerIssues(plan, athlete: library.athlete)
        var warnings: [InterchangePlanIssue] = []
        let focus = plan.focus
        if focus.isEmpty {
            errors.append(.error(
                .focusEmpty, path: "focus",
                "The focus names no lift, no bike and no weekly goal. Give at least one of them."
            ))
        }
        let today = calendar.startOfDay(for: now)
        if let from = focus.from, calendar.startOfDay(for: from) < today {
            warnings.append(.warning(
                .focusStartInPast, path: "focus.from",
                "The focus's start day has already passed: it applies at once, and entries without "
                    + "their own since count from that day."
            ))
        }
        checkLifts(
            focus.lifts, library: library, today: today, calendar: calendar, errors: &errors, warnings: &warnings
        )
        if let ride = focus.ride {
            check(
                ride, path: "focus.ride", name: "The bike", range: rideRange, unit: "W", today: today,
                calendar: calendar, errors: &errors, warnings: &warnings
            )
        }
        errors += weeklyIssues(focus.weekly)
        if let current, current == focus {
            warnings.append(.warning(.focusUnchanged, path: "", "This focus is the same as the current one."))
        }
        guard errors.isEmpty else { return .invalid(errors: errors, warnings: warnings) }
        return .valid(InterchangeValidatedFocus(
            plan: plan, previous: current,
            entries: entryChanges(new: focus, old: current, library: library),
            weekly: weeklyChanges(new: focus, old: current),
            warnings: warnings
        ))
    }

    private static func headerIssues(
        _ plan: InterchangeFocusPlan, athlete: InterchangeAthlete?
    ) -> [InterchangePlanIssue] {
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
        if plan.kind != InterchangeFocusPlan.kind {
            errors.append(.error(.invalidSchema, path: "kind", "Expected \"\(InterchangeFocusPlan.kind)\"."))
        }
        if let issue = athlete?.issue(forPlanAthleteID: plan.athleteId) {
            errors.append(issue)
        }
        return errors
    }

    // swiftlint:disable:next function_parameter_count
    private static func checkLifts(
        _ lifts: [AthleteFocus.LiftEntry], library: InterchangePlanLibrary, today: Date, calendar: Calendar,
        errors: inout [InterchangePlanIssue], warnings: inout [InterchangePlanIssue]
    ) {
        var seen = Set<UUID>()
        for (index, lift) in lifts.enumerated() {
            let path = "focus.lifts[\(index)]"
            guard let exercise = library.exercise(id: lift.exerciseId) else {
                errors.append(.error(
                    .focusUnknownLift, path: path + ".exerciseId",
                    "No exercise with this id — use a main lift's id from the context file."
                ))
                continue
            }
            if exercise.kind != .mainLift {
                errors.append(.error(
                    .focusNotMainLift, path: path + ".exerciseId",
                    "\(exercise.name) isn't a main lift; the focus holds main lifts only "
                        + "(their variations count with them)."
                ))
            }
            if !seen.insert(lift.exerciseId).inserted {
                errors.append(.error(.focusDuplicateLift, path: path, "\(exercise.name) appears twice in the focus."))
            }
            check(
                lift.entry, path: path, name: exercise.name, range: liftRange, unit: "kg", today: today,
                calendar: calendar, errors: &errors, warnings: &warnings
            )
        }
    }

    private static func weeklyIssues(_ goals: [AthleteFocus.WeeklyGoal]) -> [InterchangePlanIssue] {
        var errors: [InterchangePlanIssue] = []
        var measures = Set<AthleteFocus.WeeklyMeasure>()
        for (index, goal) in goals.enumerated() {
            let path = "focus.weekly[\(index)]"
            if !measures.insert(goal.measure).inserted {
                errors.append(.error(
                    .focusDuplicateWeeklyGoal, path: path,
                    "\"\(goal.measure.rawValue)\" has two weekly goals; keep one."
                ))
            }
            let range = goal.measure == .rideHours ? rideHoursRange : sessionsRange
            if !range.contains(goal.minimum) {
                errors.append(.error(
                    .focusInvalidValue, path: path + ".minimum",
                    "\(FocusPlanCheck.formatted(goal.minimum)) is outside \(span(range))."
                ))
            }
        }
        return errors
    }

    /// "30–1500"
    private static func span(_ range: ClosedRange<Double>) -> String {
        "\(FocusPlanCheck.formatted(range.lowerBound))–\(FocusPlanCheck.formatted(range.upperBound))"
    }

    // swiftlint:disable:next function_parameter_count
    private static func check(
        _ entry: AthleteFocus.Entry, path: String, name: String, range: ClosedRange<Double>, unit: String,
        today: Date, calendar: Calendar, errors: inout [InterchangePlanIssue], warnings: inout [InterchangePlanIssue]
    ) {
        func outside(_ value: Double) -> String {
            "\(FocusPlanCheck.formatted(value)) \(unit) is outside \(span(range)) \(unit)."
        }
        if let goal = entry.goal {
            if !range.contains(goal.value) {
                errors.append(.error(.focusInvalidValue, path: path + ".goal.value", outside(goal.value)))
            }
            if let deadline = goal.by, calendar.startOfDay(for: deadline) < today {
                warnings.append(.warning(
                    .focusGoalDateInPast, path: path + ".goal.by", "\(name): the goal's date has already passed."
                ))
            }
        }
        if let floor = entry.floor {
            if !range.contains(floor) {
                errors.append(.error(.focusInvalidValue, path: path + ".floor", outside(floor)))
            } else if let goal = entry.goal?.value, floor > goal {
                errors.append(.error(
                    .focusInvalidValue, path: path + ".floor",
                    "\(name): the floor (\(FocusPlanCheck.formatted(floor)) \(unit)) lies above the goal "
                        + "(\(FocusPlanCheck.formatted(goal)) \(unit))."
                ))
            }
        }
        if entry.stance == .limited, InterchangeValidatedFocus.trimmed(entry.note) == nil {
            warnings.append(.warning(
                .focusLimitedWithoutNote, path: path + ".note",
                "\(name) is limited without a note; a few words (e.g. the injury) help later."
            ))
        }
    }

    static func entryChanges(
        new: AthleteFocus, old: AthleteFocus?, library: InterchangePlanLibrary
    ) -> [InterchangeValidatedFocus.EntryChange] {
        func name(_ id: UUID) -> String { library.exercise(id: id)?.name ?? "Lift" }
        var rows = new.lifts.map { lift in
            InterchangeValidatedFocus.EntryChange(
                subject: .lift(lift.exerciseId), name: name(lift.exerciseId),
                old: old?.lift(lift.exerciseId)?.entry, new: lift.entry
            )
        }
        for lift in old?.lifts ?? [] where new.lift(lift.exerciseId) == nil {
            rows.append(.init(subject: .lift(lift.exerciseId), name: name(lift.exerciseId), old: lift.entry, new: nil))
        }
        if new.ride != nil || old?.ride != nil {
            rows.append(.init(subject: .ride, name: "", old: old?.ride, new: new.ride))
        }
        return rows
    }

    static func weeklyChanges(new: AthleteFocus, old: AthleteFocus?) -> [InterchangeValidatedFocus.WeeklyChange] {
        AthleteFocus.WeeklyMeasure.allCases.compactMap { measure in
            let before = old?.weeklyGoal(measure)?.minimum
            let after = new.weeklyGoal(measure)?.minimum
            guard before != nil || after != nil else { return nil }
            return .init(measure: measure, old: before, new: after)
        }
    }
}
