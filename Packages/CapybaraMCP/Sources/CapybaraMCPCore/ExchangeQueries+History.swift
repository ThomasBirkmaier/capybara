import CapybaraTraining
import Foundation

extension ExchangeQueries {

    // MARK: - Exercise history

    /// Every day in `range` that planned or logged the exercise (also as a substitute), oldest first:
    /// planned sets with the weight the app planned, logged sets with the app's e1RM per reliable
    /// set, the sets of the exercise before each that day and the reading with them (issue #1117),
    /// and the day's best e1RM. The best over the range only counts days the exercise itself was
    /// done on, not a substitute's (review finding 31).
    public func exerciseHistory(_ exercise: ExchangeData.Exercise, in range: ClosedRange<Date>) -> JSONValue {
        var days: [JSONValue] = []
        var best: Double?
        for placed in placedDays where range.contains(placed.day.date) {
            let slots = placed.day.exercises ?? []
            let wanted = slots.indices.filter { index in
                slots[index].exerciseId == exercise.id || ExchangeData.performedExerciseId(slots[index]) == exercise.id
            }
            guard !wanted.isEmpty else { continue }
            let lines = setLines(placed)
            for index in wanted {
                let entry = historyEntry(slots[index], lines: lines[index], of: exercise, placed: placed)
                days.append(entry)
                guard ExchangeData.performedExerciseId(slots[index]) == exercise.id,
                      let value = entry["bestE1rmKg"]?.doubleValue else { continue }
                best = max(best ?? value, value)
            }
        }
        let alike = data.exercises
            .filter { $0.id != exercise.id && Self.nameMatches($0.name, query: exercise.name) }
            .map(\.name).sorted()
        return .compact([
            "exercise": exerciseSummary(exercise),
            "from": dayLabel(range.lowerBound),
            "to": dayLabel(range.upperBound),
            "loggedColumnsHint": .string("""
                logged: e1rmKg reads the set as a fresh one, as the app shows it; setsBefore counts the \
                sets of this exercise before it that day and measuredKg reads the set after them, as the \
                running estimate does. A day with ratedPerSet false may carry one RPE per row of equal sets.
                """),
            "days": .array(days),
            "bestE1rmKg": .decimal(best),
            "otherNamesLike": alike.isEmpty ? .null : .string(
                "Also in the library: \(alike.joined(separator: ", ")). Pass the name exactly or the id for those."
            ),
            "source": source,
            "note": .text(data.history == nil
                ? "No history file yet: only the blocks of the context file are included." : nil)
        ])
    }

    private func historyEntry(
        _ slot: ExchangeData.Slot, lines: [SetLine], of exercise: ExchangeData.Exercise, placed: PlacedDay
    ) -> JSONValue {
        let logged = data.loggedSets(slot)
        let performed = logged.filter { ExchangeData.isPerformed($0) }
        let performedId = ExchangeData.performedExerciseId(slot)
        let estimates = performed.compactMap { data.reliableEstimate($0, exerciseId: performedId) }
        // A pull-up's added weight is no tonnage (review finding 36).
        let tonnage = data.isLoaded(performedId)
            ? performed.reduce(0.0) { $0 + ($1.double("weightKg") ?? 0) * Double($1.int("reps") ?? 0) } : 0
        let priorByRow = Dictionary(lines.map { ($0.row, $0.priorSets) }, uniquingKeysWith: { first, _ in first })
        let planned = data.plannedSets(slot).enumerated().map { index, set -> JSONValue in
            var values = plannedSetValues(set)
            if case .object(var members) = values, set.double("weightKg") == nil,
               let kg = lines.first(where: { $0.row == index })?.plannedKg {
                members["plannedKg"] = Self.tenth(kg)
                values = .object(members)
            }
            return values
        }
        return .compact([
            "date": dayLabel(placed.day.date),
            "block": .string(placed.block.name),
            "week": .string(placed.cycle.name),
            "deloadWeek": placed.cycle.deload == true ? .bool(true) : .null,
            "dayStatus": .string(placed.day.status.rawValue),
            "ratedPerSet": placed.day.ratedPerSet.map(JSONValue.bool) ?? .null,
            "exerciseStatus": slot.status == .planned ? .null : .string(slot.status.rawValue),
            "substitutedBy": performedId != exercise.id ? .text(data.exerciseName(performedId)) : .null,
            "substituteFor": slot.exerciseId != exercise.id ? .text(data.exerciseName(slot.exerciseId)) : .null,
            "dailyForm": .text(slot.dailyForm),
            "note": .text(slot.note),
            "dayNote": .text(placed.day.note),
            "planned": .array(planned),
            "logged": logged.isEmpty ? .null : .array(logged.map { set in
                loggedSetValues(set, exerciseId: performedId, priorSets: priorByRow[set.int("setIndex") ?? 0] ?? 0)
            }),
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
        let tables = liftTables(series, exercise: exercise, in: range)
        var earlier = tables.earlier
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
            "liftColumns": .array(
                (Self.weekColumns(series.columns.lifts) + Self.weekEstimateColumns).map(JSONValue.string)
            ),
            "lifts": .object(tables.lifts),
            "rideColumns": rides?.rows.isEmpty == false
                ? .array(Self.weekColumns(series.columns.rides).map(JSONValue.string)) : .null,
            "rides": rides?.rows.isEmpty == false ? .array(rides?.rows ?? []) : .null,
            "earlierWeekRows": earlier > 0 ? .integer(earlier) : .null,
            "more": anyEarlier ? "Older weeks are left out; pass an earlier \"from\" for them." : .null,
            "source": source,
            "note": .text(note)
        ]) { _, new in new })
    }

    /// Per main lift its week table (issue #1074: with the running estimate after the week's last
    /// measured day), and how many of its rows lie before the range.
    private func liftTables(
        _ series: InterchangeWeeklySeries, exercise: ExchangeData.Exercise?, in range: ClosedRange<Date>
    ) -> (lifts: [String: JSONValue], earlier: Int) {
        var lifts: [String: JSONValue] = [:]
        var earlier = 0
        for (id, rows) in series.lifts {
            guard exercise == nil || exercise?.id.uuidString == id else { continue }
            var name = data.exerciseName(UUID(uuidString: id)) ?? id
            if data.exercises.filter({ $0.name == name }).count > 1 { name += " (\(id))" }
            // Issue #1074: the running estimate next to the week's best e1RM.
            let lift = UUID(uuidString: id).flatMap { data.exercise(id: $0) }
            let states = lift.map { estimateStates($0) } ?? []
            let table = weekTable(rows, columns: series.columns.lifts, in: range) { row in
                guard let lift else { return [.null, .null] }
                return self.weekEstimate(row, states: states, liftId: lift.id)
            }
            earlier += table.earlier
            if !table.rows.isEmpty { lifts[name] = .array(table.rows) }
        }
        return (lifts, earlier)
    }

    /// The columns of a week table: `weekStart`, the block and week names, then the file's other
    /// columns without the ids.
    static func weekColumns(_ columns: [String]) -> [String] {
        ["weekStart", "block", "week"] + columns.filter { !["weekStart", "blockId", "cycleId"].contains($0) }
    }

    /// `extra` adds cells after the file's columns (issue #1074: the lifts' running estimate).
    private func weekTable(
        _ rows: [[ExchangeData.Cell]], columns: [String], in range: ClosedRange<Date>,
        extra: ((ExchangeData.Row) -> [JSONValue])? = nil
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
            let cells: [JSONValue] = rest.map { row.cell($0).map { Self.json($0) } ?? .null }
            let added: [JSONValue] = extra?(row) ?? []
            return .array(head + cells + added)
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
