import CapybaraTraining
import Foundation

/// Issue #649: what the planning guide needs and the other tools didn't give, so Claude never has
/// to read the context file itself — the athlete's profile, one week with its ids and checksums,
/// and the interval library.
extension ExchangeQueries {

    // MARK: - Profile

    /// How many of the latest completed strength days the session timing is taken from.
    static let timingDays = 12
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
            "loadCurves": loadCurveTable(),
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
    /// spread (± kg, 80 %), the measured days of the last six weeks behind it and the last one.
    /// Null for an export written before it.
    private func oneRepMaxEstimateTable() -> JSONValue {
        let rows: [[JSONValue]] = (data.context.focus?.standing ?? []).compactMap { entry in
            guard let id = entry.exerciseId, let now = entry.now, let band = entry.nowBand else { return nil }
            return [
                .string(entry.name), .string(id.uuidString), .decimal(now), .decimal(band),
                .integer(entry.nowSessions),
                .text(entry.nowDate.map { ExchangeDates.day($0, calendar: calendar) })
            ]
        }
        guard !rows.isEmpty else { return .null }
        return Self.table(
            columns: ["exercise", "id", "kg", "bandKg", "sessionsIn6Weeks", "lastMeasured"], rows: rows
        )
    }

    /// Issue #734: the athlete's load curve of every main lift the app learned one for: whether it
    /// is in force (`personal`, from 20 measured days on), the days behind it, the slope with its
    /// spread, and what it means in plain terms: how much lighter (negative) or heavier than the
    /// general RPE chart a set with ten reps to failure comes out. Null for an export written
    /// before it or an athlete without rated sets.
    private func loadCurveTable() -> JSONValue {
        let rows: [[JSONValue]] = (data.context.profile.loadCurves ?? []).map { record in
            let learned = LoadCurve.Learned(
                slope: record.slope, deviation: record.deviation, measuredDays: record.measuredDays
            )
            return [
                .text(data.exerciseName(record.exerciseId)), .string(record.exerciseId.uuidString),
                .bool(record.personal), .integer(record.measuredDays), .decimal(record.slope),
                .decimal(record.deviation),
                .decimal((learned.shareAtTenRepsToFailure * 1000).rounded() / 10)
            ]
        }
        guard !rows.isEmpty else { return .null }
        return Self.table(
            columns: [
                "exercise", "id", "personal", "measuredDays", "slope", "slopeDeviation",
                "tenRepsToFailureVsChartPercent"
            ],
            rows: rows
        )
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
        return .object(members)
    }

    /// The medians of the latest completed strength days: session length, time to the first set,
    /// gap between sets and performed sets per session — the basis of a time budget.
    private func sessionTiming() -> JSONValue {
        let days = placedDays
            .map(\.day)
            .filter { $0.status == .completed && !ExchangeData.isRide($0) && $0.durationSeconds != nil }
            .suffix(Self.timingDays)
        guard !days.isEmpty else { return .null }
        let sets = days.map { day in
            Double((day.exercises ?? []).flatMap { data.loggedSets($0) }.filter { ExchangeData.isPerformed($0) }.count)
        }
        return .compact([
            "days": .integer(days.count),
            "durationMinutes": .decimal(Self.median(days.compactMap(\.durationSeconds)).map { ($0 / 60).rounded() }),
            "firstSetMinutes": .decimal(
                Self.median(days.compactMap(\.timeToFirstSetSeconds)).map { ($0 / 6).rounded() / 10 }
            ),
            "setGapSeconds": .decimal(Self.median(days.compactMap(\.averageSetGapSeconds)).map { $0.rounded() }),
            "setsPerSession": .decimal(Self.median(sets))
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
    /// and day ids, each day's checksum, status and timing, the exercises in short and the ride.
    /// `week`: a week id, its 1-based number (`2` or `W2` when no week is named so) or its name;
    /// default: the week holding today, else the first with an open day, else the last.
    public func weekDetails(_ block: ExchangeData.Block, week argument: String?) throws(ExchangeError) -> JSONValue {
        guard !block.cycles.isEmpty else { throw ExchangeError("\(block.name) has no weeks yet.") }
        let index = try weekIndex(in: block, argument: argument)
        let cycle = block.cycles[index]
        // The export's order is the app's (`sortedDays`), which numbers the sheet's "Day n".
        var strengthDay = 0
        let days: [JSONValue] = cycle.days.map { day in
            var sheetDay: Int?
            if !ExchangeData.isRide(day) {
                strengthDay += 1
                sheetDay = strengthDay
            }
            return dayDetails(day, sheetDay: sheetDay)
        }
        let sheetCode = InterchangeSheetCode(
            profileID: data.context.profile.id, blockID: block.id, weekNumber: index + 1,
            weekID: cycle.id, strengthDayIDs: cycle.days.filter { !ExchangeData.isRide($0) }.map(\.id)
        )
        return .compact([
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
            "otherWeeks": .array(block.cycles.enumerated().compactMap { number, other in
                guard number != index else { return nil }
                let first = other.days.map(\.date).min()
                return .array([.integer(number + 1), .string(other.name), first.map(dayLabel) ?? .null])
            }),
            "otherWeeksColumns": ["number", "name", "firstDay"],
            "source": source
        ])
    }

    private func weekIndex(in block: ExchangeData.Block, argument: String?) throws(ExchangeError) -> Int {
        let trimmed = argument?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cycles = block.cycles
        if trimmed.isEmpty {
            // Weeks run Monday to Sunday in the app, whatever the Mac's locale says.
            let weeks = calendar.mondayFirst
            let today = weeks.startOfDay(for: now)
            if let current = cycles.firstIndex(where: { cycle in
                let dates = cycle.days.map { weeks.startOfDay(for: $0.date) }
                guard let first = dates.min(), let last = dates.max() else { return false }
                let monday = weeks.dateInterval(of: .weekOfYear, for: first)?.start ?? first
                let nextMonday = weeks.dateInterval(of: .weekOfYear, for: last)?.end ?? last
                return today >= monday && today < nextMonday
            }) { return current }
            if let open = cycles.firstIndex(where: { $0.days.contains { $0.status == .planned } }) { return open }
            return cycles.count - 1
        }
        if let id = UUID(uuidString: trimmed) {
            guard let index = cycles.firstIndex(where: { $0.id == id }) else {
                throw ExchangeError("\(block.name) has no week with id \(trimmed).")
            }
            return index
        }
        let named = cycles.firstIndex { $0.name.compare(trimmed, options: .caseInsensitive) == .orderedSame }
        if let named { return named }
        let digits = trimmed.uppercased().hasPrefix("W") ? String(trimmed.dropFirst()) : trimmed
        if let number = Int(digits), cycles.indices.contains(number - 1) { return number - 1 }
        let names = cycles.map(\.name).joined(separator: ", ")
        throw ExchangeError("\(block.name) has no week \"\(trimmed)\". Its weeks: \(names).")
    }

    private func dayDetails(_ day: ExchangeData.Day, sheetDay: Int?) -> JSONValue {
        let weekday = calendar.component(.weekday, from: day.date)
        // Issue #919: a row without a recorded value is one the app laid out on opening the session.
        let logged = (day.exercises ?? []).contains { slot in
            data.loggedSets(slot).contains { ExchangeData.holdsRecordedValue($0) }
        } || day.cycling?.result != nil
        return .compact([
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
            "exercises": ExchangeData.isRide(day) ? .null : .array((day.exercises ?? []).map(slotDetails)),
            "ride": day.cycling.map(rideDetails) ?? .null
        ])
    }

    private func slotDetails(_ slot: ExchangeData.Slot) -> JSONValue {
        let logged = data.loggedSets(slot).filter { ExchangeData.isPerformed($0) }
        let substitute = slot.loggedExerciseId.flatMap { $0 == slot.exerciseId ? nil : data.exerciseName($0) }
        return .compact([
            "exercise": .text(data.exerciseName(slot.exerciseId) ?? slot.name),
            "exerciseId": .text(slot.exerciseId?.uuidString),
            "substitute": .text(substitute),
            "status": slot.status == .planned ? .null : .string(slot.status.rawValue),
            "planned": .string(Self.setSummary(data.plannedSets(slot))),
            "loggedSets": logged.isEmpty ? .null : .integer(logged.count)
        ])
    }

    private func rideDetails(_ ride: InterchangeCyclingSession) -> JSONValue {
        let seconds = ride.segments.reduce(0) { $0 + $1.seconds }
        return .compact([
            "name": .string(ride.name),
            "templateId": .text(ride.templateId),
            "scalePercent": .integer(ride.scalePercent),
            "plannedMinutes": seconds > 0 ? .integer(seconds / 60) : .null,
            "riddenMinutes": .decimal(ride.result.map { ($0.durationSeconds / 60).rounded() })
        ])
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
