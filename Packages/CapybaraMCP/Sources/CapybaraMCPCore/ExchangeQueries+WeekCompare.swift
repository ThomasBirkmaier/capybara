import CapybaraTraining
import Foundation

/// Testing round 2 of #1117: a week read against the weeks before it, so "was this a heavy week?"
/// needs no second call to `training_load` and `weekly_series`.
extension ExchangeQueries {

    static let previousWeekCount = 4

    /// The week of `cycle` against the four before it: the training load of its calendar week
    /// against their mean, its systemic load done and planned against the training weeks' mean done,
    /// and its strength sets at RPE 9 or more, done and planned.
    func againstPreviousWeeks(_ cycle: ExchangeData.Cycle, block: ExchangeData.Block) -> JSONValue {
        guard let start = cycle.days.map(\.date).min() else { return .null }
        let load = loadAgainstBefore(start)
        let systemic = systemicAgainstBefore(start, block: block, week: cycle.name)
        let hard = hardestSets(cycle)
        let members: [String: JSONValue] = [
            "load": .decimal(load.now), "loadMeanBefore": .decimal(load.before),
            "loadPercentOfMean": Self.percent(load.now, of: load.before),
            "systemicLoad": .decimal(systemic.done), "plannedSystemicLoad": .decimal(systemic.planned),
            "systemicLoadMeanBefore": .decimal(systemic.before),
            "systemicPercentOfMean": Self.percent(systemic.done, of: systemic.before),
            "setsAtRpe9Plus": .integer(hard.done), "plannedSetsAtRpe9Plus": .integer(hard.planned)
        ]
        guard members.values.contains(where: { $0 != .null }) else { return .null }
        return .compact(members.merging([
            "hint": .string("Load is the calendar week's (training_load), its mean that of the four calendar "
                + "weeks before; systemic load is the training week's (weekly_series), its mean that of the four "
                + "training weeks before, from any block. A week still running counts only what is done.")
        ]) { current, _ in current })
    }

    private static func percent(_ value: Double?, of mean: Double?) -> JSONValue {
        guard let value, let mean, mean > 0 else { return .null }
        return .integer(Int((value / mean * 100).rounded()))
    }

    private static func mean(of values: [Double]) -> Double? {
        values.isEmpty ? nil : ((values.reduce(0, +) / Double(values.count)) * 10).rounded() / 10
    }

    /// The `training_load` total of the calendar week holding `start`, and the mean of the four before.
    private func loadAgainstBefore(_ start: Date) -> (now: Double?, before: Double?) {
        guard let load = data.trainingLoad else { return (nil, nil) }
        let weeks = calendar.mondayFirst
        guard let monday = weeks.dateInterval(of: .weekOfYear, for: start)?.start else { return (nil, nil) }
        let rows = (load.weeks ?? []).map { ExchangeData.Row(cells: $0, columns: load.columns.weeks) }
        func total(_ offset: Int) -> Double? {
            guard let week = weeks.date(byAdding: .weekOfYear, value: offset, to: monday) else { return nil }
            return rows.first { $0.date("week").map { weeks.isDate($0, inSameDayAs: week) } ?? false }?
                .double("total")
        }
        let before = (1...Self.previousWeekCount).compactMap { total(-$0) }
        return (total(0).map { ($0 * 10).rounded() / 10 }, Self.mean(of: before))
    }

    struct SystemicWeek {
        var done: Double?
        var planned: Double?
        var before: Double?
    }

    /// The systemic load of the training week starting on `start`, and the mean done of the four before.
    private func systemicAgainstBefore(_ start: Date, block: ExchangeData.Block, week: String) -> SystemicWeek {
        let from = calendar.date(byAdding: .day, value: -7 * (Self.previousWeekCount + 2), to: start) ?? start
        let all = muscleWeeks(in: from...start).weeks
        guard let this = all.last(where: { $0.weekStart == start && $0.block == block.name && $0.week == week })
        else { return SystemicWeek() }
        let before = all.filter { $0.weekStart < start }.suffix(Self.previousWeekCount).map(\.systemicLoad)
        func rounded(_ value: Double) -> Double { (value * 100).rounded() / 100 }
        return SystemicWeek(
            done: rounded(this.systemicLoad), planned: rounded(this.plannedSystemicLoad),
            before: Self.mean(of: before.map(rounded))
        )
    }

    /// The week's strength sets at RPE 9 or more: logged on its done days, and planned.
    private func hardestSets(_ cycle: ExchangeData.Cycle) -> (done: Int, planned: Int) {
        let strength = cycle.days.filter { !ExchangeData.isRide($0) }
        let planned = strength.flatMap { $0.exercises ?? [] }.flatMap { data.plannedSets($0) }
            .count { ($0.double("rpe") ?? 0) >= 9 }
        let done = strength.filter { $0.status == .completed }.flatMap { $0.exercises ?? [] }
            .flatMap { data.loggedSets($0).filter(ExchangeData.isPerformed) }
            .count { ($0.double("rpe") ?? 0) >= 9 }
        return (done, planned)
    }
}
