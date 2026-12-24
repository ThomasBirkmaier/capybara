import CapybaraTraining
import Foundation

/// Issue #1074 (report A1): the signs that speak for or against a deload, as figures with their
/// dates and without a verdict, which stays with Claude and the athlete. The figures come from what
/// is already there: the running estimate against its spread, the first working set's RPE against
/// the plan, the form curve of the training load and the sessions that didn't happen.
extension ExchangeQueries {

    /// How far back the estimate is compared: three weeks.
    static let readinessCompareDays = 21
    /// How many weeks of RPE against the plan and of the form curve are shown.
    static let readinessWeeks = 3
    /// How far back skipped and missed sessions are listed.
    static let readinessMissedDays = 14
    static let readinessMissedColumns = ["date", "kind", "status", "block"]
    static let readinessFormColumns = ["week", "fitness", "fatigue", "form"]

    /// The signs as of today. A lift is in it when it was measured within the estimate's support
    /// window (`OneRepMaxEstimate.supportWindowDays`); its `now` and `threeWeeksAgo` are the
    /// estimate as of today and as of 21 days earlier, each dated to its last measured day with its
    /// spread grown by the days since (as `profile` shows it).
    public func readiness() -> JSONValue {
        let today = calendar.startOfDay(for: now)
        let compareDay = calendar.date(byAdding: .day, value: -Self.readinessCompareDays, to: today) ?? today
        let window = calendar.date(byAdding: .day, value: -OneRepMaxEstimate.supportWindowDays, to: today) ?? today
        var lifts: [String: JSONValue] = [:]
        for lift in estimatedLifts {
            let states = estimateStates(lift)
            guard let current = estimate(states, asOf: today), current.date > window else { continue }
            let before = estimate(states, asOf: compareDay)
            // Without a measurement in the three weeks both are the same state: no change to show.
            let compared = before.flatMap { $0.date < current.date ? $0 : nil }
            let change = compared.map { current.kg - $0.kg }
            lifts[lift.name] = .compact([
                "now": json(current),
                "threeWeeksAgo": before.map { json($0) } ?? .null,
                "changeKg": Self.tenth(change),
                "changePercent": Self.tenth(compared.flatMap { $0.kg > 0 ? (current.kg - $0.kg) / $0.kg * 100 : nil }),
                "firstSetRpeMinusPlan": rpeAgainstPlan(lift.id, until: today)
            ])
        }
        let missed = missedSessions(until: today)
        return .compact([
            "asOf": dayLabel(today),
            "lifts": lifts.isEmpty ? .null : .object(lifts),
            "formColumns": .array(Self.readinessFormColumns.map(JSONValue.string)),
            "form": .array(formWeeks(until: today)),
            "missedColumns": .array(Self.readinessMissedColumns.map(JSONValue.string)),
            "missed": .array(missed.rows),
            "last14Days": missed.counts,
            "note": """
                Figures only, no verdict. now and threeWeeksAgo: the running 1RM estimate (± band, 80 %); \
                a change within the band is noise. firstSetRpeMinusPlan: the week's mean first-set RPE \
                minus the planned top-set RPE. form = fitness − fatigue: training load, not readiness.
                """
        ])
    }

    /// The last `readinessWeeks` weeks that started on or before `today` with both the mean
    /// first-set RPE and the planned RPE in the weekly series, oldest first.
    func rpeAgainstPlan(_ liftId: UUID, until today: Date) -> JSONValue {
        guard let series = data.weeklySeries, let rows = series.lifts[liftId.uuidString] else { return .null }
        let weeks: [JSONValue] = rows.compactMap { cells -> JSONValue? in
            let row = ExchangeData.Row(cells: cells, columns: series.columns.lifts)
            guard let start = row.date("weekStart"), start <= today,
                  let done = row.double("firstSetRpe"), let planned = row.double("plannedRpe"), planned > 0
            else { return nil }
            return .object(["week": dayLabel(start), "diff": Self.tenth(done - planned)])
        }
        let recent = weeks.suffix(Self.readinessWeeks)
        return recent.isEmpty ? .null : .array(Array(recent))
    }

    /// The training load's last `readinessWeeks` weeks that started on or before `today`.
    func formWeeks(until today: Date) -> [JSONValue] {
        guard let load = data.trainingLoad else { return [] }
        let rows = (load.weeks ?? []).map { ExchangeData.Row(cells: $0, columns: load.columns.weeks) }
            .filter { ($0.date("week") ?? .distantFuture) <= today }
        return rows.suffix(Self.readinessWeeks).map { row in
            .array([
                row.date("week").map { dayLabel($0) } ?? .null,
                Self.tenth(row.double("fitness")), Self.tenth(row.double("fatigue")), Self.tenth(row.double("form"))
            ])
        }
    }

    /// The sessions of the `readinessMissedDays` days before `today` (today not counted, it can
    /// still be trained) that were skipped or are still open, oldest first, and the counts of done,
    /// skipped and open ones (`started` for an open one with sets logged). Blocks not yet begun,
    /// archived ones, the free rides and the days a block that ended left behind (`countedDays`,
    /// review finding 29) don't count.
    func missedSessions(until today: Date) -> (rows: [JSONValue], counts: JSONValue) {
        let start = calendar.date(byAdding: .day, value: -Self.readinessMissedDays, to: today) ?? today
        let days = countedDays.filter { placed in
            placed.block.holdsFreeRides != true && placed.block.status != .planning
                && placed.day.date >= start && placed.day.date < today
        }
        let rows: [JSONValue] = days.compactMap { placed -> JSONValue? in
            let status: String
            switch placed.day.status {
            case .skipped: status = "skipped"
            case .planned: status = hasRecordedSets(placed.day) ? "started" : "open"
            case .completed: return nil
            }
            return .array([
                dayLabel(placed.day.date),
                .string(ExchangeData.isRide(placed.day) ? "ride" : "strength"),
                .string(status),
                .string(placed.block.name)
            ])
        }
        let counts: JSONValue = .object([
            "completed": .integer(days.filter { $0.day.status == .completed }.count),
            "skipped": .integer(days.filter { $0.day.status == .skipped }.count),
            "open": .integer(days.filter { $0.day.status == .planned }.count)
        ])
        return (rows, counts)
    }
}
