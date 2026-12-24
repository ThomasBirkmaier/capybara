import CapybaraTraining
import Foundation

/// Issue #649: what the planning guide needs and the other tools didn't give, so Claude never has
/// to read the context file itself — the athlete's profile, one week with its ids and checksums,
/// and the interval library.
extension ExchangeQueries {

    // MARK: - Profile

    /// How far back `profile` lists the rides' bests, in days (as the context's activities).
    static let rideBestDays = InterchangeCompactExport.contextActivityDays

    /// The athlete's profile for planning: power profile, the current 1RMs, the running 1RM
    /// estimates (issue #708), the personal load curves (issue #734), the categories, the
    /// open and the last closed block with their training weekdays, the typical session length and
    /// the bests of the recent rides.
    public func profile() -> JSONValue {
        let context = data.context
        let profile = context.profile
        return .compact([
            "athlete": .compact([
                "name": .string(profile.name),
                "athleteId": .string(profile.id.uuidString),
                "coached": profile.coached == true ? .bool(true) : .null
            ]),
            "unit": .string(context.unitPreference.rawValue),
            "power": powerValues(profile),
            "oneRepMaxes": oneRepMaxTable(),
            "oneRepMaxEstimates": oneRepMaxEstimateTable(),
            "staleEstimates": .text(staleHint(staleEstimates())),
            "loadCurves": loadCurveTable(),
            "loadCurvesHint": loadCurvesHint,
            "categories": .array(context.categories.map(JSONValue.string)),
            "blocks": .array(planningBlocks().map(planningBlock)),
            "sessionTiming": sessionTiming(),
            "recentRides": recentRides(),
            "source": source
        ])
    }

    private func powerValues(_ profile: InterchangeExport.Profile) -> JSONValue {
        guard profile.power != nil || profile.maxHeartRate != nil || profile.thresholdHeartRate != nil
            || profile.thresholdEstimate != nil
        else { return .null }
        // Issue #631: the dated values, newest last; the last few show the trend.
        let history: [[JSONValue]] = (profile.powerHistory ?? []).suffix(Self.powerHistoryEntries).map { entry in
            [
                dayLabel(entry.validFrom), .integer(entry.thresholdWatts), .integer(entry.mapWatts),
                .integer(entry.maxHeartRate), .integer(entry.thresholdHeartRate)
            ]
        }
        return .compact([
            "thresholdWatts": .integer(profile.power?.thresholdWatts),
            "mapWatts": .integer(profile.power?.mapWatts),
            "anaerobicWatts": .integer(profile.power?.anaerobicWatts),
            "sprintWatts": .integer(profile.power?.sprintWatts),
            "maxHeartRate": .integer(profile.maxHeartRate),
            "thresholdHeartRate": .integer(profile.thresholdHeartRate),
            "testedAt": .text(profile.power?.testedAt.map { ExchangeDates.day($0, calendar: calendar) }),
            "estimate": thresholdEstimate(profile.thresholdEstimate),
            "history": history.isEmpty ? .null : Self.table(
                columns: ["validFrom", "thresholdWatts", "mapWatts", "maxHeartRate", "thresholdHeartRate"],
                rows: history
            )
        ])
    }

    /// Issue #712: the app's running FTP estimate from the rides, for an athlete who rides no
    /// tests: the value with its range (`low`–`high`), the floor from the best 20 minutes of 90
    /// days, the estimate from the heart rate at steady power with its band (± W, 80 %) and the
    /// rides behind it, the LTHR it was read at, the aerobic power at an easy heart rate and the
    /// step the app offers the athlete; since #736 the day an estimate carried over a gap comes
    /// from and where the LTHR comes from. Null for an export written before it.
    private func thresholdEstimate(_ record: InterchangeExport.ThresholdEstimateRecord?) -> JSONValue {
        guard let record else { return .null }
        return .compact([
            "watts": .integer(record.watts),
            "low": .integer(record.low),
            "high": .integer(record.high),
            "floorWatts": .integer(record.floorWatts),
            "fromHeartRateWatts": .decimal(record.heartRateWatts),
            "bandWatts": .decimal(record.heartRateBand),
            "rides": .integer(record.rides),
            "thresholdHeartRate": .integer(record.thresholdHeartRate),
            "thresholdHeartRateAssumed": record.thresholdHeartRateAssumed == true ? .bool(true) : .null,
            "aerobicHeartRate": .integer(record.aerobicHeartRate),
            "aerobicWatts": .integer(record.aerobicWatts),
            "proposedWatts": .integer(record.proposedWatts),
            // Issue #736: an estimate carried over a gap, and where the LTHR comes from.
            "carriedFrom": .text(record.carriedFrom.map { ExchangeDates.day($0, calendar: calendar) }),
            "thresholdHeartRateSource": .text(record.thresholdHeartRateSource),
            "thresholdHeartRateRide": .text(
                record.thresholdHeartRateRide.map { ExchangeDates.day($0, calendar: calendar) }
            )
        ])
    }

    /// Issue #708: the app's running 1RM estimate of every main lift that has one, from the focus
    /// section's standing: what the athlete lifts right now going by every rated set, with its
    /// spread (± kg, 80 %), the measured days of the last six weeks behind it and the last one;
    /// since #1140 the days since that one (`ageDays`). Null for an export written before it.
    private func oneRepMaxEstimateTable() -> JSONValue {
        let ages = estimateAges()
        let rows: [[JSONValue]] = (data.context.focus?.standing ?? []).compactMap { entry in
            guard let id = entry.exerciseId, let now = entry.now, let band = entry.nowBand else { return nil }
            return [
                .string(entry.name), .string(id.uuidString), .decimal(now), .decimal(band),
                .integer(entry.nowSessions),
                .text(entry.nowDate.map { ExchangeDates.day($0, calendar: calendar) }),
                .integer(ages[id]?.ageDays)
            ]
        }
        guard !rows.isEmpty else { return .null }
        return Self.table(
            columns: ["exercise", "id", "kg", "bandKg", "sessionsIn6Weeks", "lastMeasured", "ageDays"], rows: rows
        )
    }

    /// Issue #734: the athlete's load curve of every main lift the app learned one for: whether it
    /// is in force (`personal`, from 20 measured days on), the days behind it, the slope with its
    /// spread, and what it means in plain terms: how much lighter (negative) or heavier than the
    /// general RPE chart a set with ten reps to failure comes out, and (issue #1091) the fatigue per
    /// set in force: how much less each further set of the lift carries at the same reps and RPE
    /// (0 for an export of older rules). Null for an export written before it or an athlete
    /// without rated sets.
    private func loadCurveTable() -> JSONValue {
        let rows: [[JSONValue]] = (data.context.profile.loadCurves ?? []).map { record in
            let learned = LoadCurve.Learned(
                slope: record.slope, deviation: record.deviation, measuredDays: record.measuredDays
            )
            let fatigue = record.personal
                ? LoadCurve.fatigueInForce(record.fatigue ?? LoadCurve.generalFatigue) : LoadCurve.generalFatigue
            let curve = data.curve(forExercise: record.exerciseId)
            return [
                .text(data.exerciseName(record.exerciseId)), .string(record.exerciseId.uuidString),
                .bool(record.personal), .integer(record.measuredDays), .decimal(record.slope),
                .decimal(record.deviation),
                .decimal((learned.shareAtTenRepsToFailure * 1000).rounded() / 10),
                .decimal(data.knowsSetFatigue ? (fatigue * 1000).rounded() / 10 : 0),
                .decimal(record.fatigue.map { ($0 * 1000).rounded() / 10 }),
                .decimal(record.fatigueDeviation.map { ($0 * 1000).rounded() / 10 }),
                .integer(fatigueDays(record.exerciseId)),
                .decimal(Self.rpeStepForSameWeight(curve).map { ($0 * 10).rounded() / 10 })
            ]
        }
        guard !rows.isEmpty else { return .null }
        return Self.table(columns: Self.loadCurveColumns, rows: rows)
    }

    static let loadCurveColumns = [
        "exercise", "id", "personal", "measuredDays", "slope", "slopeDeviation",
        "tenRepsToFailureVsChartPercent", "fatiguePerSetPercent", "fatigueLearnedPercent",
        "fatigueDeviationPercent", "fatigueDays", "rpeStepPerSetSameKg"
    ]

    /// `profile` › `loadCurvesHint`: how to read the table, and why the fatigue reads 0 in an
    /// export of older rules (testing round 1: Claude saw 0 % beside the guide's 2 %).
    var loadCurvesHint: JSONValue {
        guard data.context.profile.loadCurves?.isEmpty == false else { return .null }
        let rules = data.weeklySeries?.rulesVersion
        if !data.knowsSetFatigue {
            let version = rules.map(String.init) ?? "unknown"
            return .string("""
                fatiguePerSetPercent is 0: the app that wrote this export (rules \(version)) \
                plans every set as a fresh one. Once the athlete updates the app and exports again, later \
                sets at the same RPE are planned lighter (2 % per set, learned per lift).
                """)
        }
        return .string("""
            fatiguePerSetPercent: how much lighter each further set of the lift is planned at the same reps \
            and RPE (the learned value once personal, else the general 2 %); fatigueLearnedPercent and \
            fatigueDeviationPercent are what the learning says so far; fatigueDays the days rated set by \
            set with two or more hard sets of it, the only ones that teach the fatigue; rpeStepPerSetSameKg \
            how much the RPE rises per set when the weight stays (5 reps at RPE 8).
            """)
    }

    /// Days rated set by set (`ratedPerSet`) with at least two sets of the lift at RPE 7 or more.
    private func fatigueDays(_ liftId: UUID) -> Int {
        placedDays.filter { placed in
            guard placed.day.status == .completed, placed.day.ratedPerSet != false else { return false }
            let hard = (placed.day.exercises ?? []).filter { ExchangeData.performedExerciseId($0) == liftId }
                .flatMap { data.loggedSets($0) }.filter(ExchangeData.isPerformed)
                .filter { ($0.double("rpe") ?? 0) >= OneRepMax.reliableEstimateMinimumRPE }
            return hard.count >= 2
        }.count
    }

    /// The rise in RPE from one set to the next at the same weight under `curve`: the step that
    /// makes the second of two sets of 5 at RPE 8 carry the first's weight; nil without fatigue.
    static func rpeStepForSameWeight(_ curve: LoadCurve, reps: Int = 5, rpe: Double = 8) -> Double? {
        guard curve.fatigue > 0 else { return nil }
        let target = curve.fraction(reps: reps, rpe: rpe)
        var low = 0.0
        var high = 3.0
        guard curve.fraction(reps: reps, rpe: rpe + high, priorSets: 1) >= target else { return nil }
        for _ in 0..<40 {
            let middle = (low + high) / 2
            if curve.fraction(reps: reps, rpe: rpe + middle, priorSets: 1) < target {
                low = middle
            } else {
                high = middle
            }
        }
        return (low + high) / 2
    }

    /// How many entries of the power profile's history `profile` lists.
    static let powerHistoryEntries = 6

    private func oneRepMaxTable() -> JSONValue {
        let rows: [[JSONValue]] = data.exercises
            .compactMap { exercise in data.oneRepMaxes[exercise.id].map { (exercise, $0) } }
            .sorted { $0.0.name.localizedCaseInsensitiveCompare($1.0.name) == .orderedAscending }
            .map { exercise, value in
                [
                    .string(exercise.name), .string(exercise.id.uuidString), .string(exercise.kindRaw),
                    .decimal(value.kg), .text(value.source),
                    .text(value.since.map { ExchangeDates.day($0, calendar: calendar) })
                ]
            }
        return Self.table(columns: ["exercise", "id", "kind", "kg", "source", "since"], rows: rows)
    }

    /// The running and planned blocks and the last closed one, oldest first.
    func planningBlocks() -> [ExchangeData.Block] {
        let blocks = data.trainingBlocks
        let lastClosed = blocks.last { $0.status == .closed }?.id
        return blocks.filter { $0.status != .closed || $0.id == lastClosed }
    }

    private func planningBlock(_ block: ExchangeData.Block) -> JSONValue {
        guard case .object(var members) = blockSummary(block) else { return blockSummary(block) }
        members["trainingWeekdays"] = .array(block.trainingWeekdays.map { .integer($0) })
        members["weekdayNames"] = .string(block.trainingWeekdays.sorted { weekdayOrder($0) < weekdayOrder($1) }
            .map(weekdayName).joined(separator: ", "))
        for (key, value) in strengthDaysMoved(block) { members[key] = value }
        return .object(members)
    }

    /// For a block whose week plans moved its strength days off its training weekdays (testing
    /// round 2: "Fri, Sun" for a block trained on Sun, Tue and Thu), the weekdays they lie on now.
    func strengthDaysMoved(_ block: ExchangeData.Block) -> [String: JSONValue] {
        guard !trainingWeekdaysHold(block) else { return [:] }
        let actual = strengthWeekdays(block)
        return [
            "strengthDaysOn": .string(actual.sorted { weekdayOrder($0) < weekdayOrder($1) }
                .map(weekdayName).joined(separator: ", ")),
            "trainingWeekdaysNote": """
                trainingWeekdays are the weekdays the block was planned on; week plans have moved most of \
                its strength days since, to strengthDaysOn.
                """
        ]
    }

    /// The medians of the latest completed strength days: session length, time to the first set,
    /// gap between sets and performed sets per session — the basis of a time budget.
    private func sessionTiming() -> JSONValue {
        guard let timing = data.sessionTiming else { return .null }
        return .compact([
            "days": .integer(timing.days),
            "durationMinutes": .decimal(timing.durationSeconds.map { ($0 / 60).rounded() }),
            "firstSetMinutes": .decimal(timing.firstSetSeconds.map { ($0 / 6).rounded() / 10 }),
            "setGapSeconds": .decimal(timing.setGapSeconds.map { $0.rounded() }),
            "setsPerSession": .decimal(timing.setsPerSession)
        ])
    }

    /// The ridden days of the last `rideBestDays` with their bests, newest first.
    private func recentRides() -> JSONValue {
        let cutoff = now.addingTimeInterval(-TimeInterval(Self.rideBestDays) * 86_400)
        let rows: [[JSONValue]] = placedDays
            .filter { $0.day.date >= cutoff && $0.day.cycling?.result != nil }
            .reversed()
            .map { placed in
                let result = placed.day.cycling?.result
                return [
                    dayLabel(placed.day.date), .text(placed.day.cycling?.name),
                    .decimal(result.map { ($0.durationSeconds / 60).rounded() }),
                    .decimal(result?.normalizedPower?.rounded()),
                    .integer(result?.bests?.fiveSecondsWatts), .integer(result?.bests?.oneMinuteWatts),
                    .integer(result?.bests?.fiveMinutesWatts), .integer(result?.bests?.twentyMinutesWatts)
                ]
            }
        guard !rows.isEmpty else { return .null }
        return Self.table(
            columns: ["date", "name", "minutes", "normalizedPower", "best5s", "best1min", "best5min", "best20min"],
            rows: rows
        )
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    /// Calendar weekday 1 = Sunday … 7 = Saturday.
    func weekdayName(_ weekday: Int) -> String {
        let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        return names.indices.contains(weekday - 1) ? names[weekday - 1] : "?"
    }

    /// Monday first.
    private func weekdayOrder(_ weekday: Int) -> Int { (weekday + 5) % 7 }

    // MARK: - Week details

    /// One week of a block with everything a week plan or a weekly sheet needs: the block, week
    /// and day ids, each day's checksum, status and timing, the exercises in short and the ride;
    /// since #1071 the days around it, what else lies in it and what was missed before it.
    /// `week`: a week id, its 1-based number (`2` or `W2` when no week is named so) or its name;
    /// default: the week holding today, else the first with an open day, else the last.
    public func weekDetails(
        _ block: ExchangeData.Block, week argument: String?, notebook: Notebook = .missing
    ) throws(ExchangeError) -> JSONValue {
        guard !block.cycles.isEmpty else { throw ExchangeError("\(block.name) has no weeks yet.") }
        let index = try weekIndex(in: block, argument: argument)
        let cycle = block.cycles[index]
        // The export's order is the app's (`sortedDays`), which numbers the sheet's "Day n"; the
        // list itself goes by date and start (issue #1117).
        let sheetDays = Self.sheetDayNumbers(cycle)
        let placedWeek = placedDays.filter { $0.cycle.id == cycle.id }
        // Planned days an ended block left behind are listed (a week plan needs them) but not
        // counted (`countedDays`, the rule every tool shares).
        let counted = Set(countedDays.map(\.day.id))
        let loads = sessionLoads()
        let days: [JSONValue] = placedWeek.map { placed in
            dayDetails(
                placed, sheetDay: sheetDays[placed.day.id], weekPercent: cycle.rideScalePercent,
                review: counted.contains(placed.day.id)
                    ? dayReview(placed, loads: loads) : ["shownStatus": "dropped"]
            )
        }
        let sheetCode = InterchangeSheetCode(
            profileID: data.context.profile.id, blockID: block.id, weekNumber: index + 1,
            weekID: cycle.id, strengthDayIDs: cycle.days.filter { !ExchangeData.isRide($0) }.map(\.id)
        )
        var members: [String: JSONValue] = [
            "block": .string(block.name),
            "blockId": .string(block.id.uuidString),
            "blockStatus": .string(block.status.rawValue),
            "trainingWeekdays": .array(block.trainingWeekdays.map { .integer($0) }),
            "week": .string(cycle.name),
            "weekId": .string(cycle.id.uuidString),
            "weekNumber": .integer(index + 1),
            "deload": cycle.deload == true ? .bool(true) : .null,
            "rideScalePercent": .integer(cycle.rideScalePercent),
            "sheetCode": .string(sheetCode.text),
            "days": .array(days),
            "totals": weekTotals(
                placedWeek.filter { counted.contains($0.day.id) }, loads: loads,
                dropped: placedWeek.count { !counted.contains($0.day.id) && $0.block.holdsFreeRides != true }
            ),
            "otherWeeks": .array(block.cycles.enumerated().compactMap { number, other in
                guard number != index else { return nil }
                let first = other.days.map(\.date).min()
                return .array([.integer(number + 1), .string(other.name), first.map(dayLabel) ?? .null])
            }),
            "otherWeeksColumns": ["number", "name", "firstDay"],
            "source": source
        ]
        members.merge(strengthDaysMoved(block)) { current, _ in current }
        members["againstPreviousWeeks"] = againstPreviousWeeks(cycle, block: block)
        // Testing round 2: the week's sessions over a decision's limit.
        members["limitBreaches"] = limitTexts(notebook.notes, days: placedWeek.filter { counted.contains($0.day.id) })
        // Issue #1071: the days around the week, from any block, and what was missed before it.
        members.merge(weekSurroundings(cycle)) { current, _ in current }
        return .compact(members)
    }

    /// Each strength day's number on the weekly sheet, in the export's order.
    static func sheetDayNumbers(_ cycle: ExchangeData.Cycle) -> [UUID: Int] {
        var numbers: [UUID: Int] = [:]
        for day in cycle.days where !ExchangeData.isRide(day) { numbers[day.id] = numbers.count + 1 }
        return numbers
    }

    /// The week an argument names: its id, its name, its 1-based number (`2`, `W2`), a date in it
    /// (`yyyy-MM-dd`), or `current`, `next` and `previous`. Without one, or `current`, the week the
    /// app shows as the current one (`RideTabStart.cycleIndex`, review finding 34): the week whose
    /// days span today, else the last one that began.
    private func weekIndex(in block: ExchangeData.Block, argument: String?) throws(ExchangeError) -> Int {
        let trimmed = argument?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cycles = block.cycles
        let cycleDays = cycles.map { $0.days.map(\.date) }
        let current = RideTabStart.cycleIndex(cycleDays: cycleDays, on: now, calendar: calendar) ?? 0
        switch trimmed.lowercased() {
        case "", "current": return current
        case "next": return min(current + 1, cycles.count - 1)
        case "previous", "last": return max(current - 1, 0)
        default: break
        }
        if let id = UUID(uuidString: trimmed) {
            guard let index = cycles.firstIndex(where: { $0.id == id }) else {
                throw ExchangeError("\(block.name) has no week with id \(trimmed).")
            }
            return index
        }
        let named = cycles.firstIndex { $0.name.compare(trimmed, options: .caseInsensitive) == .orderedSame }
        if let named { return named }
        if let date = ExchangeDates.parseDay(trimmed, calendar: calendar) {
            // The week whose Monday-to-Sunday span holds the date; a date outside every week is
            // no week of this block.
            let index = cycleDays.firstIndex { days in
                Self.weekSpan(days, calendar: calendar)?.contains(date) == true
            }
            if let index { return index }
            throw ExchangeError("""
                \(block.name) has no week on \(trimmed). Pass another block (block) or a date in one of its weeks.
                """)
        }
        let digits = trimmed.uppercased().hasPrefix("W") ? String(trimmed.dropFirst()) : trimmed
        if let number = Int(digits), cycles.indices.contains(number - 1) { return number - 1 }
        let names = cycles.map(\.name).joined(separator: ", ")
        throw ExchangeError("""
            \(block.name) has no week "\(trimmed)". Its weeks: \(names). Pass a number, a name, a date, \
            or current, next, previous.
            """)
    }

    /// The calendar weeks a week's days fall in, Monday of the first to Sunday of the last; nil
    /// for a week without days.
    static func weekSpan(_ days: [Date], calendar: Calendar) -> Range<Date>? {
        guard let first = days.min(), let last = days.max(),
              let start = calendar.dateInterval(of: .weekOfYear, for: first)?.start,
              let end = calendar.dateInterval(of: .weekOfYear, for: last)?.end else { return nil }
        return start..<end
    }

    /// What a day of `week_details` says at a glance once its day has come: the hardest RPE (the
    /// ride's), the load, and what set it apart from its plan (`sessionFindings`).
    private func dayReview(_ placed: PlacedDay, loads: [UUID: Double]) -> [String: JSONValue] {
        let day = placed.day
        guard day.status != .planned || hasRecordedSets(day) || day.date < calendar.startOfDay(for: now) else {
            return [:]
        }
        let row = dayRow(placed, loads: loads)
        let findings = sessionFindings(placed)
        return [
            "shownStatus": day.status == .planned ? .string(isMissed(placed) ? "missed" : shownStatus(day)) : .null,
            "rpe": row.indices.contains(7) ? row[7] : .null,
            "load": row.indices.contains(9) ? row[9] : .null,
            "findings": findings.isEmpty ? .null : .array(findings.map(JSONValue.string))
        ]
    }

    /// The week in numbers: sessions planned, done, skipped, missed and still open, the planned
    /// days an ended block `dropped`, strength sets planned and done, minutes trained and the
    /// load (`training_load`, done sessions only).
    private func weekTotals(_ week: [PlacedDay], loads: [UUID: Double], dropped: Int) -> JSONValue {
        let done = week.filter { $0.day.status == .completed }
        let missed = week.filter { $0.day.status == .planned && isMissed($0) }.count
        let open = week.filter { $0.day.status == .planned && !isMissed($0) }.count
        let slots = week.filter { !ExchangeData.isRide($0.day) }.flatMap { $0.day.exercises ?? [] }
        let plannedSets = slots.reduce(0) { $0 + data.plannedSets($1).count }
        let doneSets = done.filter { !ExchangeData.isRide($0.day) }.flatMap { $0.day.exercises ?? [] }
            .reduce(0) { $0 + data.loggedSets($1).filter(ExchangeData.isPerformed).count }
        let minutes = done.reduce(0.0) { total, placed in
            total + (placed.day.cycling?.result?.durationSeconds ?? placed.day.durationSeconds ?? 0) / 60
        }
        let load = done.compactMap { loads[$0.day.id] }.reduce(0, +)
        return .compact([
            "sessions": .integer(week.filter { $0.block.holdsFreeRides != true }.count),
            "done": .integer(done.count),
            "skipped": .integer(week.filter { $0.day.status == .skipped }.count),
            "missed": .integer(missed),
            "open": .integer(open),
            "dropped": dropped > 0 ? .integer(dropped) : .null,
            "strengthSetsPlanned": .integer(plannedSets),
            "strengthSetsDone": .integer(doneSets),
            "minutesTrained": .integer(Int(minutes.rounded())),
            "load": load > 0 ? .decimal(load.rounded()) : .null
        ])
    }

    private func dayDetails(
        _ placed: PlacedDay, sheetDay: Int?, weekPercent: Int?, review: [String: JSONValue] = [:]
    ) -> JSONValue {
        let day = placed.day
        let lines = ExchangeData.isRide(day) ? [] : setLines(placed)
        let weekday = calendar.component(.weekday, from: day.date)
        // Issue #919: a row without a recorded value is one the app laid out on opening the session.
        let logged = hasRecordedSets(day)
        var members: [String: JSONValue] = [
            "dayId": .string(day.id.uuidString),
            "date": dayLabel(day.date),
            "startTime": .text(day.startTime),
            "weekday": .string(weekdayName(weekday)),
            "type": .string(day.type),
            "status": .string(day.status.rawValue),
            "checksum": .text(day.checksum),
            "sheetDay": .integer(sheetDay),
            "note": .text(day.note),
            "started": day.startedAt != nil ? .bool(true) : .null,
            "logged": logged ? .bool(true) : .null,
            "durationMinutes": .decimal(day.durationSeconds.map { ($0 / 60).rounded() }),
            "firstSetMinutes": .decimal(day.timeToFirstSetSeconds.map { ($0 / 6).rounded() / 10 }),
            "setGapSeconds": .decimal(day.averageSetGapSeconds.map { $0.rounded() }),
            "exercises": ExchangeData.isRide(day) ? .null : .array((day.exercises ?? []).enumerated().map {
                slotDetails($1, lines: lines.indices.contains($0) ? lines[$0] : [])
            }),
            "ride": day.cycling.map { rideDetails($0, on: day.date, weekPercent: weekPercent) } ?? .null
        ]
        members.merge(review) { current, _ in current }
        return .compact(members)
    }

    private func slotDetails(_ slot: ExchangeData.Slot, lines: [SetLine]) -> JSONValue {
        let logged = data.loggedSets(slot).filter { ExchangeData.isPerformed($0) }
        let substitute = slot.loggedExerciseId.flatMap { $0 == slot.exerciseId ? nil : data.exerciseName($0) }
        return .compact([
            "exercise": .text(data.exerciseName(slot.exerciseId) ?? slot.name),
            "exerciseId": .text(slot.exerciseId?.uuidString),
            "substitute": .text(substitute),
            "status": slot.status == .planned ? .null : .string(slot.status.rawValue),
            "planned": .string(Self.setSummary(data.plannedSets(slot))),
            "plannedKg": .text(Self.plannedKgSummary(lines)),
            "loggedSets": logged.isEmpty ? .null : .integer(logged.count)
        ])
    }

    /// Issue #1140: the weight the app plans for each planned row, in set order with equal
    /// neighbours grouped as `setSummary` does ("100, 2× 97.5"); nil when no row's weight is worked
    /// out from a 1RM (every row carries its own weight, or the exercise has no 1RM).
    static func plannedKgSummary(_ lines: [SetLine]) -> String? {
        let planned = lines.filter { $0.planned != nil }
        guard planned.contains(where: { $0.planned?.double("weightKg") == nil && $0.plannedKg != nil }) else {
            return nil
        }
        var groups: [(label: String, count: Int)] = []
        for line in planned {
            let text = line.plannedKg.map { plain(($0 * 10).rounded() / 10) } ?? "–"
            if let last = groups.last, last.label == text {
                groups[groups.count - 1].count += 1
            } else {
                groups.append((text, 1))
            }
        }
        return groups.map { $0.count > 1 ? "\($0.count)× \($0.label)" : $0.label }.joined(separator: ", ")
    }

    /// A ride with its target (issue #1062): a planned one resolved with the profile and its
    /// percentage (the week's of an older export added), a ridden one from its segments, and the
    /// last ride of the same workout before it.
    private func rideDetails(_ ride: InterchangeCyclingSession, on date: Date, weekPercent: Int?) -> JSONValue {
        let seconds = ride.segments.reduce(0) { $0 + $1.seconds }
        let target = rideTarget(ride, on: date, weekPercent: weekPercent)
        return .compact([
            "name": .string(ride.name),
            "templateId": .text(ride.templateId),
            "scalePercent": .integer(target.percent == 0 ? nil : target.percent),
            "plannedMinutes": seconds > 0 ? .integer(seconds / 60) : .null,
            "riddenMinutes": .decimal(ride.result.map { ($0.durationSeconds / 60).rounded() }),
            "targetW": .integer(target.watts),
            "lastRidden": target.last.map { .array([dayLabel($0.date), .integer($0.watts)]) } ?? .null,
            "changePercent": .decimal(target.changePercent.map { ($0 * 10).rounded() / 10 }),
            "jump": target.isJump ? .bool(true) : .null
        ])
    }

    /// The ride's target and the newest ride of the same workout ridden before it.
    func rideTarget(
        _ ride: InterchangeCyclingSession, on date: Date, weekPercent: Int?
    ) -> RideTargetCheck.Line {
        let library = data.planLibrary
        let before = ride.result?.startedAt ?? date
        let last = RideTargetCheck.lastRidden(data.riddenTargets.filter { $0.date < before })
        if ride.result != nil || ride.templateId == nil {
            // Ridden (the day's form taken out), or written in watts: the segments are the targets.
            // A ridden ride carries the app's comparison code; a free ride compares with nothing.
            let code = ride.result != nil
                ? (ride.origin == .free ? nil : ride.unitKey.flatMap { $0.isEmpty ? nil : $0 })
                : RideTargetCheck.line(ride, profile: nil, templates: [], last: [:]).unitCode
            let segments = ExchangeData.segmentsWithoutForm(ride, templates: data.context.rideTemplates)
            return RideTargetCheck.Line(
                name: ride.name, unitCode: code, watts: RideTargetCheck.peakWatts(segments),
                percent: ride.scalePercent, last: code.flatMap { last[$0] }
            )
        }
        return RideTargetCheck.line(
            ride, profile: library.powerProfile, templates: library.customRideTemplates,
            weekPercent: weekPercent ?? 0, last: last
        )
    }

    /// Planned sets in short, equal neighbours grouped: `3@8, 3× 5@7.5, 5@8+` (`+` = AMRAP,
    /// `45s` = a timed set, `60kg` = an absolute weight).
    public static func setSummary(_ sets: [ExchangeData.Row]) -> String {
        func label(_ set: ExchangeData.Row) -> String {
            var text = set.int("reps").map(String.init) ?? ""
            if let seconds = set.double("durationSeconds"), seconds > 0 { text = "\(Int(seconds))s" }
            if let weight = set.double("weightKg") {
                text += " " + (weight == weight.rounded() ? String(Int(weight)) : String(weight)) + "kg"
            }
            if let rpe = set.double("rpe") {
                text += "@" + (rpe == rpe.rounded() ? String(Int(rpe)) : String(rpe))
            }
            if set.flag("amrap") { text += "+" }
            return text
        }
        var groups: [(label: String, count: Int)] = []
        for set in sets {
            let text = label(set)
            if let last = groups.last, last.label == text {
                groups[groups.count - 1].count += 1
            } else {
                groups.append((text, 1))
            }
        }
        return groups.map { $0.count > 1 ? "\($0.count)× \($0.label)" : $0.label }.joined(separator: ", ")
    }

    // MARK: - Ride templates

    /// The interval library of the context file: without `id` a table (id, name, category,
    /// minutes, segments, basedOn since #856); with `id` that template in full (relative targets,
    /// as the plan uses it).
    public func rideTemplates(id: String?, category: String?) throws(ExchangeError) -> JSONValue {
        let templates = data.context.rideTemplates
        if let id, !id.isEmpty {
            guard let template = templates.first(where: { $0.id == id }) else {
                throw ExchangeError("No ride template with id \(id). Call ride_templates without id for the list.")
            }
            do {
                return try JSONValue.decode(JSONEncoder().encode(template))
            } catch {
                throw ExchangeError("Could not read the template \(id): \(error.localizedDescription)")
            }
        }
        let wanted = category?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let known = RideTemplate.Category.allCases.map(\.rawValue)
        guard wanted.isEmpty || known.contains(where: { $0.lowercased() == wanted }) else {
            throw ExchangeError("Unknown category \"\(category ?? "")\". Known: \(known.joined(separator: ", ")).")
        }
        let rows: [[JSONValue]] = templates
            .filter { wanted.isEmpty || $0.category.rawValue.lowercased() == wanted }
            .map { template in
                [
                    .string(template.id), .string(template.name), .string(template.category.rawValue),
                    .integer(template.segments.reduce(0) { $0 + $1.seconds } / 60),
                    .integer(template.segments.count),
                    .text(template.basedOn)
                ]
            }
        return .compact([
            "count": .integer(rows.count),
            "templates": Self.table(
                columns: ["id", "name", "category", "minutes", "segments", "basedOn"], rows: rows
            ),
            "hint": "Plan a ride day with cycling { templateId, scalePercent? }; pass id for one template's segments."
        ])
    }
}
