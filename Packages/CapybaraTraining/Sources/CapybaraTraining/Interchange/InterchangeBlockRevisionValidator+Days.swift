import Foundation

/// The rules for the days a revision names (issue #762): existing days that change or go, and
/// new days. Split from `InterchangeBlockRevisionValidator` for length.
nonisolated extension InterchangeBlockRevisionValidator.Check {
    // MARK: Days

    func initialDays(_ block: InterchangeWeekPlanState.Block) -> [InterchangeBlockRevisionValidator.FinalDay] {
        block.weeks.enumerated().flatMap { weekIndex, week in
            week.days.map { day in
                InterchangeBlockRevisionValidator.FinalDay(
                    id: day.id, week: weekIndex, date: day.date, isRide: day.isCycling, status: day.status,
                    isOpen: isChangeable(day)
                )
            }
        }
    }

    /// Checks every named day and returns what it does; `finals` follows along.
    mutating func resolveDays(
        _ block: InterchangeWeekPlanState.Block, weekNames: [String],
        finals: inout [InterchangeBlockRevisionValidator.FinalDay]
    ) -> [InterchangeBlockRevisionOperation] {
        var seen = Set<UUID>()
        var operations: [InterchangeBlockRevisionOperation] = []
        for (index, planned) in plan.days.enumerated() {
            let path = "days[\(index)]"
            if let dayId = planned.dayId {
                guard seen.insert(dayId).inserted else {
                    error(.weekDuplicateDay, path, "This day is named twice.")
                    continue
                }
                guard let found = existingDay(dayId, in: block) else {
                    error(.weekUnknownDay, path, "No day with this id in “\(block.name)”.")
                    continue
                }
                let (weekIndex, day) = found
                let dayLabel = label(weekNames[weekIndex], day.date)
                if let operation = checkExisting(
                    planned, day: day, weekIndex: weekIndex, block: block, path: dayLabel
                ) {
                    operations.append(operation)
                    apply(operation, to: &finals)
                }
            } else if let operation = checkNew(planned, block: block, weekNames: weekNames, path: path) {
                operations.append(operation)
                apply(operation, to: &finals)
            }
        }
        return operations
    }

    func existingDay(
        _ id: UUID, in block: InterchangeWeekPlanState.Block
    ) -> (Int, InterchangeWeekPlanState.Day)? {
        for (weekIndex, week) in block.weeks.enumerated() {
            if let day = week.days.first(where: { $0.id == id }) { return (weekIndex, day) }
        }
        return nil
    }

    func apply(
        _ operation: InterchangeBlockRevisionOperation, to finals: inout [InterchangeBlockRevisionValidator.FinalDay]
    ) {
        switch operation.kind {
        case .remove:
            finals.removeAll { $0.id == operation.dayId }
        case .change:
            guard let index = finals.firstIndex(where: { $0.id == operation.dayId }) else { return }
            finals[index].week = operation.weekIndex
            finals[index].date = operation.newDate
        case .add:
            finals.append(InterchangeBlockRevisionValidator.FinalDay(
                id: nil, week: operation.weekIndex, date: operation.newDate, isRide: operation.isRide,
                status: .planned, isOpen: true
            ))
        }
    }

    /// The rules for one existing day, and what it does when they hold (nil when it does nothing).
    mutating func checkExisting(
        _ planned: InterchangeBlockRevision.Day, day: InterchangeWeekPlanState.Day, weekIndex: Int,
        block: InterchangeWeekPlanState.Block, path: String
    ) -> InterchangeBlockRevisionOperation? {
        checkChangeable(planned, day: day, path: path)
        if planned.removes {
            if planned.hasContent || planned.date != nil || planned.note != nil || planned.week != nil
                || planned.startTime != nil {
                error(.revisionRemoveWithChanges, path, "A day that is removed carries no other change.")
            }
            return InterchangeBlockRevisionOperation(
                kind: .remove, dayId: day.id, isRide: day.isCycling, weekIndex: weekIndex,
                oldWeekIndex: weekIndex, oldDate: day.date, newDate: day.date, newNote: nil, content: nil
            )
        }
        guard keepsKind(planned, day: day, path: path) else { return nil }
        var targetWeek = weekIndex
        if let reference = planned.week {
            guard let resolved = self.weekIndex(reference, in: block) else {
                unknownWeek(reference, path)
                return nil
            }
            targetWeek = resolved
        }
        let newDate = planned.date.map { WeekPlan.moved(day.date, to: $0, calendar: calendar) } ?? day.date
        if newDate != day.date, calendar.startOfDay(for: newDate) < today {
            error(.weekDateInPast, path, "The new date lies in the past.")
        }
        if newDate != day.date { checkNotTooFarAhead(newDate, path: path) }
        let note = planned.note.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        // Compared trimmed, as the preview shows the old note, so a note that only differs in
        // surrounding whitespace counts as unchanged.
        let newNote = note == day.note.trimmingCharacters(in: .whitespacesAndNewlines) ? nil : note
        let newContent = checkContent(
            planned, isRide: day.isCycling, date: newDate, weekPercent: weekPercent(targetWeek, block: block),
            path: path
        )
        let operation = InterchangeBlockRevisionOperation(
            kind: .change, dayId: day.id, isRide: day.isCycling, weekIndex: targetWeek, oldWeekIndex: weekIndex,
            oldDate: day.date, newDate: newDate, newNote: newNote, content: newContent,
            oldStartMinute: day.startMinute,
            newStartMinute: startChange(planned, path: path).applied(to: day.startMinute)
        )
        guard operation.movesDate || operation.changesWeek || newNote != nil || newContent != nil
            || operation.changesStart else {
            warning(.revisionChangesNothing, path, "The day is named but nothing about it changes.")
            return nil
        }
        return operation
    }

    /// The lock rule: only an open day of today or later, not running, unchanged since the export.
    mutating func checkChangeable(
        _ planned: InterchangeBlockRevision.Day, day: InterchangeWeekPlanState.Day, path: String
    ) {
        if !day.isOpen {
            error(
                .weekDayLocked, path, "This day is already trained, skipped or started; a revision can't change it."
            )
        } else if calendar.startOfDay(for: day.date) < today {
            error(.revisionDayInPast, path, "This day lies in the past; a revision only changes today and later.")
        }
        if runningDayIDs.contains(day.id) {
            error(.revisionSessionRunning, path, "This day's session is running; finish or close it first.")
        }
        if !day.matches(checksum: planned.checksum) {
            error(
                .weekDayChanged, path,
                planned.checksum == nil
                    ? "An existing day needs its \"checksum\" from the context file."
                    : "This day changed on the phone after the export. Export again and revise the new file."
            )
        }
    }

    /// A strength day stays a strength day, a ride a ride.
    mutating func keepsKind(
        _ planned: InterchangeBlockRevision.Day, day: InterchangeWeekPlanState.Day, path: String
    ) -> Bool {
        let wantsRide = planned.cycling != nil
            || planned.sessionType == InterchangeExport.Day.cyclingSessionType
        let wantsStrength = planned.exercises != nil
            || planned.sessionType == InterchangeExport.Day.strengthSessionType
        guard (day.isCycling && wantsStrength) || (!day.isCycling && wantsRide) else { return true }
        error(
            .revisionKindChange, path,
            "A day keeps its kind (strength or ride). Remove it and add a new day of the other kind."
        )
        return false
    }

    mutating func unknownWeek(_ reference: String, _ path: String) {
        error(.revisionUnknownWeek, path, "No week \"\(reference)\" — use a week id or a key of \"newWeeks\".")
    }

    /// The rules for a new day, and the day it adds.
    mutating func checkNew(
        _ planned: InterchangeBlockRevision.Day, block: InterchangeWeekPlanState.Block, weekNames: [String],
        path: String
    ) -> InterchangeBlockRevisionOperation? {
        guard let reference = planned.week, let date = planned.date else {
            error(
                .revisionNewDayIncomplete, path,
                "A new day needs a \"week\" and a \"date\" (an existing one a \"dayId\")."
            )
            return nil
        }
        guard let weekIndex = self.weekIndex(reference, in: block) else {
            unknownWeek(reference, path)
            return nil
        }
        let newDate = calendar.startOfDay(for: date)
        let dayPath = label(weekNames[weekIndex], newDate)
        checkNewDayFields(planned, date: newDate, path: dayPath)
        let sessionType = planned.sessionType ?? (planned.cycling != nil
            ? InterchangeExport.Day.cyclingSessionType
            : InterchangeExport.Day.strengthSessionType)
        let isRide = sessionType == InterchangeExport.Day.cyclingSessionType
        guard planned.hasContent else {
            error(.revisionNewDayIncomplete, dayPath, "A new day needs its \"exercises\" or its \"cycling\" ride.")
            return nil
        }
        let note = planned.note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let day = InterchangePlan.Day(
            date: newDate, note: note, sessionType: sessionType, exercises: planned.exercises,
            cycling: planned.cycling
        )
        content.checkDay(day, weekPercent: weekPercent(weekIndex, block: block), path: dayPath)
        if isRide { checkCoachedRide(dayPath) }
        checkNotThereYet(day, weekIndex: weekIndex, block: block, path: dayPath)
        let dayContent: InterchangeBlockRevisionOperation.Content? = isRide
            ? planned.cycling.map { .ride($0) }
            : .exercises(planned.exercises ?? [])
        return InterchangeBlockRevisionOperation(
            kind: .add, dayId: nil, isRide: isRide, weekIndex: weekIndex, oldWeekIndex: nil, oldDate: nil,
            newDate: newDate, newNote: note.flatMap { $0.isEmpty ? nil : $0 }, content: dayContent,
            newStartMinute: startChange(planned, path: dayPath).applied(to: nil)
        )
    }

    /// Issue #942: what the day's `startTime` does; an invalid one is an error and changes nothing.
    mutating func startChange(_ planned: InterchangeBlockRevision.Day, path: String) -> PlannedStartTime.Change {
        if let change = PlannedStartTime.Change(field: planned.startTime) { return change }
        error(
            .invalidStartTime, InterchangePlanPath.join(path, "startTime"),
            "\"startTime\" \"\(planned.startTime ?? "")\" is no time of day — write it as HH:mm "
                + "(00:00 to 23:59), or \"\" to remove it."
        )
        return .keep
    }

    /// Issue #919: a revision that only adds days has no checksum to stop a second import of the
    /// same file, so a new day is refused when its week already holds it: an open day of the same
    /// kind on the same date with the same exercises (strength) or the same ride name, which this
    /// revision doesn't change or remove.
    mutating func checkNotThereYet(
        _ day: InterchangePlan.Day, weekIndex: Int, block: InterchangeWeekPlanState.Block, path: String
    ) {
        guard weekIndex < block.weeks.count else { return }
        let isRide = day.effectiveSessionType == InterchangeExport.Day.cyclingSessionType
        let named = Set(plan.days.compactMap(\.dayId))
        let exerciseIDs = (day.exercises ?? []).compactMap(\.exerciseId)
        let twin = block.weeks[weekIndex].days.contains { existing in
            guard existing.isOpen, !named.contains(existing.id), existing.isCycling == isRide,
                  calendar.isDate(existing.date, inSameDayAs: day.date) else { return false }
            if isRide { return existing.rideName != nil && existing.rideName == storedRideName(day.cycling) }
            return !exerciseIDs.isEmpty && existing.exerciseIDs == exerciseIDs
        }
        guard twin else { return }
        error(
            .revisionNewDayExists, path,
            "The week already has this day, with the same \(isRide ? "ride" : "exercises") — "
                + "the revision was probably imported before. Leave the day out."
        )
    }

    /// Review import 7: the name the import stores for `session` (`InterchangeRidePlan.apply`):
    /// its own name trimmed, or the library ride's when it has none.
    func storedRideName(_ session: InterchangeCyclingSession?) -> String? {
        guard let session else { return nil }
        let name = session.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.isEmpty, let id = session.templateId else { return name }
        let templates = (plan.rideTemplates ?? []) + library.customRideTemplates
        return RideLibrary.template(id: id, custom: templates)?.name ?? name
    }

    /// What only an existing day may carry, and a new day's date.
    mutating func checkNewDayFields(_ planned: InterchangeBlockRevision.Day, date: Date, path: String) {
        if planned.removes {
            error(.revisionRemoveWithChanges, path, "Only an existing day (with \"dayId\") can be removed.")
        }
        if planned.checksum != nil {
            error(
                .revisionNewDayIncomplete, path, "A \"checksum\" belongs to an existing day; add its \"dayId\"."
            )
        }
        if date < today {
            error(.weekDateInPast, path, "The new day lies in the past.")
        }
        checkNotTooFarAhead(date, path: path)
    }

    /// Issue #891: a moved or new day stays within the block plan's window, so a typo like 3026
    /// can't stretch the running block over centuries.
    mutating func checkNotTooFarAhead(_ date: Date, path: String) {
        let latest = calendar.date(byAdding: .year, value: Plausible.maxPlanYearsAhead, to: today) ?? today
        if date > latest {
            error(
                .dateOutOfRange, path,
                "A day must lie at most \(Plausible.maxPlanYearsAhead) years from today."
            )
        }
    }

    /// An existing day's new exercises or ride, checked by the block plan's rules.
    mutating func checkContent(
        _ planned: InterchangeBlockRevision.Day, isRide: Bool, date: Date, weekPercent: Int?, path: String
    ) -> InterchangeBlockRevisionOperation.Content? {
        if isRide, let session = planned.cycling {
            let day = InterchangePlan.Day(
                date: date, note: nil, sessionType: InterchangeExport.Day.cyclingSessionType, exercises: nil,
                cycling: session
            )
            content.checkDay(day, weekPercent: weekPercent, path: path)
            checkCoachedRide(path)
            return .ride(session)
        }
        if !isRide, let slots = planned.exercises {
            let day = InterchangePlan.Day(
                date: date, note: nil, sessionType: InterchangeExport.Day.strengthSessionType, exercises: slots,
                cycling: nil
            )
            content.checkDay(day, weekPercent: weekPercent, path: path)
            return .exercises(slots)
        }
        return nil
    }

    mutating func checkCoachedRide(_ path: String) {
        guard let athlete = library.athlete, athlete.isCoached else { return }
        error(
            .coachedAthleteRide, path,
            "\(athlete.name) is a coached athlete; their plans hold strength days only, no rides."
        )
    }
}
