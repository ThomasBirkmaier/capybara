import CapybaraTraining
import Foundation

/// Issue #1072: `session_review`, one session against its plan, computed here so Claude reads the
/// comparison instead of working it out from several tools. Issue #1117 made it the one call for
/// "how was today's session": per exercise the sets planned and done and the RPE against the plan,
/// every set with its planned and lifted weight, the estimate before and after the day, the last
/// time and the day-form answer; for a ride the time in target, the athlete's own turn-down, the
/// heart-rate brake and the target against the last time; around it the sessions before and after
/// (imports too), the journal and the complaints of the notebook, and notes on what the data can't
/// say.
extension ExchangeQueries {
    static let sessionExerciseColumns = [
        "exercise", "plannedExercise", "planned", "done", "plannedSets", "doneSets", "firstSetRpePlan",
        "firstSetRpe", "firstSetRpeDelta", "lastSetRpeDelta", "bestE1rmKg", "estimateBeforeKg", "estimateKg",
        "estimateBandKg", "record", "dailyForm", "lastTime", "note"
    ]

    static let sessionSetColumns = [
        "exercise", "set", "plannedReps", "plannedRpe", "plannedKg", "reps", "kg", "rpe", "rpeDelta", "kgDelta",
        "setsBefore", "e1rmKg", "measuredKg", "restSeconds"
    ]

    /// `day`: a day id or a `yyyy-MM-dd` date; without it the newest trained or skipped day up to
    /// now. `notebook` gives the journal around the day and the open complaints.
    public func sessionReview(day argument: String?, notebook: Notebook = .missing) throws(ExchangeError) -> JSONValue {
        let placed = try reviewedDay(argument)
        let day = placed.day
        var members: [String: JSONValue] = [
            "dayId": .string(day.id.uuidString),
            "date": dayLabel(day.date),
            "weekday": .string(weekdayName(calendar.component(.weekday, from: day.date))),
            "started": (day.cycling?.result?.startedAt ?? day.startedAt).map { .string(clockLabel($0)) } ?? .null,
            "plannedStart": .text(day.startTime),
            "block": .string(placed.block.name),
            "week": .string(placed.cycle.name),
            "type": .string(day.type),
            "status": .string(shownStatus(day)),
            "note": .text(day.note),
            "findings": .array((sessionFindings(placed) + limitBreaches(notebook.notes, days: [placed]).map(\.text))
                .map(JSONValue.string)),
            "hint": .string(Self.sessionHint(knowsSetFatigue: data.knowsSetFatigue)),
            "source": source
        ]
        for (key, value) in sessionSurroundings(placed) { members[key] = value }
        for (key, value) in notebookAround(placed, notebook: notebook) { members[key] = value }
        let notes = dataNotes(day)
        members["dataNotes"] = notes.isEmpty ? .null : .array(notes.map(JSONValue.string))
        if ExchangeData.isRide(day) {
            members["ride"] = day.cycling.map { rideReview($0, placed: placed) } ?? .null
        } else {
            members["strength"] = strengthReview(placed)
        }
        return .compact(members)
    }

    /// How to read the review; the planned kg as this export's rules wrote them (testing round 2).
    static func sessionHint(knowsSetFatigue: Bool) -> String {
        let later = knowsSetFatigue ? "later sets lighter at the same RPE" : "every set at the same kg for the same RPE"
        return """
            Numbers only; read them, don't recompute them. sets: plannedKg is what the app suggested before \
            the day form (block 1RM × the load curve, \(later)), rpeDelta the \
            logged minus the planned RPE; e1rmKg reads the set as a fresh one as the app shows it, \
            measuredKg with the sets before it as the running estimate does. before/after: rpe is a ride's \
            RPE after it and a strength day's hardest set (as planned until it is trained). ride: \
            intervalsInTarget counts the intervals with at least 90 % of their seconds in the target band, \
            as the app does. Tell the athlete what stands \
            out, ask about what the numbers can't show (how it felt, why it differed, sleep and stress), \
            and note the answer in the journal with this dayId.
            """
    }

    private func reviewedDay(_ argument: String?) throws(ExchangeError) -> PlacedDay {
        let trimmed = argument?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let days = placedDays.filter { $0.block.holdsFreeRides != true || $0.day.status != .planned }
        if trimmed.isEmpty {
            // The newest session that began, by its start (review finding 33).
            guard let newest = days.last(where: { placed in
                (placed.day.status != .planned || hasRecordedSets(placed.day)) && startTime(placed.day) <= now
            }) else {
                throw ExchangeError("The export holds no trained or skipped session yet.")
            }
            return newest
        }
        if let id = UUID(uuidString: trimmed) {
            guard let found = days.first(where: { $0.day.id == id }) else {
                throw ExchangeError("No day with id \(trimmed). week_details lists the day ids.")
            }
            return found
        }
        guard let date = ExchangeDates.parseDay(trimmed, calendar: calendar) else {
            throw ExchangeError("\"day\" must be a day id or a date (yyyy-MM-dd).")
        }
        let onDate = days.filter { calendar.isDate($0.day.date, inSameDayAs: date) }
        // On a day with two sessions the last trained one; `sameDay` names the other with its id.
        guard let found = onDate.last(where: { $0.day.status != .planned }) ?? onDate.first else {
            throw ExchangeError("No session on \(trimmed).")
        }
        return found
    }

    // MARK: - Strength

    private func strengthReview(_ placed: PlacedDay) -> JSONValue {
        let day = placed.day
        let states = allEstimateStates()
        let lines = setLines(placed)
        var exerciseRows: [[JSONValue]] = []
        var setRows: [[JSONValue]] = []
        for (slot, slotLines) in zip(day.exercises ?? [], lines) {
            let exerciseId = ExchangeData.performedExerciseId(slot)
            let name = data.exerciseName(exerciseId) ?? slot.name ?? "Exercise"
            exerciseRows.append(exerciseRow(slot, name: name, lines: slotLines, placed: placed, states: states))
            setRows += slotLines.compactMap { setRow($0, name: name) }
        }
        let usual = placedDays.map(\.day)
            .filter { $0.status == .completed && !ExchangeData.isRide($0) && $0.id != day.id && $0.date < day.date }
            .compactMap(\.durationSeconds)
            .suffix(ExchangeData.timingDays)
        return .compact([
            "durationMinutes": .decimal(day.durationSeconds.map { ($0 / 60).rounded() }),
            "usualMinutes": .decimal(Self.median(Array(usual)).map { ($0 / 60).rounded() }),
            "firstSetMinutes": .decimal(day.timeToFirstSetSeconds.map { ($0 / 6).rounded() / 10 }),
            "exercises": Self.table(columns: Self.sessionExerciseColumns, rows: exerciseRows),
            "sets": setRows.isEmpty ? .null : Self.table(columns: Self.sessionSetColumns, rows: setRows)
        ])
    }

    private func exerciseRow(
        _ slot: ExchangeData.Slot, name: String, lines: [SetLine], placed: PlacedDay,
        states: [UUID: [OneRepMaxEstimate.State]]
    ) -> [JSONValue] {
        let exerciseId = ExchangeData.performedExerciseId(slot)
        let planned = data.plannedSets(slot)
        let done = data.loggedSets(slot).filter { ExchangeData.isPerformed($0) }
        let first = Self.firstWorkSet(planned: planned, done: done)
        let deltas = Self.rpeDeltas(planned: planned, done: done)
        let best = done.compactMap { data.reliableEstimate($0, exerciseId: exerciseId) }.max()
        let dayStart = calendar.startOfDay(for: placed.day.date)
        let lift = exerciseId.flatMap { states[$0] } ?? []
        let before = estimate(lift, asOf: dayStart.addingTimeInterval(-1))
        let after = placed.day.status == .completed
            ? lift.last(where: { $0.date == dayStart }).map(Self.point) : nil
        let earlierBest = exerciseId.flatMap { bestBefore($0, day: placed.day) }
        let swapped = slot.loggedExerciseId != nil && slot.loggedExerciseId != slot.exerciseId
        return [
            .text(name),
            swapped ? .text(data.exerciseName(slot.exerciseId)) : .null,
            .string(Self.setSummary(planned)),
            .string(done.isEmpty && (slot.status == .skipped || placed.day.status != .planned)
                ? "left out" : Self.setSummary(done)),
            .integer(planned.count),
            .integer(done.count),
            .decimal(first.flatMap { Self.plannedRow(for: $0, in: planned)?.double("rpe") }),
            .decimal(first?.double("rpe")),
            .decimal(Self.firstSetRPEDelta(planned: planned, done: done)),
            .decimal(deltas.count > 1 ? deltas.last : nil),
            Self.tenth(best),
            Self.tenth(before?.kg),
            Self.tenth(after?.kg ?? before?.kg),
            Self.tenth(after?.band ?? before?.band),
            Self.isRecord(best, over: earlierBest) ? .integer(1) : .null,
            .text(slot.dailyForm),
            exerciseId.flatMap { lastTime($0, before: placed.day) } ?? .null,
            .text(slot.note)
        ]
    }

    private func setRow(_ line: SetLine, name: String) -> [JSONValue]? {
        guard line.planned != nil || line.logged.map(ExchangeData.isPerformed) == true else { return nil }
        let logged = line.logged.flatMap { ExchangeData.isPerformed($0) ? $0 : nil }
        let plannedRPE = line.planned?.double("rpe").flatMap { $0 > 0 ? $0 : nil }
        let rpe = logged?.double("rpe")
        let kg = logged?.double("weightKg").flatMap { $0 > 0 ? $0 : nil }
        return [
            .text(name),
            .integer(line.row + 1),
            .integer(line.planned?.int("reps")),
            .decimal(plannedRPE),
            Self.tenth(line.plannedKg),
            .integer(logged?.int("reps")),
            .decimal(kg),
            .decimal(rpe),
            .decimal(rpe.flatMap { value in plannedRPE.map { value - $0 } }),
            Self.tenth(kg.flatMap { value in line.plannedKg.map { value - $0 } }),
            .integer(line.priorSets > 0 ? line.priorSets : nil),
            Self.tenth(logged.flatMap { data.reliableEstimate($0, exerciseId: line.exerciseId) }),
            Self.tenth(logged.flatMap {
                data.reliableEstimate($0, exerciseId: line.exerciseId, priorSets: line.priorSets)
            }),
            .integer(line.restSeconds.map { Int($0.rounded()) })
        ]
    }

    /// Whether the day's best e1RM beats every earlier one (by more than rounding).
    static func isRecord(_ best: Double?, over earlier: Double?) -> Bool {
        guard let best, let earlier else { return false }
        return best > earlier + 0.05
    }

    /// The best fresh e1RM of `exerciseId` on the completed days before `day`; nil without one.
    private func bestBefore(_ exerciseId: UUID, day: ExchangeData.Day) -> Double? {
        placedDays.filter { $0.day.status == .completed && $0.day.date < day.date }
            .flatMap { ($0.day.exercises ?? []).filter { ExchangeData.performedExerciseId($0) == exerciseId } }
            .flatMap { data.loggedSets($0) }
            .compactMap { data.reliableEstimate($0, exerciseId: exerciseId) }
            .max()
    }

    /// The last completed day before `day` that performed `exerciseId`: its date and what was done.
    private func lastTime(_ exerciseId: UUID, before day: ExchangeData.Day) -> JSONValue? {
        for placed in placedDays.reversed() where placed.day.status == .completed && placed.day.date < day.date {
            let slots = (placed.day.exercises ?? []).filter { ExchangeData.performedExerciseId($0) == exerciseId }
            let done = slots.flatMap { data.loggedSets($0) }.filter(ExchangeData.isPerformed)
            guard !done.isEmpty else { continue }
            return .string(ExchangeDates.day(placed.day.date, calendar: calendar) + ": " + Self.setSummary(done))
        }
        return nil
    }

    // MARK: - Ride

    private func rideReview(_ ride: InterchangeCyclingSession, placed: PlacedDay) -> JSONValue {
        let plannedSeconds = ride.segments.reduce(0) { $0 + $1.seconds }
        guard let result = ride.result, let digest = InterchangeRideDigest(ride) else {
            return .compact([
                "name": .string(ride.name),
                "plannedMinutes": plannedSeconds > 0 ? .integer(plannedSeconds / 60) : .null
            ])
        }
        let target = Self.meanTarget(digest)
        let last = lastRide(like: ride, before: placed.day)
        return .compact([
            "name": .string(ride.name),
            "plannedMinutes": plannedSeconds > 0 ? .integer(plannedSeconds / 60) : .null,
            "riddenMinutes": .decimal((result.durationSeconds / 60).rounded()),
            "inTarget%": Self.percent(digest.inTarget),
            "intervalsInTarget": digest.intervalCount > 0
                ? .string("\(digest.intervalsInTarget)/\(digest.intervalCount)") : .null,
            "targetW": Self.whole(target),
            "workPowerW": Self.whole(result.work?.power),
            "lastTime": last.map { other -> JSONValue in
                .compact([
                    "date": dayLabel(other.day.date),
                    "targetW": Self.whole(other.digest.flatMap(Self.meanTarget)),
                    "effortsByHand": .text(other.digest.flatMap(Self.effortsByHand)),
                    "rpe": .decimal(other.day.cycling?.result?.rpe)
                ])
            } ?? .null,
            "turnedDownPercent": .integer(result.scaling.map(\.overallPercent).flatMap { $0 < 0 ? $0 : nil }),
            "brakeW": .integer(digest.brakeWatts < 0 ? digest.brakeWatts : nil),
            "effortsByHand": .text(Self.effortsByHand(digest)),
            "skippedSegments": .integer(digest.skippedSegments > 0 ? digest.skippedSegments : nil),
            "normalizedPowerW": Self.whole(result.normalizedPower),
            "avgHeartRate": Self.whole(result.avgHeartRate),
            "decouplingPercent": .decimal(result.decouplingPercent),
            "load": Self.tenth(sessionLoads()[placed.day.id]),
            "strengthBefore": .text(strengthBefore(start: result.startedAt)),
            "rpe": .decimal(result.rpe),
            "note": .text(result.note)
        ])
    }

    /// The seconds-weighted mean target of a ride's ridden work intervals.
    static func meanTarget(_ digest: InterchangeRideDigest) -> Double? {
        let ridden = digest.intervals.filter { $0.isDone && ($0.targetWatts ?? 0) > 0 }
        let seconds = ridden.reduce(0) { $0 + $1.seconds }
        guard seconds > 0 else { return nil }
        return ridden.reduce(0.0) { $0 + Double(($1.targetWatts ?? 0) * $1.seconds) } / Double(seconds)
    }

    /// The last ridden session of the same unit (its `unitKey`, else its template or name) before `day`.
    private func lastRide(
        like ride: InterchangeCyclingSession, before day: ExchangeData.Day
    ) -> (day: ExchangeData.Day, digest: InterchangeRideDigest?)? {
        func key(_ session: InterchangeCyclingSession) -> String {
            session.unitKey ?? session.templateId ?? session.name
        }
        let wanted = key(ride)
        let start = startTime(day)
        for placed in countedDays.reversed() where placed.day.id != day.id && startTime(placed.day) < start {
            guard let other = placed.day.cycling, other.result != nil, key(other) == wanted else { continue }
            return (placed.day, InterchangeRideDigest(other))
        }
        return nil
    }

    /// `legs` or `upper` when a trained strength session began on the calendar day before `start`
    /// or earlier on its day; legs win.
    private func strengthBefore(start: Date) -> String? {
        let dayBefore = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: start)) ?? start
        let sessions = countedDays.filter { placed in
            guard !ExchangeData.isRide(placed.day), placed.day.status == .completed else { return false }
            let time = startTime(placed.day)
            return time >= dayBefore && time < start
        }
        guard !sessions.isEmpty else { return nil }
        return sessions.contains { trainsLegs($0.day) } ? "legs" : "upper"
    }

    // MARK: - Data notes

    /// What the numbers of the day can't say, in plain sentences.
    private func dataNotes(_ day: ExchangeData.Day) -> [String] {
        var notes: [String] = []
        if !data.knowsSetFatigue {
            notes.append("""
                The app that wrote this export reads every set as a fresh one (rules before fatigue over \
                the sets): plannedKg and measuredKg leave the fatigue out, loadCurves show 0 %, and at the \
                same kg the RPE climbs about 0.5 a set as planned (the findings allow for it). \
                Ask the athlete to update the app and export again.
                """)
        }
        guard !ExchangeData.isRide(day) else { return notes }
        if day.ratedPerSet == false {
            notes.append("""
                This day came from an import or a scanned sheet, which may carry one RPE for a whole row \
                of equal sets: the RPE of later sets says nothing about how the athlete tired.
                """)
        }
        let done = (day.exercises ?? []).flatMap { data.loggedSets($0) }.filter(ExchangeData.isPerformed)
        if !done.isEmpty, done.allSatisfy({ $0.double("rpe") == nil }) {
            notes.append("No set carries an RPE: the day says how much, not how hard. Ask how it felt.")
        }
        return notes
    }
}
