import Foundation

/// A plan that passed `InterchangePlanValidator` — the only input `InterchangePlanImporter`
/// accepts. Carries the warnings the preview shows.
nonisolated public struct InterchangeValidatedPlan: Equatable, Sendable {
    public let plan: InterchangePlan
    public let warnings: [InterchangePlanIssue]
    /// Issue #603: the plan's `exerciseAdjustments`, resolved against the library.
    public var factorChanges: [InterchangeFactorChange] = []
    /// Review M3: the athlete's own ride templates the plan replaces.
    public var templateReplacements: [InterchangeTemplateReplacement] = []
    /// Issue #720: the block the plan replaces (explicitly) or may update (a match the preview offers).
    public var replacement: InterchangeBlockReplacement?
}

/// The validator's verdict: all or nothing.
nonisolated public enum InterchangePlanValidation: Equatable, Sendable {
    case valid(InterchangeValidatedPlan)
    case invalid(errors: [InterchangePlanIssue], warnings: [InterchangePlanIssue])

    public var errors: [InterchangePlanIssue] {
        if case .invalid(let errors, _) = self { return errors }
        return []
    }

    public var warnings: [InterchangePlanIssue] {
        switch self {
        case .valid(let plan): plan.warnings
        case .invalid(_, let warnings): warnings
        }
    }

    public var validatedPlan: InterchangeValidatedPlan? {
        if case .valid(let plan) = self { return plan }
        return nil
    }
}

/// How a plan refers to an exercise: an existing library id, or a `newExercises` key.
nonisolated enum InterchangeExerciseReference: Hashable, Sendable {
    case existing(UUID)
    case new(String)

    /// Exactly one of the two fields must be set; `nil` otherwise.
    init?(exerciseId: UUID?, newExerciseKey: String?) {
        switch (exerciseId, newExerciseKey) {
        case (let id?, nil): self = .existing(id)
        case (nil, let key?): self = .new(key)
        default: return nil
        }
    }
}

/// Strict, pure check of a `capybara.plan` file against the athlete's library (issue #442).
/// Every rule of `docs/interchange/plan-v1.md` runs and every finding is collected, so Claude gets
/// the complete list in one round trip. Any error rejects the whole plan; warnings never do.
nonisolated public enum InterchangePlanValidator {

    /// Decodes `data` and validates it. A file that doesn't decode yields exactly one error.
    public static func validate(
        data: Data, library: InterchangePlanLibrary, now: Date, calendar: Calendar = .current
    ) -> InterchangePlanValidation {
        switch InterchangePlanDecoder.decode(data, calendar: calendar) {
        case .success(let plan):
            return validate(plan, library: library, now: now, calendar: calendar)
        case .failure(let failure):
            return .invalid(errors: [failure.issue], warnings: [])
        }
    }

    public static func validate(
        _ plan: InterchangePlan, library: InterchangePlanLibrary, now: Date, calendar: Calendar = .current
    ) -> InterchangePlanValidation {
        let planDays = plan.weeks.flatMap(\.days)
        let days = planDays.map { ($0.exercises ?? []).map(\.sets.count) }
        let segments = planDays.compactMap { $0.cycling?.segments.count }
            + (plan.rideTemplates ?? []).map(\.segments.count)
        if let issue = InterchangePlanLimits.oversized(
            days, newExercises: plan.newExercises?.count ?? 0, rideTemplates: plan.rideTemplates?.count ?? 0,
            adjustments: plan.exerciseAdjustments?.count ?? 0, segments: segments
        ) {
            return .invalid(errors: [issue], warnings: [])
        }
        var run = Run(plan: plan, library: library, calendar: calendar)
        if plan.format != InterchangePlan.formatIdentifier {
            run.error(.unknownFormat, "format", "Expected \"\(InterchangePlan.formatIdentifier)\".")
        }
        if plan.formatVersion != InterchangePlan.currentFormatVersion {
            run.error(
                .unsupportedVersion, "formatVersion",
                "This app reads version \(InterchangePlan.currentFormatVersion), found \(plan.formatVersion)."
            )
        }
        if let issue = library.athlete?.issue(forPlanAthleteID: plan.athleteId) { run.errors.append(issue) }
        run.checkBlock()
        run.checkNewExercises()
        run.checkRideTemplates()
        run.checkCoachedAthleteRides()
        run.checkStartOneRepMaxes()
        run.checkWeeks()
        run.checkDateRange(now: now)
        run.collectWarnings(now: now)
        run.checkExistingBlocks()
        let replacement = run.checkReplacement()
        let replacements = run.checkReplacedTemplates()
        let adjustments = InterchangeExerciseAdjustments.check(
            plan.exerciseAdjustments ?? [], exercises: library.exercises
        )
        run.errors += adjustments.errors
        run.warnings += adjustments.warnings
        guard run.errors.isEmpty else { return .invalid(errors: run.errors, warnings: run.warnings) }
        return .valid(InterchangeValidatedPlan(
            plan: plan, warnings: run.warnings, factorChanges: adjustments.changes,
            templateReplacements: replacements, replacement: replacement
        ))
    }

    // MARK: - Shared helpers

    /// `yyyy-MM-dd` in `calendar`'s time zone — the day label of an issue path.
    static func dayLabel(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The week's cycle name: its own, else "W<n>".
    public static func weekName(_ week: InterchangePlan.Week, index: Int) -> String {
        let trimmed = week.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "W\(index + 1)" : trimmed
    }

    /// The new exercises, creation order: everything that isn't a variation first, so a variation's
    /// base (possibly another new exercise) already has its id.
    static func creationOrder(_ exercises: [InterchangePlan.NewExercise]) -> [InterchangePlan.NewExercise] {
        exercises.filter { $0.kind != .variation } + exercises.filter { $0.kind == .variation }
    }
}

// MARK: - One validation run

extension InterchangePlanValidator {
    /// What the set rules need to know about a referenced exercise, existing or new.
    nonisolated struct ResolvedExercise: Equatable, Sendable {
        var name: String
        var kind: ExerciseKind
        var target: SetTarget
        var load: SetLoad
        /// Main lift or variation with a base: plans via reps + RPE, never kg.
        var plansAgainstOneRepMax: Bool
        /// The lift whose 1RM the exercise plans against (itself, or a variation's base).
        var oneRepMaxLift: InterchangeExerciseReference?
    }

    nonisolated struct Run {
        let plan: InterchangePlan
        let library: InterchangePlanLibrary
        let calendar: Calendar
        var errors: [InterchangePlanIssue] = []
        var warnings: [InterchangePlanIssue] = []
        /// Every declared new exercise by key (also the invalid ones, so a slot referencing them
        /// doesn't add a second, misleading "unknown key" error).
        var newExercises: [String: ResolvedExercise] = [:]
        /// Lifts that have a start 1RM.
        var coveredLifts: Set<InterchangeExerciseReference> = []
        /// 1RM lifts planned somewhere, in first-use order, with a display name.
        var plannedLifts: [(InterchangeExerciseReference, String)] = []

        init(plan: InterchangePlan, library: InterchangePlanLibrary, calendar: Calendar) {
            self.plan = plan
            self.library = library
            self.calendar = calendar
        }

        mutating func error(_ code: InterchangePlanIssue.Code, _ path: String, _ message: String) {
            errors.append(.error(code, path: path, message))
        }

        mutating func warning(_ code: InterchangePlanIssue.Code, _ path: String, _ message: String) {
            warnings.append(.warning(code, path: path, message))
        }

        // MARK: Block

        mutating func checkBlock() {
            if plan.block.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                error(.emptyBlockName, "block.name", "The block needs a name.")
            }
            let invalid = plan.block.trainingWeekdays.filter { !(1...7).contains($0) }
            if !invalid.isEmpty {
                let list = invalid.map(String.init).joined(separator: ", ")
                error(
                    .invalidWeekday, "block.trainingWeekdays",
                    "Weekdays are 1 (Sunday) … 7 (Saturday), found \(list)."
                )
            }
        }

        // MARK: Exercise references

        /// Resolves a slot's or 1RM's reference, reporting why it doesn't resolve.
        mutating func resolve(
            exerciseId: UUID?, newExerciseKey: String?, path: String
        ) -> (InterchangeExerciseReference, ResolvedExercise)? {
            guard let reference = InterchangeExerciseReference(
                exerciseId: exerciseId, newExerciseKey: newExerciseKey
            ) else {
                error(.ambiguousReference, path, "Set exactly one of \"exerciseId\" and \"newExerciseKey\".")
                return nil
            }
            switch reference {
            case .existing(let id):
                guard let info = library.exercise(id: id) else {
                    error(
                        .unknownExercise, path,
                        "No exercise with id \(id.uuidString) in the library — use an id from the export "
                            + "or declare it in \"newExercises\"."
                    )
                    return nil
                }
                var lift: InterchangeExerciseReference?
                if info.kind == .mainLift {
                    lift = .existing(id)
                } else if let base = info.oneRepMaxBaseExerciseId {
                    lift = .existing(base)
                }
                return (reference, ResolvedExercise(
                    name: info.name, kind: info.kind, target: info.target, load: info.load,
                    plansAgainstOneRepMax: info.plansAgainstOneRepMax, oneRepMaxLift: lift
                ))
            case .new(let key):
                guard let resolved = newExercises[key] else {
                    error(.unknownNewExerciseKey, path, "No new exercise with key \"\(key)\" in \"newExercises\".")
                    return nil
                }
                return (reference, resolved)
            }
        }

        // MARK: Start 1RMs

        mutating func checkStartOneRepMaxes() {
            for (index, entry) in (plan.block.startOneRepMaxes ?? []).enumerated() {
                let path = "block.startOneRepMaxes[\(index)]"
                guard case let (reference, exercise)? = resolve(
                    exerciseId: entry.exerciseId, newExerciseKey: entry.newExerciseKey, path: path
                ) else { continue }
                let label = InterchangePlanPath.join(path, exercise.name)
                if exercise.kind != .mainLift {
                    error(
                        .invalidStartOneRepMax, label,
                        "Only main lifts carry a 1RM — variations derive theirs from their base."
                    )
                }
                if !entry.valueKg.isFinite || entry.valueKg <= 0 || entry.valueKg > Plausible.maxKilograms {
                    error(
                        .invalidStartOneRepMax, label,
                        "The 1RM must be a positive number of kg, at most \(Int(Plausible.maxKilograms))."
                    )
                }
                if coveredLifts.contains(reference) {
                    error(.duplicateStartOneRepMax, label, "This lift has more than one start 1RM.")
                }
                coveredLifts.insert(reference)
            }
        }

        // MARK: Warnings (and the 1RM check, which needs every planned lift first)

        /// Whether the lift has an own 1RM in the 1RM history (Progress, on the lift's page) — never
        /// true for a new exercise.
        func hasSettingsOneRepMax(_ lift: InterchangeExerciseReference) -> Bool {
            if case .existing(let id) = lift { return library.oneRepMaxExerciseIDs.contains(id) }
            return false
        }

        mutating func collectWarnings(now: Date) {
            if let basedOn = plan.basedOnExportAt, let logged = library.lastLoggedSetAt, basedOn < logged {
                warning(
                    .staleExport, "basedOnExportAt",
                    "The plan is based on an export older than the last logged set — "
                        + "newer training isn't considered."
                )
            }
            if let first = plan.weeks.first?.days.first?.date,
               calendar.startOfDay(for: first) < calendar.startOfDay(for: now) {
                let label = InterchangePlanValidator.dayLabel(first, calendar: calendar)
                warning(.startInPast, "", "The block starts in the past (\(label)).")
            }
            for (lift, name) in plannedLifts where !coveredLifts.contains(lift) {
                if hasSettingsOneRepMax(lift) {
                    warning(
                        .missingStartOneRepMax, "block.startOneRepMaxes",
                        "No start 1RM for \(name) — the block freezes the 1RM from the 1RM history valid at its start."
                    )
                } else {
                    error(
                        .missingOneRepMax, "block.startOneRepMaxes",
                        "\(name) has no 1RM (none in the plan, none in the 1RM history), so no weights can be "
                            + "suggested — add a start 1RM."
                    )
                }
            }
        }
    }
}
