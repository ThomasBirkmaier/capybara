import Foundation

/// A history file that passed `InterchangeHistoryValidator` — the only input
/// `InterchangeHistoryImporter` accepts. Carries the warnings the preview shows.
nonisolated public struct InterchangeValidatedHistory: Equatable, Sendable {
    public let plan: InterchangeHistoryPlan
    public let warnings: [InterchangePlanIssue]
}

/// The validator's verdict: all or nothing.
nonisolated public enum InterchangeHistoryValidation: Equatable, Sendable {
    case valid(InterchangeValidatedHistory)
    case invalid(errors: [InterchangePlanIssue], warnings: [InterchangePlanIssue])

    public var errors: [InterchangePlanIssue] {
        if case .invalid(let errors, _) = self { return errors }
        return []
    }

    public var warnings: [InterchangePlanIssue] {
        switch self {
        case .valid(let history): history.warnings
        case .invalid(_, let warnings): warnings
        }
    }

    public var validatedHistory: InterchangeValidatedHistory? {
        if case .valid(let history) = self { return history }
        return nil
    }
}

/// Strict, pure check of a history file (issue #590) against the athlete's library and blocks.
/// Like `InterchangePlanValidator` it runs every rule and collects every finding, so Claude gets
/// the whole list in one round trip; any error rejects the whole file.
///
/// The rules: every day lies before today; within a block the days ascend and no date holds two
/// days; a trained day has at least one exercise with sets, a skipped day none; every set carries
/// the measurement its exercise needs (reps or a hold time, kg for loaded work); and no block
/// overlaps another block of the file or one already in the app — so a second import of the same
/// file is rejected instead of doubling the history.
nonisolated public enum InterchangeHistoryValidator {
    /// Performed reps per set: wider than the planner's range, since a real AMRAP can run long.
    public static let repsRange: ClosedRange<Int> = 1...100
    /// Recorded RPE: the app's scale (6–10), so imported sets read like logged ones; an easier
    /// set is imported without RPE.
    public static let rpeRange: ClosedRange<Double> = RPETable.minRPE...RPETable.maxRPE
    /// The days of one week lie within this many days, so a cycle stays a week.
    public static let maxWeekSpanDays = 6

    public static func validate(
        data: Data, library: InterchangePlanLibrary, now: Date, calendar: Calendar = .current
    ) -> InterchangeHistoryValidation {
        switch InterchangeHistoryPlan.decode(data, calendar: calendar) {
        case .success(let plan):
            return validate(plan, library: library, now: now, calendar: calendar)
        case .failure(let failure):
            return .invalid(errors: [failure.issue], warnings: [])
        }
    }

    public static func validate(
        _ history: InterchangeHistoryPlan, library: InterchangePlanLibrary, now: Date, calendar: Calendar = .current
    ) -> InterchangeHistoryValidation {
        let days = history.blocks.flatMap(\.weeks).flatMap(\.days).map { ($0.exercises ?? []).map(\.sets.count) }
        if let issue = InterchangePlanLimits.oversized(days, newExercises: history.newExercises?.count ?? 0) {
            return .invalid(errors: [issue], warnings: [])
        }
        var run = HistoryRun(history: history, library: library, calendar: calendar, now: now)
        run.checkHeader()
        // The block plan's rules for `newExercises`, so both kinds create exercises the same way.
        run.base.checkNewExercises()
        run.checkBlocks()
        run.checkOverlaps()
        run.collectWarnings()
        let errors = run.base.errors
        let warnings = run.base.warnings
        guard errors.isEmpty else { return .invalid(errors: errors, warnings: warnings) }
        return .valid(InterchangeValidatedHistory(plan: history, warnings: warnings))
    }

    /// The day span of each block in the file, in file order; nil for a block without days.
    static func spans(of history: InterchangeHistoryPlan, calendar: Calendar) -> [InterchangePlanLibrary.BlockSpan?] {
        history.blocks.map { block in
            InterchangePlanLibrary.BlockSpan.of(
                name: block.name.trimmingCharacters(in: .whitespacesAndNewlines),
                dates: block.weeks.flatMap(\.days).map { calendar.startOfDay(for: $0.date) }
            )
        }
    }
}

// MARK: - One validation run

extension InterchangeHistoryValidator {
    nonisolated struct HistoryRun {
        let history: InterchangeHistoryPlan
        let calendar: Calendar
        let today: Date
        /// The block plan's run, for its exercise rules, reference resolution and issue lists.
        var base: InterchangePlanValidator.Run
        /// Performed sets without RPE — one warning at the end, not one per set.
        var setsWithoutRPE = 0

        init(history: InterchangeHistoryPlan, library: InterchangePlanLibrary, calendar: Calendar, now: Date) {
            self.history = history
            self.calendar = calendar
            today = calendar.startOfDay(for: now)
            // Only `newExercises` of this stand-in plan are read (by `checkNewExercises`).
            let stand = InterchangePlan(
                format: history.format, formatVersion: history.formatVersion, createdAt: nil, createdBy: nil,
                basedOnExportAt: nil, athleteId: history.athleteId,
                block: InterchangePlan.Block(name: "", note: nil, trainingWeekdays: [], startOneRepMaxes: nil),
                newExercises: history.newExercises, rideTemplates: nil, weeks: []
            )
            base = InterchangePlanValidator.Run(plan: stand, library: library, calendar: calendar)
        }

        mutating func error(_ code: InterchangePlanIssue.Code, _ path: String, _ message: String) {
            base.error(code, path, message)
        }

        // MARK: Header

        mutating func checkHeader() {
            if history.format != InterchangePlan.formatIdentifier {
                error(.unknownFormat, "format", "Expected \"\(InterchangePlan.formatIdentifier)\".")
            }
            if history.formatVersion != InterchangePlan.currentFormatVersion {
                error(
                    .unsupportedVersion, "formatVersion",
                    "This app reads version \(InterchangePlan.currentFormatVersion), found \(history.formatVersion)."
                )
            }
            if history.kind != InterchangeHistoryPlan.kind {
                error(.invalidSchema, "kind", "Expected \"\(InterchangeHistoryPlan.kind)\".")
            }
            if let issue = base.library.athlete?.issue(forPlanAthleteID: history.athleteId) {
                base.errors.append(issue)
            }
        }

        // MARK: Blocks, weeks, days

        mutating func checkBlocks() {
            guard !history.blocks.isEmpty else {
                error(.emptyBlock, "blocks", "The file has no blocks.")
                return
            }
            for (blockIndex, block) in history.blocks.enumerated() {
                let name = block.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let blockPath = name.isEmpty ? "blocks[\(blockIndex)]" : name
                if name.isEmpty {
                    error(.emptyBlockName, blockPath, "The block needs a name.")
                }
                if block.weeks.isEmpty {
                    error(.emptyBlock, blockPath, "The block has no weeks.")
                }
                var previous: (day: Date, label: String)?
                for (weekIndex, week) in block.weeks.enumerated() {
                    let weekPath = InterchangePlanPath.join(blockPath, Self.weekName(week, index: weekIndex))
                    if week.days.isEmpty {
                        error(.emptyWeek, weekPath, "The week has no days.")
                    }
                    for day in week.days {
                        checkDate(of: day, weekPath: weekPath, previous: &previous)
                    }
                    checkWeekSpan(week, path: weekPath)
                }
            }
        }

        /// A week becomes one cycle, so its days may not spread over more than seven days.
        private mutating func checkWeekSpan(_ week: InterchangeHistoryPlan.Week, path: String) {
            let days = week.days.map { calendar.startOfDay(for: $0.date) }
            guard let first = days.min(), let last = days.max(),
                  let span = calendar.dateComponents([.day], from: first, to: last).day,
                  span > InterchangeHistoryValidator.maxWeekSpanDays else { return }
            error(
                .historyWeekTooLong, path,
                "The week's days span \(span + 1) days — split them into weeks of at most 7 days."
            )
        }

        /// Ascending dates within the block, one day per date, every day before today; then the day.
        private mutating func checkDate(
            of day: InterchangeHistoryPlan.Day, weekPath: String, previous: inout (day: Date, label: String)?
        ) {
            let label = InterchangePlanValidator.dayLabel(day.date, calendar: calendar)
            let dayPath = InterchangePlanPath.join(weekPath, label)
            let start = calendar.startOfDay(for: day.date)
            if let previous, start < previous.day {
                error(.datesNotAscending, dayPath, "The day comes before the previous one (\(previous.label)).")
            } else if let previous, start == previous.day {
                error(.duplicateDate, dayPath, "Two days fall on \(label).")
            }
            previous = (start, label)
            if start >= today {
                error(.historyDayNotPast, dayPath, "A history day must lie before today.")
            } else if day.date < Plausible.earliestDate {
                // Issue #891: "0224" for "2024" would stretch every curve over centuries.
                error(.dateOutOfRange, dayPath, "A history day must lie in 1990 or later.")
            }
            checkDay(day, path: dayPath)
        }

        /// The week's cycle name: its own, else "W<n>" — as for a block plan.
        static func weekName(_ week: InterchangeHistoryPlan.Week, index: Int) -> String {
            let trimmed = week.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "W\(index + 1)" : trimmed
        }

        private mutating func checkDay(_ day: InterchangeHistoryPlan.Day, path: String) {
            let slots = day.exercises ?? []
            if day.isSkipped {
                if !slots.isEmpty {
                    error(
                        .historySkippedWithExercises, path,
                        "A skipped day has no exercises — remove them or drop \"skipped\"."
                    )
                }
                return
            }
            if slots.isEmpty {
                error(
                    .historyDayEmpty, path,
                    "A trained day needs at least one exercise with sets — or mark it \"skipped\": true."
                )
            }
            for (index, slot) in slots.enumerated() {
                let fallback = InterchangePlanPath.join(path, "Exercise \(index + 1)")
                guard case let (_, exercise)? = base.resolve(
                    exerciseId: slot.exerciseId, newExerciseKey: slot.newExerciseKey, path: fallback
                ) else { continue }
                let slotPath = InterchangePlanPath.join(path, exercise.name)
                if slot.sets.isEmpty {
                    error(.noSets, slotPath, "The exercise has no sets.")
                }
                for (setIndex, set) in slot.sets.enumerated() {
                    let setPath = InterchangePlanPath.join(slotPath, "Set \(setIndex + 1)")
                    if !base.checkPerformedSet(set, exercise: exercise, path: setPath) { setsWithoutRPE += 1 }
                }
            }
        }

        // MARK: Overlaps

        /// No block may overlap another one of the file or a block already in the app (by its
        /// strength days), so history never mixes into a block and isn't imported twice.
        mutating func checkOverlaps() {
            let spans = InterchangeHistoryValidator.spans(of: history, calendar: calendar)
            let existing = base.library.blockSpans.map { span in
                InterchangePlanLibrary.BlockSpan(
                    name: span.name,
                    firstDay: calendar.startOfDay(for: span.firstDay),
                    lastDay: calendar.startOfDay(for: span.lastDay)
                )
            }
            for (index, span) in spans.enumerated() {
                guard let span else { continue }
                let path = span.name.isEmpty ? "blocks[\(index)]" : span.name
                for other in existing where Self.overlaps(span, other) {
                    error(
                        .historyOverlapsBlock, path,
                        "The block (\(label(span))) overlaps \"\(other.name)\" (\(label(other))) in the app. "
                            + "History only fills time without blocks — was this file imported before?"
                    )
                }
                for (otherIndex, other) in spans.enumerated() where otherIndex < index {
                    guard let other, Self.overlaps(span, other) else { continue }
                    error(
                        .historyBlocksOverlap, path,
                        "The block (\(label(span))) overlaps \"\(other.name)\" (\(label(other))) in this file."
                    )
                }
            }
        }

        static func overlaps(_ lhs: InterchangePlanLibrary.BlockSpan, _ rhs: InterchangePlanLibrary.BlockSpan) -> Bool {
            lhs.firstDay <= rhs.lastDay && rhs.firstDay <= lhs.lastDay
        }

        private func label(_ span: InterchangePlanLibrary.BlockSpan) -> String {
            let first = InterchangePlanValidator.dayLabel(span.firstDay, calendar: calendar)
            let last = InterchangePlanValidator.dayLabel(span.lastDay, calendar: calendar)
            return first == last ? first : "\(first) – \(last)"
        }

        // MARK: Warnings

        mutating func collectWarnings() {
            guard setsWithoutRPE > 0 else { return }
            base.warning(
                .historySetsWithoutRPE, "",
                "\(setsWithoutRPE) sets have no RPE — they count for volume and personal bests, not for the e1RM."
            )
        }
    }
}
