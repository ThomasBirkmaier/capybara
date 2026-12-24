import Foundation

/// The rules for the block as the revision leaves it, and the preview's old → new (issue #762).
/// Split from `InterchangeBlockRevisionValidator` for length.
nonisolated extension InterchangeBlockRevisionValidator.Check {
    // MARK: The block afterwards

    mutating func checkFinalState(
        _ block: InterchangeWeekPlanState.Block, weekNames: [String], operations: [InterchangeBlockRevisionOperation],
        finals: [InterchangeBlockRevisionValidator.FinalDay]
    ) {
        var touched = Set(operations.map(\.weekIndex))
        touched.formUnion(operations.compactMap(\.oldWeekIndex))
        let dayCalendar = self.calendar
        let weekDates = Dictionary(grouping: finals, by: \.week)
            .mapValues { days in days.map { dayCalendar.startOfDay(for: $0.date) } }
        let dates = { (week: Int) -> [Date] in weekDates[week] ?? [] }
        for week in block.weeks.count..<weekNames.count where dates(week).isEmpty {
            error(.emptyWeek, weekNames[week], "The new week has no days.")
        }
        // Review import 2: the order and length of the weeks before the revision, so only what the
        // revision itself breaks is refused. The app may leave a week out of order on purpose (a
        // missed ride caught up with "Move to today" on the next week's first day, a sheet logged
        // days away), and a trained day can't move back, so judging the whole week afterwards locked
        // every later revision of it.
        let beforeDates = { (week: Int) -> [Date] in
            week < block.weeks.count ? block.weeks[week].days.map { dayCalendar.startOfDay(for: $0.date) } : []
        }
        let spanDays = { (days: [Date]) -> Int in
            guard let first = days.min(), let last = days.max() else { return 0 }
            return dayCalendar.dateComponents([.day], from: first, to: last).day ?? 0
        }
        // An existing week the revision empties goes, or stays with a warning (`resolveRemovedWeeks`).
        for week in touched.sorted() {
            let span = spanDays(dates(week))
            guard span > InterchangeHistoryValidator.maxWeekSpanDays,
                  span > spanDays(beforeDates(week)) else { continue }
            error(.weekTooLong, weekNames[week], "The week's days span \(span + 1) days; a week holds at most 7.")
        }
        // Weeks stay in order: each one's days come after the previous (non-empty) week's.
        var previous: (week: Int, last: Date)?
        for week in weekNames.indices {
            guard let first = dates(week).min(), let last = dates(week).max() else { continue }
            if let previous, first <= previous.last, touched.contains(week) || touched.contains(previous.week),
               !Self.overlapStood(
                   first: first, previousLast: previous.last,
                   before: (beforeDates(week).min(), beforeDates(previous.week).max())
               ) {
                error(
                    .datesNotAscending, weekNames[week],
                    "The week's days must come after those of \(weekNames[previous.week])."
                )
            }
            previous = (week, last)
        }
        checkOtherBlocks(block, weekNames: weekNames, operations: operations)
        checkSameDayStrength(weekNames: weekNames, operations: operations, finals: finals)
    }

    /// Review import 2: the two weeks already overlapped before the revision, and it doesn't make the
    /// overlap any wider: the week starts no earlier and the previous one ends no later than before.
    static func overlapStood(first: Date, previousLast: Date, before: (first: Date?, previousLast: Date?)) -> Bool {
        guard let beforeFirst = before.first, let beforeLast = before.previousLast,
              beforeFirst <= beforeLast else { return false }
        return first >= beforeFirst && previousLast <= beforeLast
    }

    /// A day the revision puts on a new date (added or moved) may not land inside another block.
    /// Review import 4: a day that stays where it is was allowed there already, and a closed block
    /// counts only up to its last trained day, as "Close block" leaves its open days behind.
    mutating func checkOtherBlocks(
        _ block: InterchangeWeekPlanState.Block, weekNames: [String], operations: [InterchangeBlockRevisionOperation]
    ) {
        let others = library.blockSpans.filter { $0.id != block.id }
        for operation in operations where operation.kind != .remove && !operation.isRide {
            guard operation.kind == .add || operation.movesDate else { continue }
            let day = calendar.startOfDay(for: operation.newDate)
            guard let other = others.first(where: { span in
                guard let last = span.heldLastDay else { return false }
                return calendar.startOfDay(for: span.firstDay) <= day && day <= calendar.startOfDay(for: last)
            }) else { continue }
            error(
                .revisionOverlapsBlock, label(weekNames[operation.weekIndex], day),
                "The day falls inside the block “\(other.name)”."
            )
        }
    }

    mutating func checkSameDayStrength(
        weekNames: [String], operations: [InterchangeBlockRevisionOperation],
        finals: [InterchangeBlockRevisionValidator.FinalDay]
    ) {
        let strength = finals.filter { !$0.isRide && $0.status != .skipped }
            .map { calendar.startOfDay(for: $0.date) }
        let counts = Dictionary(grouping: strength, by: { $0 }).mapValues(\.count)
        var warned: Set<Date> = []
        for operation in operations where operation.kind != .remove && !operation.isRide {
            let day = calendar.startOfDay(for: operation.newDate)
            guard (counts[day] ?? 0) > 1, warned.insert(day).inserted else { continue }
            warning(
                .weekSameDayStrength, label(weekNames[operation.weekIndex], day),
                "Two strength sessions land on this day."
            )
        }
    }

    /// Every planned main lift (or a variation's base) needs a 1RM the block or the 1RM history holds;
    /// a revision can't add one.
    mutating func checkOneRepMaxes(_ block: InterchangeWeekPlanState.Block) {
        for (lift, name) in content.plannedLifts {
            if case .existing(let id) = lift,
               block.pinnedOneRepMaxIDs.contains(id) || library.oneRepMaxExerciseIDs.contains(id) {
                continue
            }
            error(
                .missingOneRepMax, "days",
                "\(name) has no 1RM in the block or in the 1RM history, and a revision can't set one, so no "
                    + "weights can be suggested. Plan it in a new block with a start 1RM, or enter its 1RM in "
                    + "Progress on the phone."
            )
        }
    }

    // MARK: Preview

    /// Old → new per week and day; nil unless every touched existing day carries its content. A week
    /// that goes is marked removed (issue #855), and one whose number moves up names its old name.
    func diff(
        _ block: InterchangeWeekPlanState.Block, weekNames: [String], operations: [InterchangeBlockRevisionOperation],
        removedWeeks: Set<Int> = []
    ) -> InterchangeBlockDiff? {
        let days = Dictionary(
            block.weeks.flatMap(\.days).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
        )
        let newByKey = Dictionary(
            (plan.newExercises ?? []).map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first }
        )
        var changes: [Int: [InterchangeBlockDiff.DayChange]] = [:]
        for operation in operations {
            let old = operation.dayId.flatMap { days[$0]?.content }
            if operation.dayId != nil, old == nil { return nil }
            let change: InterchangeBlockDiff.DayChange
            switch operation.kind {
            case .remove:
                guard let old else { return nil }
                change = InterchangeBlockDiff.removed(old)
            case .add:
                change = InterchangeBlockDiff.added(newLine(
                    operation, old: nil, newByKey: newByKey,
                    weekPercent: weekPercent(operation.weekIndex, block: block)
                ))
            case .change:
                guard let old else { return nil }
                let new = newLine(
                    operation, old: old, newByKey: newByKey,
                    weekPercent: weekPercent(operation.weekIndex, block: block)
                )
                var compared = InterchangeBlockDiff.compared(old: old, new: new)
                if operation.movesDate || operation.changesWeek {
                    compared.change = .changed
                    if operation.movesDate { compared.oldDate = old.date }
                }
                change = compared
            }
            changes[operation.weekIndex, default: []].append(change)
        }
        let weeks = weekChanges(
            changes, weekNames: weekNames, existingWeekCount: block.weeks.count, removedWeeks: removedWeeks
        )
        return InterchangeBlockDiff(weeks: weeks)
    }

    /// The preview's weeks: those with changed days, those that go and those whose number moves up
    /// (issue #855), in block order.
    func weekChanges(
        _ changes: [Int: [InterchangeBlockDiff.DayChange]], weekNames: [String], existingWeekCount: Int,
        removedWeeks: Set<Int>
    ) -> [InterchangeBlockDiff.WeekChange] {
        let finalNames = InterchangeValidatedBlockRevision.renumbered(weekNames, removing: removedWeeks)
        let renamed = weekNames.indices.filter { index in
            finalNames[index].map { name in name != weekNames[index] } ?? false
        }
        let shown = Set(changes.keys).union(removedWeeks).union(renamed)
        let weeks = shown.sorted().map { index in
            var change = InterchangeBlockDiff.Change.changed
            if removedWeeks.contains(index) { change = .removed }
            if index >= existingWeekCount { change = .added }
            let name = finalNames[index] ?? weekNames[index]
            return InterchangeBlockDiff.WeekChange(
                name: name, oldName: name == weekNames[index] || index >= existingWeekCount ? nil : weekNames[index],
                change: change,
                days: changes[index] ?? []
            )
        }
        return weeks
    }

    /// The day as the revision leaves it, in the preview's terms.
    func newLine(
        _ operation: InterchangeBlockRevisionOperation, old: InterchangePlanSummary.DayLine?,
        newByKey: [String: InterchangePlan.NewExercise], weekPercent: Int?
    ) -> InterchangePlanSummary.DayLine {
        var line = old
            ?? InterchangePlanSummary.DayLine(date: operation.newDate, note: "", exercises: [], ride: nil)
        line.date = operation.newDate
        if let note = operation.newNote { line.note = note }
        line.startMinute = operation.newStartMinute
        switch operation.content {
        case .exercises(let slots):
            line.exercises = slots.map { InterchangePlanSummary.line($0, library: library, newByKey: newByKey) }
            line.ride = nil
        case .ride(let session):
            line.exercises = []
            line.ride = InterchangePlanSummary.rideLine(
                session, library: library, planTemplates: plan.rideTemplates ?? [], weekPercent: weekPercent ?? 0
            )
        case nil:
            break
        }
        return line
    }
}
