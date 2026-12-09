import Foundation

/// The training of one week as the athlete wrote it on the printed weekly sheet (issue #589):
/// Claude reads the scanned, hand-filled sheet and writes the performed sets as the same
/// `capybara.plan` file, version 1, with `kind: "log"`. Unlike a history file (#590) it creates
/// no block: it names open days of an existing week by the ids of the context file (the sheet's
/// code, `InterchangeSheetCode`, leads Claude to block and week) and logs their sets, so they
/// count exactly like sets logged in the app. See `docs/interchange/plan-v1.md`, "Training sheet".
///
/// Only days with nothing logged yet are filled — a log never overwrites what the app holds.
/// Values Claude couldn't read with confidence are named per set in `uncertain`; the preview
/// highlights them and lets the athlete correct them before the import.
nonisolated public struct InterchangeTrainingLog: Codable, Equatable, Sendable {
    /// The `kind` value of a training log.
    public static let kind = "log"

    public var format: String
    public var formatVersion: Int
    public var kind: String
    public var createdAt: Date?
    public var createdBy: String?
    /// Issue #579: the athlete the log is for, as in `InterchangePlan.athleteId`.
    public var athleteId: UUID?
    /// Free text: where the data comes from, e.g. "Scan W2.pdf". Shown in the preview, not stored.
    public var source: String?
    /// The code printed on the sheet, as read (`InterchangeSheetCode`). Optional; when given it
    /// must name this block and week, so a sheet read for the wrong week is caught.
    public var sheetCode: String?
    public var blockId: UUID
    /// The week (cycle) every day belongs to.
    public var weekId: UUID
    /// Free text from Claude, e.g. what it couldn't read. Shown in the preview, not stored.
    public var note: String?
    public var days: [Day]

    nonisolated public struct Day: Codable, Equatable, Sendable {
        public var dayId: UUID
        /// The day it was actually trained, when it differs from the plan; only the calendar day
        /// counts. Absent = the planned date. Never after today.
        public var date: Date?
        /// What the athlete wrote about the day; appended to the day's note.
        public var note: String?
        /// True for a planned day that didn't take place; it then has no exercises.
        public var skipped: Bool?
        public var exercises: [Slot]?

        public init(
            dayId: UUID, date: Date? = nil, note: String? = nil, skipped: Bool? = nil, exercises: [Slot]? = nil
        ) {
            self.dayId = dayId
            self.date = date
            self.note = note
            self.skipped = skipped
            self.exercises = exercises
        }

        var isSkipped: Bool { skipped == true }
    }

    /// One exercise of the day with the sets written for it. An exercise the day doesn't plan
    /// becomes an extra exercise.
    nonisolated public struct Slot: Codable, Equatable, Sendable {
        public var exerciseId: UUID
        public var note: String?
        public var sets: [LoggedValues]

        public init(exerciseId: UUID, note: String? = nil, sets: [LoggedValues]) {
            self.exerciseId = exerciseId
            self.note = note
            self.sets = sets
        }
    }

    /// One set as written on the sheet, with the fields Claude isn't sure about.
    nonisolated public struct LoggedValues: Codable, Equatable, Sendable {
        public var reps: Int?
        public var weight: Double?
        public var rpe: Double?
        public var durationSeconds: Double?
        /// Field names Claude couldn't read with confidence: `weight`, `reps`, `rpe`,
        /// `durationSeconds`. Unknown names are ignored.
        public var uncertain: [String]?

        public init(
            reps: Int? = nil, weight: Double? = nil, rpe: Double? = nil, durationSeconds: Double? = nil,
            uncertain: [String]? = nil
        ) {
            self.reps = reps
            self.weight = weight
            self.rpe = rpe
            self.durationSeconds = durationSeconds
            self.uncertain = uncertain
        }

        /// The fields as the history rules check them.
        var performed: InterchangeHistoryPlan.PerformedSet {
            InterchangeHistoryPlan.PerformedSet(reps: reps, weight: weight, rpe: rpe, durationSeconds: durationSeconds)
        }

        /// The known uncertain fields.
        public var uncertainFields: Set<Field> {
            Set((uncertain ?? []).compactMap(Field.init(rawValue:)))
        }

        public var isUncertain: Bool { !uncertainFields.isEmpty }
    }

    /// A field of a set that can be marked uncertain.
    nonisolated public enum Field: String, CaseIterable, Sendable {
        case weight
        case reps
        case rpe
        case durationSeconds
    }
}

extension InterchangeTrainingLog {
    /// Reads a training log: version header first (as `InterchangePlanDecoder`), then the full
    /// decode, so a newer version is rejected with a version message instead of a schema error.
    nonisolated public static func decode(
        _ data: Data, calendar: Calendar = .current
    ) -> Result<InterchangeTrainingLog, InterchangePlanDecoder.Failure> {
        if case .failure(let failure) = InterchangePlanDecoder.checkHeader(data) { return .failure(failure) }
        do {
            return .success(try InterchangeExportEncoder.makePlanDecoder(calendar: calendar).decode(
                InterchangeTrainingLog.self, from: data
            ))
        } catch let error as DecodingError {
            return .failure(.init(issue: InterchangePlanDecoder.describe(error)))
        } catch {
            return .failure(.init(issue: .error(.invalidSchema, path: "", error.localizedDescription)))
        }
    }

    /// The JSON of this log, for a corrected copy (the preview's edits) to be checked again.
    nonisolated public func encoded() throws -> Data {
        try InterchangeExportEncoder.makeEncoder().encode(self)
    }

    /// The log with one set replaced by the athlete's correction from the preview — which counts
    /// as checked, so its `uncertain` marks are dropped. Unchanged when an index is out of range.
    /// The caller validates the result again before showing or importing it.
    nonisolated public func correcting(
        day dayIndex: Int, exercise exerciseIndex: Int, set setIndex: Int, with values: LoggedValues
    ) -> InterchangeTrainingLog {
        guard days.indices.contains(dayIndex),
              let exercises = days[dayIndex].exercises, exercises.indices.contains(exerciseIndex),
              exercises[exerciseIndex].sets.indices.contains(setIndex) else { return self }
        var copy = self
        var checked = values
        checked.uncertain = nil
        copy.days[dayIndex].exercises?[exerciseIndex].sets[setIndex] = checked
        return copy
    }
}

/// A training log that passed `InterchangeTrainingLogValidator`, with the rows the preview shows.
/// The only input `InterchangeTrainingLogImporter.apply` accepts — which checks everything again
/// against the store before it writes.
nonisolated public struct InterchangeValidatedTrainingLog: Equatable, Sendable {
    nonisolated public struct Day: Equatable, Sendable {
        /// Position in `log.days`, for the preview's corrections.
        public var index: Int
        public var dayId: UUID
        public var plannedDate: Date
        /// The date the day gets: the planned one unless the log names another.
        public var date: Date
        public var isSkipped: Bool
        /// The text appended to the day's note, nil when none.
        public var note: String?
        public var exercises: [Exercise]

        public var movesDate: Bool { plannedDate != date }
    }

    nonisolated public struct Exercise: Equatable, Sendable {
        /// Position in the day's `exercises`.
        public var index: Int
        public var exerciseId: UUID
        public var name: String
        public var target: SetTarget
        public var load: SetLoad
        /// Not planned on the day: imported as an extra exercise.
        public var isExtra: Bool
        /// What the athlete wrote about the exercise; appended to the slot's note. Nil when none.
        public var note: String?
        public var sets: [InterchangeTrainingLog.LoggedValues]
    }

    public let log: InterchangeTrainingLog
    public let blockName: String
    public let weekName: String
    /// In the order of their dates.
    public let days: [Day]
    public let warnings: [InterchangePlanIssue]

    /// Sets with at least one uncertain field.
    public var uncertainSetCount: Int {
        days.flatMap(\.exercises).flatMap(\.sets).filter(\.isUncertain).count
    }

    public var setCount: Int { days.flatMap(\.exercises).map(\.sets.count).reduce(0, +) }
}

nonisolated public enum InterchangeTrainingLogValidation: Equatable, Sendable {
    case valid(InterchangeValidatedTrainingLog)
    case invalid(errors: [InterchangePlanIssue], warnings: [InterchangePlanIssue])

    public var errors: [InterchangePlanIssue] {
        if case .invalid(let errors, _) = self { return errors }
        return []
    }

    public var validatedLog: InterchangeValidatedTrainingLog? {
        if case .valid(let log) = self { return log }
        return nil
    }
}

/// Strict, pure check of a training log (issue #589) against the phone's blocks and library.
/// Every finding is collected; any error rejects the whole log.
///
/// The rules: the block and week exist (and the sheet code, when given, names them); every day
/// belongs to the week, is a strength day, is still planned, wasn't started and has nothing
/// logged; its date (planned or given) isn't after today; a trained day has exercises with sets,
/// a skipped day none; every exercise is in the library; every set carries what its exercise
/// measures, as for a history file.
nonisolated public enum InterchangeTrainingLogValidator {
    /// Issue #919: how far a sheet's training date may lie from the day's planned date, either way
    /// (Thomas's decision: four weeks).
    public static let maxDaysFromPlannedDate = 28

    public static func validate(
        data: Data, state: InterchangeWeekPlanState, library: InterchangePlanLibrary, now: Date,
        calendar: Calendar = .current
    ) -> InterchangeTrainingLogValidation {
        switch InterchangeTrainingLog.decode(data, calendar: calendar) {
        case .success(let log):
            return validate(log, state: state, library: library, now: now, calendar: calendar)
        case .failure(let failure):
            return .invalid(errors: [failure.issue], warnings: [])
        }
    }

    public static func validate(
        _ log: InterchangeTrainingLog, state: InterchangeWeekPlanState, library: InterchangePlanLibrary,
        now: Date, calendar: Calendar = .current
    ) -> InterchangeTrainingLogValidation {
        let days = log.days.map { ($0.exercises ?? []).map(\.sets.count) }
        if let issue = InterchangePlanLimits.oversized(days) { return .invalid(errors: [issue], warnings: []) }
        var run = LogRun(log: log, library: library, calendar: calendar, now: now)
        run.checkHeader(athlete: state.athlete)
        guard let block = state.blocks.first(where: { $0.id == log.blockId }) else {
            run.error(.weekUnknownBlock, "blockId", "No block with this id — use a block id from the context file.")
            return run.verdict(blockName: "", weekName: "")
        }
        guard let weekIndex = block.weeks.firstIndex(where: { $0.id == log.weekId }) else {
            run.error(.weekUnknownWeek, "weekId", "“\(block.name)” has no week with this id.")
            return run.verdict(blockName: block.name, weekName: "")
        }
        let week = block.weeks[weekIndex]
        if !block.isOpen {
            run.error(
                .weekBlockClosed, "blockId",
                "“\(block.name)” is closed; a sheet only fills days of an open block. Reopen it in the app first."
            )
        }
        run.checkSheetCode(profileID: state.athlete?.id, blockID: block.id, weekNumber: weekIndex + 1, week: week)
        run.checkDays(week: week)
        return run.verdict(blockName: block.name, weekName: week.name)
    }
}

// MARK: - One validation run

extension InterchangeTrainingLogValidator {
    nonisolated struct LogRun {
        let log: InterchangeTrainingLog
        let calendar: Calendar
        let today: Date
        /// The block plan's run, for its exercise resolution, set rules and issue lists.
        var base: InterchangePlanValidator.Run
        var days: [InterchangeValidatedTrainingLog.Day] = []
        var setsWithoutRPE = 0

        init(log: InterchangeTrainingLog, library: InterchangePlanLibrary, calendar: Calendar, now: Date) {
            self.log = log
            self.calendar = calendar
            today = calendar.startOfDay(for: now)
            let stand = InterchangePlan(
                format: log.format, formatVersion: log.formatVersion, createdAt: nil, createdBy: nil,
                basedOnExportAt: nil, athleteId: log.athleteId,
                block: InterchangePlan.Block(name: "", note: nil, trainingWeekdays: [], startOneRepMaxes: nil),
                newExercises: nil, rideTemplates: nil, weeks: []
            )
            base = InterchangePlanValidator.Run(plan: stand, library: library, calendar: calendar)
        }

        mutating func error(_ code: InterchangePlanIssue.Code, _ path: String, _ message: String) {
            base.error(code, path, message)
        }

        func verdict(blockName: String, weekName: String) -> InterchangeTrainingLogValidation {
            var warnings = base.warnings
            if setsWithoutRPE > 0 {
                warnings.append(.warning(
                    .historySetsWithoutRPE, path: "",
                    "\(setsWithoutRPE) sets have no RPE — they count for volume and personal bests, not for the e1RM."
                ))
            }
            let ordered = days.sorted { ($0.date, $0.index) < ($1.date, $1.index) }
            let uncertain = ordered.flatMap(\.exercises).flatMap(\.sets).filter(\.isUncertain).count
            if uncertain > 0 {
                warnings.append(.warning(
                    .logUncertainValues, path: "",
                    "\(uncertain) sets have values Claude couldn't read with confidence — check them in the preview."
                ))
            }
            guard base.errors.isEmpty else { return .invalid(errors: base.errors, warnings: warnings) }
            return .valid(InterchangeValidatedTrainingLog(
                log: log, blockName: blockName, weekName: weekName, days: ordered, warnings: warnings
            ))
        }

        // MARK: Header

        mutating func checkHeader(athlete: InterchangeAthlete?) {
            if log.format != InterchangePlan.formatIdentifier {
                error(.unknownFormat, "format", "Expected \"\(InterchangePlan.formatIdentifier)\".")
            }
            if log.formatVersion != InterchangePlan.currentFormatVersion {
                error(
                    .unsupportedVersion, "formatVersion",
                    "This app reads version \(InterchangePlan.currentFormatVersion), found \(log.formatVersion)."
                )
            }
            if log.kind != InterchangeTrainingLog.kind {
                error(.invalidSchema, "kind", "Expected \"\(InterchangeTrainingLog.kind)\".")
            }
            if let issue = athlete?.issue(forPlanAthleteID: log.athleteId) {
                base.errors.append(issue)
            }
        }

        mutating func checkSheetCode(
            profileID: UUID?, blockID: UUID, weekNumber: Int, week: InterchangeWeekPlanState.Week
        ) {
            guard let raw = log.sheetCode?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return }
            guard let code = InterchangeSheetCode.parse(raw) else {
                error(
                    .logSheetCodeMismatch, "sheetCode",
                    "“\(raw)” isn't a sheet code (like 7F3C-B10C0A-W2). Leave it out if it can't be read."
                )
                return
            }
            if !code.matches(profileID: profileID, blockID: blockID, weekNumber: weekNumber) {
                let expected = profileID.map {
                    InterchangeSheetCode(profileID: $0, blockID: blockID, weekNumber: weekNumber).text
                }
                error(
                    .logSheetCodeMismatch, "sheetCode",
                    "The sheet's code \(code.text) doesn't name this block and week"
                        + (expected.map { " (\($0))" } ?? "") + " — is it another athlete's or week's sheet?"
                )
                return
            }
            // Issue #919: the block changed after printing (a week removed before this one, or a
            // strength day added or moved in it), so "Day n" on the sheet may mean another day.
            let strengthDayIDs = week.days.filter { !$0.isCycling }.map(\.id)
            if !code.matchesDays(weekID: week.id, strengthDayIDs: strengthDayIDs) {
                error(
                    .logSheetCodeMismatch, "sheetCode",
                    "The block changed after this sheet was printed, so its week and \"Day n\" may now mean other "
                        + "days. Match each day by the date written on the sheet in week_details, and leave "
                        + "\"sheetCode\" out."
                )
            }
        }

        // MARK: Days

        mutating func checkDays(week: InterchangeWeekPlanState.Week) {
            if log.days.isEmpty {
                error(.emptyWeek, "days", "The log names no day.")
            }
            var seen = Set<UUID>()
            // The week's other strength days stay where they are; a logged day moved onto one of
            // them is a second session that day.
            let named = Set(log.days.map(\.dayId))
            var dates: [Date: String] = [:]
            for day in week.days where !named.contains(day.id) && !day.isCycling && day.status != .skipped {
                let dayLabel = InterchangePlanValidator.dayLabel(day.date, calendar: calendar)
                dates[calendar.startOfDay(for: day.date)] = InterchangePlanPath.join(week.name, dayLabel)
            }
            for (index, entry) in log.days.enumerated() {
                let fallback = "days[\(index)]"
                guard seen.insert(entry.dayId).inserted else {
                    error(.weekDuplicateDay, fallback, "This day is named twice.")
                    continue
                }
                guard let day = week.days.first(where: { $0.id == entry.dayId }) else {
                    error(.weekUnknownDay, fallback, "No day with this id in \(week.name).")
                    continue
                }
                let date = entry.date.map { WeekPlan.moved(day.date, to: $0, calendar: calendar) } ?? day.date
                let dayLabel = InterchangePlanValidator.dayLabel(date, calendar: calendar)
                let label = InterchangePlanPath.join(week.name, dayLabel)
                checkState(of: day, entry: entry, date: date, path: label)
                if let other = dates[calendar.startOfDay(for: date)] {
                    base.warning(.weekSameDayStrength, label, "\(other) is logged on the same day.")
                }
                dates[calendar.startOfDay(for: date)] = label
                let exercises = checkContent(of: entry, day: day, path: label)
                let note = entry.note?.trimmingCharacters(in: .whitespacesAndNewlines)
                days.append(InterchangeValidatedTrainingLog.Day(
                    index: index, dayId: day.id, plannedDate: day.date, date: date, isSkipped: entry.isSkipped,
                    note: (note?.isEmpty ?? true) ? nil : note, exercises: exercises
                ))
            }
        }

        private mutating func checkState(
            of day: InterchangeWeekPlanState.Day, entry: InterchangeTrainingLog.Day, date: Date, path: String
        ) {
            if day.isCycling {
                error(.logRideDay, path, "This is a ride day; a training log only fills strength days.")
            }
            if day.status != .planned || day.isStarted || day.hasLog {
                error(
                    .logDayNotOpen, path,
                    "This day already has training in the app (trained, skipped, started or with logged sets) — "
                        + "leave it out; a log never overwrites the app."
                )
            }
            if calendar.startOfDay(for: date) > today {
                error(
                    .logDayInFuture, path,
                    entry.date == nil
                        ? "The day is planned for later — give the date it was trained as \"date\"."
                        : "The date lies in the future."
                )
            }
            // Issue #919: a sheet carries no year, so a wrong one (or a misread day or month) would
            // put the training far from its day, where the app can barely move it back.
            let planned = calendar.startOfDay(for: day.date)
            let gap = calendar.dateComponents([.day], from: planned, to: calendar.startOfDay(for: date)).day ?? 0
            if date < Plausible.earliestDate || abs(gap) > InterchangeTrainingLogValidator.maxDaysFromPlannedDate {
                let plannedLabel = InterchangePlanValidator.dayLabel(day.date, calendar: calendar)
                error(
                    .logDateFarFromPlan, path,
                    "The date lies more than \(InterchangeTrainingLogValidator.maxDaysFromPlannedDate) days from "
                        + "the planned day (\(plannedLabel)) — check the year, month and day."
                )
            }
            let sameWeek = WeekPlan.weekStart(of: date, calendar: calendar)
                == WeekPlan.weekStart(of: day.date, calendar: calendar)
            if !sameWeek {
                base.warning(.logDateOutsideWeek, path, "Trained outside the planned Monday-to-Sunday week.")
            }
        }

        private mutating func checkContent(
            of entry: InterchangeTrainingLog.Day, day: InterchangeWeekPlanState.Day, path: String
        ) -> [InterchangeValidatedTrainingLog.Exercise] {
            let slots = entry.exercises ?? []
            if entry.isSkipped {
                if !slots.isEmpty {
                    error(
                        .historySkippedWithExercises, path,
                        "A skipped day has no exercises — remove them or drop \"skipped\"."
                    )
                }
                return []
            }
            if slots.isEmpty {
                error(
                    .historyDayEmpty, path,
                    "A trained day needs at least one exercise with sets — or mark it \"skipped\": true."
                )
            }
            var planned = day.exerciseIDs
            var result: [InterchangeValidatedTrainingLog.Exercise] = []
            for (index, slot) in slots.enumerated() {
                let fallback = InterchangePlanPath.join(path, "Exercise \(index + 1)")
                guard case let (_, exercise)? = base.resolve(
                    exerciseId: slot.exerciseId, newExerciseKey: nil, path: fallback
                ) else { continue }
                let slotPath = InterchangePlanPath.join(path, exercise.name)
                if slot.sets.isEmpty {
                    error(.noSets, slotPath, "The exercise has no sets.")
                }
                for (setIndex, set) in slot.sets.enumerated() {
                    let setPath = InterchangePlanPath.join(slotPath, "Set \(setIndex + 1)")
                    if !base.checkPerformedSet(set.performed, exercise: exercise, path: setPath) { setsWithoutRPE += 1 }
                }
                let plannedIndex = planned.firstIndex(of: slot.exerciseId)
                if let plannedIndex { planned.remove(at: plannedIndex) }
                let note = slot.note?.trimmingCharacters(in: .whitespacesAndNewlines)
                result.append(InterchangeValidatedTrainingLog.Exercise(
                    index: index, exerciseId: slot.exerciseId, name: exercise.name, target: exercise.target,
                    load: exercise.load, isExtra: plannedIndex == nil,
                    note: (note?.isEmpty ?? true) ? nil : note, sets: slot.sets
                ))
            }
            return result
        }
    }
}
