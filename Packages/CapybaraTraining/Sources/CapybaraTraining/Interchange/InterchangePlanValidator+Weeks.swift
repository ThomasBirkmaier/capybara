import Foundation

/// Weeks, days, slots and set rows: the block's shape, the date order, and the same value limits
/// the day planner (`PlanEditor`, `RPETable`) enforces.
extension InterchangePlanValidator.Run {

    nonisolated mutating func checkWeeks() {
        guard !plan.weeks.isEmpty else {
            error(.emptyBlock, "weeks", "The block has no weeks.")
            return
        }
        var previous: (day: Date, label: String)?
        // A strength day and a ride may share a date (issue #446); two of the same kind may not.
        var taken: Set<InterchangePlanDayTrack> = []
        let scheduled = TrainingWeekdaySchedule.normalized(plan.block.trainingWeekdays)
        for (weekIndex, week) in plan.weeks.enumerated() {
            let weekPath = InterchangePlanValidator.weekName(week, index: weekIndex)
            if week.days.isEmpty {
                error(.emptyWeek, weekPath, "The week has no days.")
            }
            if let percent = week.rideScalePercent, percent != 0 {
                error(
                    .weekRideScaleRetired, InterchangePlanPath.join(weekPath, "rideScalePercent"),
                    Self.weekRideScaleMessage
                )
            }
            var weekdaysInWeek: Set<Int> = []
            for day in week.days {
                let label = InterchangePlanValidator.dayLabel(day.date, calendar: calendar)
                let dayPath = InterchangePlanPath.join(weekPath, label)
                let start = calendar.startOfDay(for: day.date)
                let isNewSlot = taken.insert(InterchangePlanDayTrack(day: start, isRide: day.isRide)).inserted
                if let previous, start < previous.day {
                    error(.datesNotAscending, dayPath, "The day comes before the previous one (\(previous.label)).")
                } else if !isNewSlot {
                    let kind = day.isRide ? "rides" : "strength days"
                    error(.duplicateDate, dayPath, "Two \(kind) fall on \(label).")
                }
                previous = (start, label)
                // The weekdays schedule the strength days only; a ride keeps the date Claude gave it.
                if !day.isRide {
                    checkWeekday(of: day.date, scheduled: scheduled, seen: &weekdaysInWeek, path: dayPath)
                }
                checkDay(day, weekPercent: nil, path: dayPath)
                checkStartTime(day.startTime, path: dayPath)
            }
            checkWeekSpan(week, path: weekPath)
        }
    }

    /// Issue #1062: why a week's percentage is refused (block plans and a revision's new weeks).
    nonisolated static let weekRideScaleMessage =
        "A week no longer scales all its rides. Give each ride day its own \"scalePercent\" "
            + "(−20 to +10) and leave rides that should not rise without one."

    /// Issue #891: every day lies between 1990 and `Plausible.maxPlanYearsAhead` years from now, so
    /// a typo in a year can't stretch the block (and every curve that runs to its end) across
    /// centuries.
    nonisolated mutating func checkDateRange(now: Date) {
        let latest = calendar.date(byAdding: .year, value: Plausible.maxPlanYearsAhead, to: now) ?? now
        for (weekIndex, week) in plan.weeks.enumerated() {
            for day in week.days where day.date < Plausible.earliestDate || day.date > latest {
                let weekPath = InterchangePlanValidator.weekName(week, index: weekIndex)
                let label = InterchangePlanValidator.dayLabel(day.date, calendar: calendar)
                error(
                    .dateOutOfRange, InterchangePlanPath.join(weekPath, label),
                    "A plan day must lie between 1990 and \(Plausible.maxPlanYearsAhead) years from today."
                )
            }
        }
    }

    /// Issue #942: a day's `startTime` is absent, `""` or `HH:mm` (00:00 to 23:59). Also used by
    /// a revision's days.
    nonisolated mutating func checkStartTime(_ text: String?, path: String) {
        guard let text, !text.isEmpty, PlannedStartTime.minute(from: text) == nil else { return }
        error(
            .invalidStartTime, InterchangePlanPath.join(path, "startTime"),
            "\"startTime\" \"\(text)\" is no time of day — write it as HH:mm (00:00 to 23:59), or \"\" for none."
        )
    }

    /// A week's days lie within seven calendar days, so a cycle stays a week (review L5, as for
    /// history files).
    nonisolated private mutating func checkWeekSpan(_ week: InterchangePlan.Week, path: String) {
        let days = week.days.map { calendar.startOfDay(for: $0.date) }
        guard let first = days.min(), let last = days.max(),
              let span = calendar.dateComponents([.day], from: first, to: last).day,
              span > InterchangeHistoryValidator.maxWeekSpanDays else { return }
        error(
            .weekTooLong, path,
            "The week's days span \(span + 1) days; a week holds at most 7 consecutive days."
        )
    }

    /// Every day falls on one of `block.trainingWeekdays`, each weekday at most once per week — so
    /// the block stays consistent with the app's weekday schedule (e.g. a root-cycle reschedule).
    nonisolated private mutating func checkWeekday(
        of date: Date, scheduled: [Int], seen: inout Set<Int>, path: String
    ) {
        let weekday = calendar.component(.weekday, from: date)
        if !scheduled.contains(weekday) {
            let list = scheduled.map(String.init).joined(separator: ", ")
            error(
                .weekdayNotScheduled, path,
                "The day falls on weekday \(weekday), which isn't in \"trainingWeekdays\" [\(list)] "
                    + "(1 = Sunday … 7 = Saturday)."
            )
        }
        if seen.contains(weekday) {
            error(.duplicateWeekdayInWeek, path, "The week already has a day on weekday \(weekday).")
        }
        seen.insert(weekday)
    }

    /// One day's content: its exercises and their sets, or its ride. Also used by a revision of a
    /// running block (issue #762), so a day it writes passes exactly the block plan's rules.
    nonisolated mutating func checkDay(_ day: InterchangePlan.Day, weekPercent: Int?, path: String) {
        let sessionType = day.effectiveSessionType
        if sessionType == InterchangeExport.Day.cyclingSessionType {
            checkRide(day, weekPercent: weekPercent, path: path)
            return
        }
        guard sessionType == InterchangeExport.Day.strengthSessionType else {
            error(
                .unsupportedSessionType, path,
                "Unknown \"sessionType\" \"\(sessionType)\" — use \"strength\" or \"cycling\"."
            )
            return
        }
        if day.cycling != nil {
            error(
                .rideOnStrengthDay, path,
                "A strength day carries no \"cycling\" — set \"sessionType\": \"cycling\"."
            )
        }
        let slots = day.exercises ?? []
        if slots.isEmpty {
            warning(.emptyDay, path, "The day has no exercises.")
        }
        for (index, slot) in slots.enumerated() {
            let fallback = InterchangePlanPath.join(path, "Exercise \(index + 1)")
            guard case let (_, exercise)? = resolve(
                exerciseId: slot.exerciseId, newExerciseKey: slot.newExerciseKey, path: fallback
            ) else { continue }
            let slotPath = InterchangePlanPath.join(path, exercise.name)
            if let lift = exercise.oneRepMaxLift, exercise.plansAgainstOneRepMax,
               !plannedLifts.contains(where: { $0.0 == lift }) {
                plannedLifts.append((lift, liftName(lift) ?? exercise.name))
            }
            if slot.sets.isEmpty {
                error(.noSets, slotPath, "The exercise has no sets.")
            }
            var afterWorkSet = false
            for (setIndex, set) in slot.sets.enumerated() {
                checkSet(
                    set, exercise: exercise, afterWorkSet: afterWorkSet,
                    path: InterchangePlanPath.join(slotPath, "Set \(setIndex + 1)")
                )
                if set.rpe != 0 { afterWorkSet = true }
            }
        }
    }

    /// A ride day (issue #446): a `cycling` plan whose segments pass `InterchangeRidePlan.validate`,
    /// and no exercises. A ridden `result` isn't imported — the day starts planned.
    nonisolated private mutating func checkRide(_ day: InterchangePlan.Day, weekPercent: Int?, path: String) {
        guard let session = day.cycling else {
            error(.rideMissing, path, "A cycling day needs a \"cycling\" object with its segments.")
            return
        }
        let name = session.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let ridePath = InterchangePlanPath.join(path, name.isEmpty ? session.templateId ?? "" : name)
        if let templateId = session.templateId {
            // Issue #463: the built-in library, the athlete's own templates, or one this plan adds.
            let planTemplates = Set(
                (plan.rideTemplates ?? []).map { $0.id.trimmingCharacters(in: .whitespacesAndNewlines) }
            )
            if !library.rideTemplateIDs.contains(templateId), !planTemplates.contains(templateId) {
                error(
                    .unknownRideTemplate, ridePath,
                    "No ride template \"\(templateId)\" — use an id from the export's \"rideTemplates\" "
                        + "or add it under \"rideTemplates\"."
                )
            }
        } else if name.isEmpty {
            error(.invalidRide, path, "The ride needs a name.")
        }
        if !(day.exercises ?? []).isEmpty {
            error(
                .exercisesOnRide, ridePath, "A cycling day has no \"exercises\" — plan its segments instead."
            )
        }
        for issue in InterchangeRidePlan.validate(session) {
            error(.invalidRide, InterchangePlanPath.join(ridePath, issue.path), issue.message)
        }
        checkRideTarget(session, weekPercent: weekPercent, path: ridePath)
        if session.result != nil {
            warning(
                .rideResultIgnored, ridePath, "The ridden \"result\" is ignored — the ride is imported as planned."
            )
        }
    }

    /// Display name of a 1RM lift, existing or new.
    nonisolated private func liftName(_ lift: InterchangeExerciseReference) -> String? {
        switch lift {
        case .existing(let id): library.exercise(id: id)?.name
        case .new(let key): newExercises[key]?.name
        }
    }

    // MARK: - Set rows

    /// One row. `afterWorkSet`: a row with an RPE comes before it in its slot.
    nonisolated mutating func checkSet(
        _ set: InterchangePlan.PlannedSet, exercise: InterchangePlanValidator.ResolvedExercise,
        afterWorkSet: Bool = false, path: String
    ) {
        if set.rpe == 0 {
            checkLighterSet(set, exercise: exercise, afterWorkSet: afterWorkSet, path: path)
        } else {
            checkRPE(set.rpe, path: path)
        }
        switch exercise.target {
        case .reps:
            if let reps = set.reps {
                if !PlanEditor.repsRange.contains(reps) {
                    error(
                        .repsOutOfRange, path,
                        "reps \(reps) outside \(PlanEditor.repsRange.lowerBound)–\(PlanEditor.repsRange.upperBound)."
                    )
                }
            } else {
                error(.repsOutOfRange, path, "\"reps\" is missing.")
            }
            if set.durationSeconds != nil {
                error(.durationNotAllowed, path, "\"durationSeconds\" only applies to timed exercises.")
            }
        case .time:
            checkTimedRow(set, path: path)
        }
        checkWeight(set.weight, rpe: set.rpe, exercise: exercise, path: path)
    }

    /// A timed exercise's row: a duration, no reps, no AMRAP.
    nonisolated private mutating func checkTimedRow(_ set: InterchangePlan.PlannedSet, path: String) {
        if let reps = set.reps, reps != 0 {
            error(.repsNotAllowed, path, "A timed exercise has no reps — plan \"durationSeconds\" instead.")
        }
        if let duration = set.durationSeconds {
            if !duration.isFinite || duration <= 0 {
                error(.durationMissing, path, "\"durationSeconds\" must be greater than 0.")
            } else if duration > Plausible.maxHoldSeconds {
                error(.valueTooLarge, path, "\"durationSeconds\" is at most \(Int(Plausible.maxHoldSeconds)).")
            }
        } else {
            error(.durationMissing, path, "A timed exercise needs \"durationSeconds\".")
        }
        if set.isAMRAP == true {
            error(.amrapOnTime, path, "AMRAP only applies to reps, not to a timed exercise.")
        }
    }

    /// A row without RPE (issue #1117): a lighter set the app doesn't count among the sets
    /// before. Not an AMRAP; for a main lift or variation a ramp-up before the work sets, so it
    /// comes before every row with an RPE and carries its weight in kg (there is no RPE to derive
    /// one from).
    nonisolated private mutating func checkLighterSet(
        _ set: InterchangePlan.PlannedSet, exercise: InterchangePlanValidator.ResolvedExercise,
        afterWorkSet: Bool, path: String
    ) {
        if set.isAMRAP == true {
            error(.rpeOutOfRange, path, "An AMRAP set needs an \"rpe\".")
        }
        guard exercise.plansAgainstOneRepMax else { return }
        if afterWorkSet {
            error(
                .rpeOutOfRange, path,
                "A main-lift set without \"rpe\" is a lighter set before the work sets: "
                    + "put it before them or give it an RPE."
            )
        }
        if (set.weight ?? 0) <= 0 {
            error(.weightMissing, path, "A main-lift set without \"rpe\" needs its \"weight\" in kg.")
        }
    }

    nonisolated private mutating func checkRPE(_ rpe: Double, path: String) {
        let range = RPETable.minRPE...RPETable.maxRPE
        let steps = rpe / PlanEditor.rpeStep
        guard rpe.isFinite, range.contains(rpe), abs(steps - steps.rounded()) < 0.000_001 else {
            error(
                .rpeOutOfRange, path,
                "RPE \(rpe) outside \(RPETable.minRPE)–\(RPETable.maxRPE) in steps of \(PlanEditor.rpeStep)."
            )
            return
        }
    }

    nonisolated private mutating func checkWeight(
        _ weight: Double?, rpe: Double, exercise: InterchangePlanValidator.ResolvedExercise, path: String
    ) {
        if let weight, !weight.isFinite || weight < 0 {
            error(.weightNegative, path, "The weight must be 0 kg or more.")
            return
        }
        if let weight, weight > Plausible.maxKilograms {
            error(.valueTooLarge, path, "The weight is at most \(Int(Plausible.maxKilograms)) kg.")
            return
        }
        if exercise.plansAgainstOneRepMax {
            // A row without RPE carries its kg (`checkLighterSet`).
            if weight != nil, rpe != 0 {
                error(
                    .weightNotAllowed, path,
                    "Main lifts and variations plan reps + RPE against the block 1RM — remove \"weight\"."
                )
            }
            return
        }
        switch exercise.load {
        case .loaded:
            if weight == nil {
                error(.weightMissing, path, "A loaded exercise needs a planned \"weight\" in kg.")
            }
        case .bodyweightPlus:
            break // optional added weight, 0 = bodyweight only
        case .bodyweight:
            if let weight, weight != 0 {
                error(.weightNotAllowed, path, "A bodyweight exercise carries no weight — remove \"weight\".")
            }
        }
    }
}

/// One calendar day on one track — strength or ride (issue #446).
nonisolated private struct InterchangePlanDayTrack: Hashable {
    let day: Date
    let isRide: Bool
}
