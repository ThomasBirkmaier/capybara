import CapybaraTraining
import Foundation

/// Issue #1117: what `session_review` adds around one session: every set with the weight the app
/// planned for it, the sessions before, beside and after it (imported ones too), and what the
/// notebook holds about those days.
extension ExchangeQueries {

    /// One row of a strength slot: its plan, what was logged, the sets of the same exercise before
    /// it that day (`SetPosition.priorSets`), the weight the app suggested for it before the day
    /// form, and the rest before it.
    struct SetLine {
        var exerciseId: UUID?
        var row: Int
        var planned: ExchangeData.Row?
        var logged: ExchangeData.Row?
        var priorSets: Int
        var plannedKg: Double?
        var restSeconds: Double?
    }

    /// The hours before a session `session_review` lists as `before`.
    static let reviewHoursBefore = 72
    /// The sessions after it `session_review` lists as `after`, within `reviewDaysAfter`.
    static let reviewSessionsAfter = 3
    static let reviewDaysAfter = 7
    /// The journal entries within this many days of a session belong to it.
    static let reviewJournalDays = 3

    static let sameDayColumns = ["dayId", "start", "kind", "status", "name"]
    static let journalColumns = ["date", "kind", "thisDay", "text"]
    static let issueColumns = ["title", "status", "since", "summary", "helps"]

    // MARK: - Sets

    /// The rows of each slot of a strength day, in slot order. Sets before count as the app counts
    /// them (`SetPosition.priorSets`): only rows planned with a target RPE, not a row checked off as
    /// skipped, and of an earlier skipped slot only what was lifted.
    func setLines(_ placed: PlacedDay) -> [[SetLine]] {
        let day = placed.day
        var before: [UUID: Int] = [:]
        var result: [[SetLine]] = []
        for slot in day.exercises ?? [] {
            let id = ExchangeData.performedExerciseId(slot)
            let planned = data.plannedSets(slot)
            let logged = Dictionary(
                data.loggedSets(slot).map { ($0.int("setIndex") ?? 0, $0) }, uniquingKeysWith: { first, _ in first }
            )
            let count = max(planned.count, (logged.keys.max() ?? -1) + 1)
            let oneRepMax = plannedOneRepMax(id, block: placed.block, on: day.date)
            let earlier = id.flatMap { before[$0] } ?? 0
            var own = 0
            var lifted = 0
            var lines: [SetLine] = []
            for row in 0..<max(count, 0) {
                let plan = planned.indices.contains(row) ? planned[row] : nil
                let set = logged[row]
                let prior = earlier + own
                lines.append(SetLine(
                    exerciseId: id, row: row, planned: plan, logged: set, priorSets: prior,
                    plannedKg: plannedKg(plan, oneRepMax: oneRepMax, exerciseId: id, priorSets: prior)
                ))
                guard ((plan ?? planned.last)?.double("rpe") ?? 0) > 0 else { continue }
                if let set, set.flag("skipped"), set.double("t") != nil { continue }
                own += 1
                if set.map(ExchangeData.isPerformed) == true { lifted += 1 }
            }
            if let id { before[id] = earlier + (slot.status == .skipped ? lifted : own) }
            result.append(lines)
        }
        return Self.withRest(result, day: day)
    }

    /// `lines` with each performed set's rest: the time since the set logged before it that day.
    private static func withRest(_ lines: [[SetLine]], day: ExchangeData.Day) -> [[SetLine]] {
        var stamps: [(place: IndexPath, time: Date)] = []
        for (slot, slotLines) in lines.enumerated() {
            for (row, line) in slotLines.enumerated() {
                guard let set = line.logged, ExchangeData.isPerformed(set),
                      let time = ExchangeData.loggedAt(set, day: day) else { continue }
                stamps.append((IndexPath(indexes: [slot, row]), time))
            }
        }
        stamps.sort { $0.time < $1.time }
        var result = lines
        for (previous, next) in zip(stamps, stamps.dropFirst()) {
            result[next.place[0]][next.place[1]].restSeconds = next.time.timeIntervalSince(previous.time)
        }
        return result
    }

    /// The weight the app suggests for a planned row: the plan's own, else the 1RM × the share of
    /// the lift's load curve for its reps at its RPE after `priorSets` (issue #1091), rounded to the
    /// lift's weight step (0.5 kg without one).
    func plannedKg(
        _ plan: ExchangeData.Row?, oneRepMax: Double?, exerciseId: UUID?, priorSets: Int
    ) -> Double? {
        guard let plan else { return nil }
        if let weight = plan.double("weightKg"), weight > 0 { return weight }
        guard let oneRepMax, let reps = plan.int("reps"), reps > 0, let rpe = plan.double("rpe"), rpe > 0
        else { return nil }
        let step = exerciseId.flatMap { data.exercise(id: $0)?.weightStepKg }.flatMap { $0 > 0 ? $0 : nil }
        return WeightSuggestion.range(
            oneRM: oneRepMax, reps: reps, targetRPE: rpe, increment: step ?? WeightSuggestion.plateIncrement,
            curve: data.curve(forExercise: exerciseId), priorSets: priorSets
        )?.mid
    }

    /// The 1RM a day of `block` is planned against (`OneRepMax.effective`): the block's frozen 1RMs,
    /// else the 1RMs in Settings valid on `date`; a variation's from its base lift × its factor.
    /// Nil for an exercise that isn't a loaded main lift or variation.
    func plannedOneRepMax(_ id: UUID?, block: ExchangeData.Block, on date: Date) -> Double? {
        guard let id, let exercise = data.exercise(id: id), data.isLoaded(id),
              exercise.kind == .mainLift || exercise.baseExerciseId != nil else { return nil }
        var baked: [UUID: Double] = [:]
        for (key, kg) in block.plannedOneRepMaxes ?? [:] {
            if let lift = UUID(uuidString: key) { baked[lift] = kg }
        }
        if !baked.isEmpty, let value = Self.effectiveOneRepMax(exercise, in: baked) { return value }
        return Self.effectiveOneRepMax(exercise, in: oneRepMaxSnapshot(on: date))
    }

    static func effectiveOneRepMax(_ exercise: ExchangeData.Exercise, in values: [UUID: Double]) -> Double? {
        if let own = values[exercise.id] { return own }
        guard let base = exercise.baseExerciseId, let factor = exercise.oneRepMaxFactor, factor > 0,
              let baseKg = values[base] else { return nil }
        return baseKg * factor
    }

    /// The 1RMs in Settings on `date`: the latest snapshot from on or before that day, else the
    /// earliest (`InterchangePlanLibrary.oneRepMaxes(on:)`); today's without a history.
    func oneRepMaxSnapshot(on date: Date) -> [UUID: Double] {
        let snapshots = data.history?.oneRepMaxHistory ?? []
        let day = calendar.startOfDay(for: date)
        var atOrBefore: InterchangeCompactExport.OneRepMaxSnapshot?
        var earliest: InterchangeCompactExport.OneRepMaxSnapshot?
        for candidate in snapshots {
            if calendar.startOfDay(for: candidate.effectiveDate) <= day,
               atOrBefore.map({ candidate.effectiveDate >= $0.effectiveDate }) ?? true {
                atOrBefore = candidate
            }
            if earliest.map({ candidate.effectiveDate < $0.effectiveDate }) ?? true { earliest = candidate }
        }
        guard let chosen = atOrBefore ?? earliest else { return data.oneRepMaxes.mapValues(\.kg) }
        let columns = data.history?.columns.oneRepMaxValues ?? []
        var values: [UUID: Double] = [:]
        for cells in chosen.values {
            let row = ExchangeData.Row(cells: cells, columns: columns)
            if let lift = row.uuid("exerciseId"), let kg = row.double("kg") { values[lift] = kg }
        }
        return values
    }

    // MARK: - Around the session

    /// `sameDay`, `previousSession`, `before` and `after` of one session.
    func sessionSurroundings(_ placed: PlacedDay) -> [String: JSONValue] {
        let day = placed.day
        let start = startTime(day)
        let loads = sessionLoads()
        let counted = countedDays.filter { $0.day.id != day.id }
        let activities = data.activities
        let sameDay = counted.filter { calendar.isDate($0.day.date, inSameDayAs: day.date) }.map { other in
            [
                .string(other.day.id.uuidString),
                other.day.status == .planned && !hasRecordedSets(other.day) && other.day.startTime == nil
                    ? .null : .string(clockLabel(startTime(other.day))),
                .string(ExchangeData.isRide(other.day) ? "ride" : "strength"),
                .string(shownStatus(other.day)),
                .text(other.day.cycling?.name ?? (ExchangeData.isRide(other.day) ? nil : "Strength day"))
            ] as [JSONValue]
        } + activities.filter { calendar.isDate($0.start, inSameDayAs: day.date) }.map { activity in
            [.null, .string(clockLabel(activity.start)), .string(activity.sport), .string("imported"),
             .text(activity.row.string("name"))] as [JSONValue]
        }
        let windowStart = start.addingTimeInterval(-Double(Self.reviewHoursBefore) * 3600)
        let doneBefore = counted.filter { other in
            other.day.status != .planned && startTime(other.day) < start && startTime(other.day) >= windowStart
        }
        let importsBefore = activities.filter { $0.start < start && $0.start >= windowStart }
        let before = doneBefore.map { (startTime($0.day), dayRow($0, loads: loads)) }
            + importsBefore.map { ($0.start, activityRow($0, loads: loads)) }
        let horizon = calendar.date(byAdding: .day, value: Self.reviewDaysAfter, to: start) ?? start
        let after = counted.filter { other in
            let time = startTime(other.day)
            return time > start && time <= horizon
        }
        .prefix(Self.reviewSessionsAfter)
        .map { dayRow($0, loads: loads) }
        return [
            "sameDay": sameDay.isEmpty ? .null : Self.table(columns: Self.sameDayColumns, rows: sameDay),
            "previousSession": previousSession(before: start, among: counted, activities: activities) ?? .null,
            "before": before.isEmpty ? .null : Self.table(
                columns: Self.neighbourColumns, rows: before.sorted { $0.0 < $1.0 }.map(\.1)
            ),
            "after": after.isEmpty ? .null : Self.table(columns: Self.neighbourColumns, rows: Array(after))
        ]
    }

    /// The newest session that began before `start`: a trained day of any block or an imported
    /// activity (review finding mcp 4b).
    private func previousSession(
        before start: Date, among sessions: [PlacedDay], activities: [ExchangeData.Activity]
    ) -> JSONValue? {
        let trained = sessions.last { $0.day.status == .completed && startTime($0.day) < start }
        let imported = activities.last { $0.start < start }
        let trainedStart = trained.map { startTime($0.day) }
        if let imported, imported.start > (trainedStart ?? .distantPast) {
            return .compact([
                "date": dayLabel(imported.start),
                "type": .string(imported.sport),
                "name": .text(imported.row.string("name")),
                "imported": .bool(true),
                "daysBefore": .integer(days(from: imported.start, to: start)),
                "hoursBefore": .integer(Int((start.timeIntervalSince(imported.start) / 3600).rounded()))
            ])
        }
        guard let trained, let trainedStart else { return nil }
        return .compact([
            "date": dayLabel(trained.day.date),
            "dayId": .string(trained.day.id.uuidString),
            "type": .string(trained.day.type),
            "name": .text(trained.day.cycling?.name),
            "daysBefore": .integer(days(from: trained.day.date, to: start)),
            "hoursBefore": trained.day.startedAt != nil || trained.day.cycling?.result != nil
                ? .integer(Int((start.timeIntervalSince(trainedStart) / 3600).rounded())) : .null
        ])
    }

    // MARK: - Notebook

    /// `journal` (the entries on the session's dayId or within `reviewJournalDays` of its day) and
    /// `issues` (the complaints in view) of the notebook, or `notebook` saying why there are none.
    func notebookAround(_ placed: PlacedDay, notebook: Notebook) -> [String: JSONValue] {
        switch notebook {
        case .missing:
            return ["notebook": .string("No notebook yet.")]
        case .unreadable(let reason):
            return ["notebook": .string("The notebook can't be read now (\(reason)).")]
        case .read(let notes):
            let id = placed.day.id.uuidString.uppercased()
            let day = calendar.startOfDay(for: placed.day.date)
            let entries = notes.journal.filter { entry in
                if entry.dayId?.uppercased() == id { return true }
                guard let date = ExchangeDates.parseDay(entry.date, calendar: calendar) else { return false }
                return abs(days(from: day, to: date)) <= Self.reviewJournalDays
            }
            .sorted { $0.date < $1.date }
            let today = ExchangeDates.day(now, calendar: calendar)
            let issues = notes.issues.filter { $0.status != .resolved && $0.isInView(today: today, calendar: calendar) }
            let journal: [[JSONValue]] = entries.map { entry in
                [
                    .string(entry.date), .text(entry.kind),
                    entry.dayId?.uppercased() == id ? .integer(1) : .null, .string(entry.text)
                ]
            }
            return [
                "journal": entries.isEmpty ? .null : Self.table(columns: Self.journalColumns, rows: journal),
                "issues": issues.isEmpty ? .null : Self.table(columns: Self.issueColumns, rows: issues.map { issue in
                    [
                        .string(issue.title), .string(issue.status.rawValue), .text(issue.since),
                        .text(issue.summary), .text(issue.helps)
                    ]
                })
            ]
        }
    }
}
