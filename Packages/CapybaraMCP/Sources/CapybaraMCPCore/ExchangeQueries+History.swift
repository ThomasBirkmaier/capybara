import CapybaraTraining
import Foundation

extension ExchangeQueries {

    // MARK: - Exercise history

    /// Every day in `range` that planned or logged the exercise (also as a substitute), oldest first:
    /// planned sets, logged sets with the app's e1RM per reliable set, and the day's best e1RM.
    public func exerciseHistory(_ exercise: ExchangeData.Exercise, in range: ClosedRange<Date>) -> JSONValue {
        let days: [JSONValue] = placedDays
            .filter { range.contains($0.day.date) }
            .flatMap { placed in
                (placed.day.exercises ?? [])
                    .filter { $0.exerciseId == exercise.id || ExchangeData.performedExerciseId($0) == exercise.id }
                    .map { historyEntry($0, of: exercise, placed: placed) }
            }
        let best = days.compactMap { $0["bestE1rmKg"]?.doubleValue }.max()
        return .compact([
            "exercise": exerciseSummary(exercise),
            "from": dayLabel(range.lowerBound),
            "to": dayLabel(range.upperBound),
            "days": .array(days),
            "bestE1rmKg": .decimal(best),
            "source": source,
            "note": .text(data.history == nil
                ? "No history file yet: only the blocks of the context file are included." : nil)
        ])
    }

    private func historyEntry(
        _ slot: ExchangeData.Slot, of exercise: ExchangeData.Exercise, placed: PlacedDay
    ) -> JSONValue {
        let logged = data.loggedSets(slot)
        let performed = logged.filter { ExchangeData.isPerformed($0) }
        let performedId = ExchangeData.performedExerciseId(slot)
        let estimates = performed.compactMap { data.reliableEstimate($0, exerciseId: performedId) }
        let tonnage = performed.reduce(0.0) { $0 + ($1.double("weightKg") ?? 0) * Double($1.int("reps") ?? 0) }
        return .compact([
            "date": dayLabel(placed.day.date),
            "block": .string(placed.block.name),
            "week": .string(placed.cycle.name),
            "deloadWeek": placed.cycle.deload == true ? .bool(true) : .null,
            "dayStatus": .string(placed.day.status.rawValue),
            "exerciseStatus": slot.status == .planned ? .null : .string(slot.status.rawValue),
            "substitutedBy": performedId != exercise.id ? .text(data.exerciseName(performedId)) : .null,
            "substituteFor": slot.exerciseId != exercise.id ? .text(data.exerciseName(slot.exerciseId)) : .null,
            "note": .text(slot.note),
            "dayNote": .text(placed.day.note),
            "planned": .array(data.plannedSets(slot).map(plannedSetValues)),
            "logged": logged.isEmpty ? .null : .array(logged.map { loggedSetValues($0, exerciseId: performedId) }),
            "bestE1rmKg": .decimal(estimates.max().map { ($0 * 10).rounded() / 10 }),
            "tonnageKg": tonnage > 0 ? .decimal(tonnage) : .null
        ])
    }

    // MARK: - Weekly series

    /// The weekly series (the Statistics screen's numbers, one row per week) of both files,
    /// filtered to one main lift and a date range. Issue #649: per lift a table (`columns` once,
    /// rows as arrays) with block and week names instead of ids, and how many weeks lie before the
    /// range.
    public func weeklySeries(
        exercise: ExchangeData.Exercise?, in range: ClosedRange<Date>, includeRides: Bool, includeMuscles: Bool = true
    ) -> JSONValue {
        // Issue #862: hard sets per muscle and systemic load per week, done and planned; worked out
        // from the blocks, so they don't need the file's weekly series.
        let muscles = includeMuscles && exercise == nil ? muscleWeeks(in: range) : nil
        let muscleRows = muscles.map { muscleTable($0.weeks) } ?? []
        let muscleMembers: [String: JSONValue] = [
            "muscleColumns": muscleRows.isEmpty ? .null : .array(Self.muscleWeekColumns.map(JSONValue.string)),
            "muscles": muscleRows.isEmpty ? .null : .array(muscleRows),
            "earlierMuscleWeeks": (muscles?.earlier ?? 0) > 0 ? .integer(muscles?.earlier) : .null,
            "muscleNote": muscleRows.isEmpty || hasSystemicLoad ? .null
                : "This export has no systemic load yet; update Capybara and tap \"Export now\"."
        ]
        guard let series = data.weeklySeries else {
            return .compact(muscleMembers.merging([
                "note": "The context file has no weekly series yet. Update Capybara and tap \"Export now\".",
                "more": (muscles?.earlier ?? 0) > 0
                    ? "Older weeks are left out; pass an earlier \"from\" for them." : .null
            ]) { _, new in new })
        }
        var lifts: [String: JSONValue] = [:]
        var earlier = 0
        for (id, rows) in series.lifts {
            guard exercise == nil || exercise?.id.uuidString == id else { continue }
            var name = data.exerciseName(UUID(uuidString: id)) ?? id
            if data.exercises.filter({ $0.name == name }).count > 1 { name += " (\(id))" }
            let table = weekTable(rows, columns: series.columns.lifts, in: range)
            earlier += table.earlier
            if !table.rows.isEmpty { lifts[name] = .array(table.rows) }
        }
        let note = exercise.flatMap { exercise in
            exercise.kind == .mainLift ? nil : "\(exercise.name) is not a main lift; the series only covers main lifts."
        }
        let rides = includeRides && exercise == nil
            ? weekTable(series.rides, columns: series.columns.rides, in: range) : nil
        earlier += rides?.earlier ?? 0
        let anyEarlier = earlier > 0 || (muscles?.earlier ?? 0) > 0
        return .compact(muscleMembers.merging([
            "rulesVersion": .integer(series.rulesVersion),
            "from": dayLabel(range.lowerBound),
            "to": dayLabel(range.upperBound),
            "liftColumns": .array(Self.weekColumns(series.columns.lifts).map(JSONValue.string)),
            "lifts": .object(lifts),
            "rideColumns": rides?.rows.isEmpty == false
                ? .array(Self.weekColumns(series.columns.rides).map(JSONValue.string)) : .null,
            "rides": rides?.rows.isEmpty == false ? .array(rides?.rows ?? []) : .null,
            "earlierWeekRows": earlier > 0 ? .integer(earlier) : .null,
            "more": anyEarlier ? "Older weeks are left out; pass an earlier \"from\" for them." : .null,
            "source": source,
            "note": .text(note)
        ]) { _, new in new })
    }

    /// The columns of a week table: `weekStart`, the block and week names, then the file's other
    /// columns without the ids.
    static func weekColumns(_ columns: [String]) -> [String] {
        ["weekStart", "block", "week"] + columns.filter { !["weekStart", "blockId", "cycleId"].contains($0) }
    }

    private func weekTable(
        _ rows: [[ExchangeData.Cell]], columns: [String], in range: ClosedRange<Date>
    ) -> (rows: [JSONValue], earlier: Int) {
        let blockNames = Dictionary(data.blocks.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let cycleNames = Dictionary(
            data.blocks.flatMap(\.cycles).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }
        )
        let rest = Self.weekColumns(columns).dropFirst(3)
        var earlier = 0
        let values: [JSONValue] = rows.compactMap { cells in
            let row = ExchangeData.Row(cells: cells, columns: columns)
            guard let start = row.date("weekStart") else { return nil }
            guard range.contains(start) else {
                if start < range.lowerBound { earlier += 1 }
                return nil
            }
            let head: [JSONValue] = [
                dayLabel(start),
                .text(row.uuid("blockId").flatMap { blockNames[$0] }),
                .text(row.uuid("cycleId").flatMap { cycleNames[$0] })
            ]
            return .array(head + rest.map { row.cell($0).map { Self.json($0) } ?? .null })
        }
        return (values, earlier)
    }

    static func json(_ cell: ExchangeData.Cell) -> JSONValue {
        switch cell {
        case .int(let value): .integer(value)
        case .double(let value): .decimal(value)
        case .string(let value): .string(value)
        case .null: .null
        }
    }
}
