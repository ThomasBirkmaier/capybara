import CapybaraTraining
import Foundation

/// Issue #1071: what lies around a week and before a ride, worked out here so Claude doesn't have
/// to fetch two weeks and piece them together: the days just before and after a week from any
/// block, imported activities, sessions missed before the week, and whether a ride followed a
/// strength session.
extension ExchangeQueries {

    /// The columns of `week_details`' `around`, `otherThisWeek` and `missedBefore`.
    static let neighbourColumns = [
        "date", "weekday", "block", "week", "kind", "status", "name", "rpe", "minutes", "load", "legs"
    ]
    /// The calendar days before a week's Monday and after its Sunday that `around` lists.
    static let neighbourDays = 2
    /// The calendar days before a week's Monday that `missedBefore` looks at.
    static let missedLookbackDays = 7
    /// A strength session trains the legs when one of its exercises puts at least this share on
    /// the leg muscles (`legMuscles`).
    static let legShareThreshold = 0.5
    static let legMuscles = [MuscleGroup.quads, .glutes, .hamstrings].map(\.rawValue)

    // MARK: - Around a week

    /// The Monday the week of `cycle` begins on and the Monday after its last day.
    func weekBounds(_ cycle: ExchangeData.Cycle) -> (start: Date, end: Date)? {
        let weeks = calendar.mondayFirst
        let dates = cycle.days.map(\.date)
        guard let first = dates.min(), let last = dates.max() else { return nil }
        let start = weeks.dateInterval(of: .weekOfYear, for: first)?.start ?? weeks.startOfDay(for: first)
        let end = weeks.dateInterval(of: .weekOfYear, for: last)?.end
            ?? weeks.date(byAdding: .day, value: 7, to: start) ?? start
        return (start, end)
    }

    /// `around`, `otherThisWeek` and `missedBefore` for one week, each a table or left out when
    /// empty.
    func weekSurroundings(_ cycle: ExchangeData.Cycle) -> [String: JSONValue] {
        guard let bounds = weekBounds(cycle) else { return [:] }
        let before = calendar.date(byAdding: .day, value: -Self.neighbourDays, to: bounds.start) ?? bounds.start
        let after = calendar.date(byAdding: .day, value: Self.neighbourDays, to: bounds.end) ?? bounds.end
        let lookback = calendar.date(byAdding: .day, value: -Self.missedLookbackDays, to: bounds.start)
            ?? bounds.start
        let loads = sessionLoads()
        func isInside(_ date: Date) -> Bool { date >= bounds.start && date < bounds.end }
        func isNear(_ date: Date) -> Bool {
            (date >= before && date < bounds.start) || (date >= bounds.end && date < after)
        }

        let counted = countedDays
        let others = counted.filter { $0.cycle.id != cycle.id }
        let activities = data.activities
        let around = others.filter { isNear($0.day.date) }.map { dayRow($0, loads: loads) }
            + activities.filter { isNear($0.start) }.map { activityRow($0, loads: loads) }
        let alongside = others.filter { isInside($0.day.date) }.map { dayRow($0, loads: loads) }
            + activities.filter { isInside($0.start) }.map { activityRow($0, loads: loads) }
        let missed = counted.filter { placed in
            let date = placed.day.date
            guard placed.block.holdsFreeRides != true, date >= lookback, date < bounds.start else { return false }
            return placed.day.status == .skipped || isMissed(placed)
        }
        .map { placed -> [JSONValue] in
            var row = dayRow(placed, loads: loads)
            row[5] = .string(placed.day.status == .skipped ? "skipped" : "missed")
            return row
        }

        func table(_ rows: [[JSONValue]]) -> JSONValue {
            rows.isEmpty ? .null : Self.table(columns: Self.neighbourColumns, rows: Self.byDate(rows))
        }
        return [
            "around": table(around),
            "otherThisWeek": table(alongside),
            "missedBefore": table(missed),
            "aroundHint": around.isEmpty && alongside.isEmpty && missed.isEmpty ? .null : """
                around: the two days before and after this week from any block, imported activities too; \
                otherThisWeek: free rides and imported activities inside it; missedBefore: sessions of the \
                seven days before it that were skipped or are still open. legs 1 = a strength session \
                that trains the legs; load as in training_load, only for what was done; rpe is a ride's RPE \
                after it and a strength day's hardest set (as planned until it is trained).
                """
        ]
    }

    /// Rows sorted by their date (column 0, `yyyy-MM-dd`), stable within a day.
    private static func byDate(_ rows: [[JSONValue]]) -> [[JSONValue]] {
        rows.enumerated().sorted { lhs, rhs in
            let left = lhs.element.first?.stringValue ?? ""
            let right = rhs.element.first?.stringValue ?? ""
            return left == right ? lhs.offset < rhs.offset : left < right
        }
        .map(\.element)
    }

    /// One session in the columns of `neighbourColumns`.
    func dayRow(_ placed: PlacedDay, loads: [UUID: Double]) -> [JSONValue] {
        let day = placed.day
        let isRide = ExchangeData.isRide(day)
        let minutes: Double?
        if isRide {
            let planned = Double((day.cycling?.segments ?? []).reduce(0) { total, segment in total + segment.seconds })
            minutes = (day.cycling?.result?.durationSeconds ?? (planned > 0 ? planned : nil)).map { $0 / 60 }
        } else {
            minutes = day.durationSeconds.map { $0 / 60 }
        }
        return [
            dayLabel(day.date),
            .string(weekdayName(calendar.component(.weekday, from: day.date))),
            .string(placed.block.name),
            .string(placed.cycle.name),
            .string(isRide ? "ride" : "strength"),
            .string(shownStatus(day)),
            .text(isRide ? day.cycling?.name : strengthName(day)),
            .decimal(isRide ? day.cycling?.result?.rpe : hardestRPE(day)),
            .integer(minutes.map { Int($0.rounded()) }),
            .decimal(loads[day.id].map { $0.rounded() }),
            !isRide && trainsLegs(day) ? .integer(1) : .null
        ]
    }

    /// One imported activity in the columns of `neighbourColumns`.
    func activityRow(_ activity: ExchangeData.Activity, loads: [UUID: Double]) -> [JSONValue] {
        let name = activity.row.string("name").flatMap { $0.isEmpty ? nil : $0 }
        return [
            dayLabel(activity.start),
            .string(weekdayName(calendar.component(.weekday, from: activity.start))),
            .null,
            .null,
            .string(activity.sport),
            .string("imported"),
            .text(name),
            .null,
            .integer(activity.row.double("movingSeconds").map { Int(($0 / 60).rounded()) }),
            .decimal(loads[activity.id].map { $0.rounded() }),
            .null
        ]
    }

    /// Every session's load from the training load (context and history), by day or activity id.
    func sessionLoads() -> [UUID: Double] {
        guard let load = data.trainingLoad else { return [:] }
        let rows = sessions(load, in: Date.distantPast...Date.distantFuture)
        return rows.reduce(into: [UUID: Double]()) { result, row in
            guard let id = row.uuid("id"), let value = row.double("load") else { return }
            result[id] = value
        }
    }

    // MARK: - A strength session in short

    /// The exercises a strength session was trained with: the logged one where it differs.
    private func trainedExercises(
        _ day: ExchangeData.Day
    ) -> [(slot: ExchangeData.Slot, exercise: ExchangeData.Exercise?)] {
        (day.exercises ?? []).map { slot in
            let id = slot.loggedExerciseId ?? slot.exerciseId
            return (slot, id.flatMap { data.exercise(id: $0) })
        }
    }

    /// The main lifts and variations of a strength session, else its first two exercises.
    private func strengthName(_ day: ExchangeData.Day) -> String? {
        let all = trainedExercises(day)
        let main = all.filter { $0.exercise?.kind == .mainLift || $0.exercise?.kind == .variation }
        let names = (main.isEmpty ? Array(all.prefix(2)) : main).compactMap { $0.exercise?.name ?? $0.slot.name }
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }

    /// The highest RPE of a strength session: of the performed sets once any are logged, else as
    /// planned.
    /// None for a skipped session.
    private func hardestRPE(_ day: ExchangeData.Day) -> Double? {
        guard day.status != .skipped else { return nil }
        let slots = day.exercises ?? []
        let logged = slots
            .flatMap { data.loggedSets($0).filter(ExchangeData.isPerformed) }
            .compactMap { $0.double("rpe") }
        if let top = logged.max() { return top }
        return slots.flatMap { data.plannedSets($0) }.compactMap { $0.double("rpe") }.max()
    }

    /// Whether a strength session trains the legs: one of its exercises (with performed sets once
    /// any are recorded, else with planned sets) puts `legShareThreshold` of its muscle shares on the legs.
    func trainsLegs(_ day: ExchangeData.Day) -> Bool {
        guard !ExchangeData.isRide(day), day.status != .skipped else { return false }
        return trainedExercises(day).contains { entry in
            let performed = data.loggedSets(entry.slot).filter(ExchangeData.isPerformed).count
            let sets = day.status == .completed || hasRecordedSets(day) ? performed : data.plannedSets(entry.slot).count
            guard sets > 0, let exercise = entry.exercise else { return false }
            return legShare(exercise) >= Self.legShareThreshold - 1e-9
        }
    }

    /// The leg muscles' share of an exercise, a variation without own shares read from its base.
    private func legShare(_ exercise: ExchangeData.Exercise) -> Double {
        var shares = exercise.muscleShares
        if shares.isEmpty, let base = exercise.baseExerciseId.flatMap({ data.exercise(id: $0) }) {
            shares = base.muscleShares
        }
        return Self.legMuscles.reduce(0) { $0 + (shares[$1] ?? 0) }
    }

    // MARK: - Before a ride

    /// `legs` or `upper` when a trained strength session started on the calendar day before the
    /// ride or earlier on its day; legs win when there were several.
    func strengthBefore(_ ride: RiddenRide) -> String? {
        let start = ride.date
        let dayBefore = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: start)) ?? start
        let sessions = placedDays.filter { placed in
            guard !ExchangeData.isRide(placed.day), placed.day.status == .completed else { return false }
            let time = placed.day.startedAt ?? placed.day.date
            return time >= dayBefore && time < start
        }
        guard !sessions.isEmpty else { return nil }
        return sessions.contains { trainsLegs($0.day) } ? "legs" : "upper"
    }

    /// Mean power and heart rate of a ride's first segment, when it was ridden.
    static func opening(_ result: InterchangeCyclingSession.Result) -> (watts: Double?, heartRate: Double?) {
        guard let first = result.segments.first(where: { $0.index == 0 }), !first.skipped, first.actualSeconds > 0
        else { return (nil, nil) }
        return (first.avgPower, first.avgHeartRate)
    }

    /// How many of the newest rides in a row the athlete turned down (form below 0 %).
    static func formDownInRow(_ rides: [RiddenRide]) -> Int {
        var count = 0
        for ride in rides.reversed() {
            guard (ride.result.scaling?.overallPercent ?? 0) < 0 else { break }
            count += 1
        }
        return count
    }

    static let formHint = """
        form% < 0: the athlete turned the ride down. Once is the day's form. Twice in a row for the \
        same unit: repeat the step instead of raising it. More often, or across units: check the FTP \
        and what else weighs (sleep, stress, illness). A ride with strengthBefore legs is not a loss \
        of form. brakeW is the heart-rate brake, not the athlete. effortsByHand: the athlete moved the \
        running and all later intervals during the ride, recoveries stayed; minus reads like form% < 0, \
        plus is an unusually good day, and the intervals are judged against the moved target. \
        openW/openHr: the fixed first segment; the heart rate there swings by a few beats from day \
        to day, so read it only as a series over weeks.
        """
}
