import CapybaraTraining
import Foundation

extension ExchangeQueries {

    // MARK: - Training load (issue #594)

    /// The training load of strength and bike: one row per week in `range` (strength, ride, total,
    /// sessions, ride minutes, fitness, fatigue, form), totals over the range, the training blocks
    /// that overlap it (ride hours and load per week, strength load per week, best 5- and 20-minute
    /// power) and, with `includeSessions`, each session's load. The app computes the numbers; this
    /// only reads them. Issue #649: tables (`columns` once, rows as arrays) and counts of what lies
    /// outside the range, so a short answer says how to ask for more.
    public func trainingLoad(in range: ClosedRange<Date>, includeSessions: Bool) -> JSONValue {
        guard let load = data.trainingLoad else {
            return .object([
                "note": "The context file has no training load yet. Update Capybara and tap \"Export now\"."
            ])
        }
        let allWeeks = (load.weeks ?? []).map { ExchangeData.Row(cells: $0, columns: load.columns.weeks) }
        let weeks = allWeeks.filter { row in row.date("week").map { range.contains($0) } ?? false }
        let earlierWeeks = allWeeks.filter { row in row.date("week").map { $0 < range.lowerBound } ?? false }.count
        let allBlocks = (load.blocks ?? []).map { ExchangeData.Row(cells: $0, columns: load.columns.blocks) }
        let blocks = allBlocks.filter { row in
            let start = row.date("start") ?? .distantPast
            let end = row.date("end") ?? .distantFuture
            return start <= range.upperBound && end >= range.lowerBound
        }
        func sum(_ column: String) -> Double {
            weeks.compactMap { $0.double(column) }.reduce(0, +)
        }
        let total = sum("total")
        let sessions = includeSessions ? self.sessions(load, in: range) : []
        let omitted = allBlocks.count - blocks.count
        return .compact([
            "from": dayLabel(range.lowerBound),
            "to": dayLabel(range.upperBound),
            "rules": rules(load.rules),
            "totals": .compact([
                "weeks": .integer(weeks.count),
                "strength": .decimal(sum("strength")),
                "ride": .decimal(sum("ride")),
                "total": .decimal(total),
                "strengthShare": .decimal(total > 0 ? (sum("strength") / total * 100).rounded() / 100 : nil),
                "rideHours": .decimal((sum("rideMinutes") / 6).rounded() / 10)
            ]),
            "weeks": table(weeks, columns: load.columns.weeks, dates: ["week"]),
            "blocks": blocks.isEmpty ? .null : table(blocks, columns: load.columns.blocks, dates: ["start", "end"]),
            "sessions": includeSessions ? table(sessions, columns: load.columns.sessions, dates: ["date"]) : .null,
            "earlierWeeks": earlierWeeks > 0 ? .integer(earlierWeeks) : .null,
            "otherBlocks": omitted > 0 ? .integer(omitted) : .null,
            "more": earlierWeeks > 0 || omitted > 0
                ? "Weeks and blocks outside the range are left out; pass an earlier \"from\" for them." : .null,
            "source": source,
            "hint": """
                Load: ride = hours × (NP ÷ FTP)² × 100 (without power from heart rate, else RPE); strength = \
                mean working-set RPE × minutes ÷ 6. Fitness and fatigue are exponential averages over \
                fitnessDays and fatigueDays, form = fitness − fatigue. Form measures load, not readiness: \
                a low form after hard weeks is expected and alone doesn't say whether the athlete is ready.
                """
        ])
    }

    /// The sessions in `range`: the context's (the last `contextActivityDays`, written after every
    /// save), the history's before them.
    func sessions(_ load: InterchangeTrainingLoad, in range: ClosedRange<Date>) -> [ExchangeData.Row] {
        let recent = load.sessions.map { ExchangeData.Row(cells: $0, columns: load.columns.sessions) }
        let cutoff = data.context.exportedAt.addingTimeInterval(
            -TimeInterval(InterchangeCompactExport.contextActivityDays) * 86_400
        )
        var older: [ExchangeData.Row] = []
        if let history = data.history?.trainingLoad {
            older = history.sessions
                .map { ExchangeData.Row(cells: $0, columns: history.columns.sessions) }
                .filter { row in row.date("date").map { $0 < cutoff } ?? false }
        }
        return (older + recent).filter { row in
            guard let date = row.date("date") else { return false }
            return range.contains(date)
        }
    }

    /// Issue #649: rows as a table; date columns as `yyyy-MM-dd`, every other cell as it is.
    private func table(_ rows: [ExchangeData.Row], columns: [String], dates: Set<String>) -> JSONValue {
        Self.table(columns: columns, rows: rows.map { row in
            columns.enumerated().map { index, name in
                if dates.contains(name), let date = row.date(name) { return dayLabel(date) }
                return index < row.cells.count ? Self.json(row.cells[index]) : .null
            }
        })
    }

    private func rules(_ rules: InterchangeTrainingLoad.Rules) -> JSONValue {
        .object([
            "fitnessDays": .integer(rules.fitnessDays),
            "fatigueDays": .integer(rules.fatigueDays),
            "minutesPerLoadPoint": .decimal(rules.minutesPerLoadPoint),
            "thresholdHeartRateShare": .decimal(rules.thresholdHeartRateShare),
            "defaultStrengthRPE": .decimal(rules.defaultStrengthRPE),
            "defaultRideRPE": .decimal(rules.defaultRideRPE),
            "fallbackSecondsPerSet": .decimal(rules.fallbackSecondsPerSet)
        ])
    }
}
