import CapybaraTraining
import Foundation

/// Issue #1075: `summary.context` of a block plan, a revision and a week plan.
extension PlanContextBuilder {

    static let oneRepMaxColumns = [
        "lift", "startKg", "startFrom", "estimateKg", "bandKg", "differencePercent", "withinBand", "via",
        "lastMeasured", "stale"
    ]
    static let liftSetColumns = ["week", "date", "lift", "sets", "reps", "rpe", "kg", "kind", "countsFor"]

    // MARK: - The three kinds of plan

    /// A block plan's days, against the export's days around them; `replacing` is the block the
    /// plan replaces, whose days go.
    func block(_ plan: InterchangePlan, replacing: UUID?, library: InterchangePlanLibrary) -> JSONValue {
        var builder = self
        builder.newExercises = Dictionary(
            (plan.newExercises ?? []).map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first }
        )
        builder.factorChanges = Self.factorChanges(plan.exerciseAdjustments)
        var written: [PlanContext.Day] = []
        var liftDays: [LiftDay] = []
        for (index, week) in plan.weeks.enumerated() {
            let name = InterchangePlanValidator.weekName(week, index: index)
            for day in week.days {
                if day.isRide, let session = day.cycling {
                    written.append(builder.written(.ride(session), date: day.date, week: name))
                } else if !day.isRide {
                    let slots = day.exercises ?? []
                    written.append(builder.written(.exercises(slots), date: day.date, week: name))
                    liftDays.append(LiftDay(week: name, date: day.date, slots: slots))
                }
            }
        }
        guard var context = builder.assemble(written, leaving: [], without: Set([replacing].compactMap { $0 }))
        else { return .null }
        let start = builder.startOneRepMaxes(plan, library: library, from: context.firstDay)
        context.oneRepMaxes = start.table
        context.staleEstimates = start.stale
        context.liftSets = builder.liftSets(liftDays, oneRepMaxes: start.values)
        context.rampRows = builder.rampRows(liftDays, oneRepMaxes: start.values)
                return context.json()
    }

    /// A revision: the running block with the revision's changes, against the days around it.
    func revision(_ revision: InterchangeValidatedBlockRevision) -> JSONValue {
        var builder = self
        builder.newExercises = Dictionary(
            (revision.plan.newExercises ?? []).map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first }
        )
        builder.factorChanges = Self.factorChanges(revision.plan.exerciseAdjustments)
        let block = data.blocks.first { $0.id == revision.blockId }
        let weeks = block?.cycles ?? []
        var written: [PlanContext.Day] = []
        var liftDays: [LiftDay] = []
        var touched: [Date] = []
        for operation in revision.operations {
            touched += [operation.oldDate, operation.newDate].compactMap { $0 }
            guard operation.kind != .remove else { continue }
            let index = operation.weekIndex
            let week = revision.weekNames.indices.contains(index) ? revision.weekNames[index] : "W\(index + 1)"
            let percent = weeks.indices.contains(index) ? weeks[index].rideScalePercent ?? 0 : 0
            if let content = operation.content {
                written.append(builder.written(content, date: operation.newDate, week: week, weekPercent: percent))
                if case .exercises(let slots) = content {
                    liftDays.append(LiftDay(week: week, date: operation.newDate, slots: slots))
                }
            } else if let id = operation.dayId, let moved = builder.moved(id, to: operation.newDate, week: week) {
                written.append(moved)
            }
        }
        let leaving = Set(revision.operations.compactMap(\.dayId))
        guard var context = builder.assemble(written, leaving: leaving, without: [], touching: touched)
        else { return .null }
        let frozen = builder.revisionOneRepMaxes(liftDays, block: block)
        context.oneRepMaxes = frozen.table
        context.staleEstimates = frozen.stale
        context.liftSets = builder.liftSets(liftDays, oneRepMaxes: frozen.values)
        context.rampRows = builder.rampRows(liftDays, oneRepMaxes: frozen.values)
                return context.json()
    }

    /// A week plan: the block's days with the plan's moves, against the days around them.
    func week(_ plan: InterchangeValidatedWeekPlan) -> JSONValue {
        var written: [PlanContext.Day] = []
        for change in plan.changes where change.movesDate {
            if let day = moved(change.dayId, to: change.newDate, week: plan.weekName) { written.append(day) }
        }
        let touched = plan.changes.flatMap { [$0.oldDate, $0.newDate] }
        let leaving = Set(plan.changes.filter(\.movesDate).map(\.dayId))
        return assemble(written, leaving: leaving, without: [], touching: touched)?.json() ?? .null
    }

    /// An existing day of the export, moved to `date` by the plan.
    func moved(_ id: UUID, to date: Date, week: String) -> PlanContext.Day? {
        guard let entry = placed.first(where: { $0.day.id == id }), var day = existing(entry) else { return nil }
        day.date = calendar.startOfDay(for: date)
        day.source = .plan
        day.week = week
        return day
    }

    // MARK: - The window

    /// The written days with the export's days of every week they touch and the day before and
    /// after them, without the days in `leaving` (the plan writes them) and the blocks in
    /// `without`; nil when the plan touches no day.
    func assemble(
        _ written: [PlanContext.Day], leaving: Set<UUID>, without blocks: Set<UUID>, touching: [Date] = []
    ) -> PlanContext? {
        let dates = written.map(\.date) + touching.map { calendar.startOfDay(for: $0) }
        guard let first = dates.min(), let last = dates.max() else { return nil }
        let touched = Set(dates.map { weekStart($0) })
        let lower = min(touched.min() ?? first, shifted(first, by: -1))
        let upper = max(shifted(touched.max() ?? last, by: 6), shifted(last, by: 1))
        var days = written
        for entry in placed where !leaving.contains(entry.day.id) && !blocks.contains(entry.blockId) {
            let date = calendar.startOfDay(for: entry.day.date)
            guard date >= lower, date <= upper, let day = existing(entry) else { continue }
            days.append(day)
        }
        days += importedRides(from: lower, to: upper)
        let firstWritten = written.map(\.date).min() ?? first
        var context = PlanContext(days: days, touchedWeeks: touched, firstDay: firstWritten, calendar: calendar)
        context.recentWeeks = recentWeeks
        context.lastStrength = lastSession(ride: false, before: firstWritten)
        context.lastRide = lastSession(ride: true, before: firstWritten)
        context.plannedStrength = plannedSession(ride: false, before: firstWritten, leaving: leaving)
        context.plannedRide = plannedSession(ride: true, before: firstWritten, leaving: leaving)
        context.medianMinutes = timing?.durationSeconds.map { $0 / 60 }
        return context
    }

    func weekStart(_ date: Date) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    private func shifted(_ date: Date, by days: Int) -> Date {
        calendar.date(byAdding: .day, value: days, to: date) ?? date
    }

    /// The imported rides of `training_load` in the window, with their load.
    private func importedRides(from lower: Date, to upper: Date) -> [PlanContext.Day] {
        sessions.compactMap { row -> PlanContext.Day? in
            guard row.int("imported") == 1, row.string("kind") == "ride", let date = row.date("date")
            else { return nil }
            let start = calendar.startOfDay(for: date)
            guard start >= lower, start <= upper else { return nil }
            var day = PlanContext.Day(
                date: start, source: .trained, isRide: true, name: "Imported ride", week: nil,
                minutes: row.double("minutes"), load: row.double("load")
            )
            day.hardRideSeconds = Self.importedHardSeconds(minutes: day.minutes, load: day.load)
            return day
        }
    }

    /// An imported ride has no segments: it counts as hard as a whole when its intensity, read back
    /// from its load (load = hours × intensity² × 100), reaches `PlanContext.importedHardIntensity`.
    static func importedHardSeconds(minutes: Double?, load: Double?) -> Int {
        guard let minutes, minutes > 0, let load, load > 0 else { return 0 }
        let intensity = (load / (minutes / 60) / 100).squareRoot()
        return intensity >= PlanContext.importedHardIntensity ? Int(minutes * 60) : 0
    }

    /// The weekly totals of `training_load` of the weeks over when the export was written, oldest first.
    private var recentWeeks: [PlanContext.RecentWeek] {
        guard let load = data.trainingLoad else { return [] }
        return (load.weeks ?? []).compactMap { cells -> PlanContext.RecentWeek? in
            let row = ExchangeData.Row(cells: cells, columns: load.columns.weeks)
            guard let start = row.date("week"), let total = row.double("total") else { return nil }
            // A week the export caught before its end would pull the mean down.
            let week = weekStart(start)
            guard shifted(week, by: 7) <= data.context.exportedAt else { return nil }
            return PlanContext.RecentWeek(start: week, total: total)
        }
    }

    /// The latest session of a sport still planned from today to before `date`'s day, left out
    /// what the plan moves.
    private func plannedSession(ride: Bool, before date: Date, leaving: Set<UUID>) -> Date? {
        let today = calendar.startOfDay(for: now)
        return placed.filter { entry in
            entry.day.status == .planned && ExchangeData.isRide(entry.day) == ride && !leaving.contains(entry.day.id)
        }
        .map { calendar.startOfDay(for: $0.day.date) }
        .filter { $0 >= today && $0 < date }
        .max()
    }

    /// The last session of a sport before `date`'s day: from `training_load` (imported rides
    /// included) and the export's trained days.
    private func lastSession(ride: Bool, before date: Date) -> Date? {
        let fromLoad = sessions.filter { ($0.string("kind") == "ride") == ride }.compactMap { $0.date("date") }
        let fromDays = placed.filter { $0.day.status == .completed && ExchangeData.isRide($0.day) == ride }
            .map(\.day.date)
        return (fromLoad + fromDays).filter { calendar.startOfDay(for: $0) < date }.max()
    }
}
