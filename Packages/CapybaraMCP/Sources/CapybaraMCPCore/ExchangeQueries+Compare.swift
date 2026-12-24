import CapybaraTraining
import Foundation

/// Issue #1074 (report A2, T3): every block side by side, so "what did the last blocks do" needs
/// one call instead of a review per block. Per block what kind of block it was (mean reps), how hard
/// it ran (planned and logged RPE), how much of it happened and how much was ridden; per block and
/// main lift the hard sets per week and the change of the running estimate with its spread. Figures
/// only: the estimate scatters by about 2.5 % over a block, so a single block says little and the
/// table carries the spreads.
extension ExchangeQueries {

    static let compareBlockColumns = [
        "block", "start", "end", "status", "weeks", "strengthDone", "strengthPlanned", "strengthSkipped",
        "meanReps", "plannedRpe", "loggedRpe", "rideHoursPerWeek", "strengthDropped", "importedRideHours"
    ]
    static let compareLiftColumns = [
        "block", "lift", "hardSetsPerWeek", "startKg", "startBand", "endKg", "endBand", "changeKg", "changePercent"
    ]

    /// Every training block that has begun (not the free rides), oldest first; with `from` only those
    /// starting on or after it. Reps and RPE count the done sets of main lifts and variations on
    /// completed days outside deload weeks, the planned RPE that of the sets done; hard sets per week
    /// are the weekly series' mean over the block's weeks outside deloads with a trained strength
    /// session in which the lift has a row; ride hours per week (imported rides inside the block's
    /// span included) divide by the weeks of the span it was trained in (`blockWindow`), so neither a
    /// running block nor one closed early is thinned by weeks it never trained (review finding 30).
    /// strengthPlanned leaves out the days a block that ended dropped (strengthDropped).
    public func compareBlocks(from: Date? = nil) -> JSONValue {
        // The export's status is as of the export; a block starting after today hasn't begun yet.
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let blocks = data.trainingBlocks.filter { block in
            block.status != .planning && block.startDate < tomorrow
                && (from.map { block.startDate >= $0 } ?? true)
        }
        let states = allEstimateStates()
        let deloads = deloadCycleIDs()
        var blockRows: [JSONValue] = []
        var liftRows: [JSONValue] = []
        for block in blocks {
            blockRows.append(compareRow(block, deloads: deloads))
            for lift in estimatedLifts {
                let days = block.cycles.flatMap(\.days)
                let change = estimateChange(states[lift.id] ?? [], liftId: lift.id, days: days)
                let hardSets = hardSetsPerWeek(lift.id, block: block, deloads: deloads)
                guard change != nil || hardSets != nil else { continue }
                liftRows.append(.array([
                    .string(block.name), .string(lift.name), Self.tenth(hardSets),
                    Self.tenth(change?.start.kg), Self.tenth(change?.start.band),
                    Self.tenth(change?.end.kg), Self.tenth(change?.end.band),
                    Self.tenth(change?.changeKg), Self.tenth(change?.changePercent)
                ]))
            }
        }
        return .compact([
            "blockColumns": .array(Self.compareBlockColumns.map(JSONValue.string)),
            "blocks": .array(blockRows),
            "liftColumns": .array(Self.compareLiftColumns.map(JSONValue.string)),
            "lifts": .array(liftRows),
            "seriesNote": data.weeklySeries == nil
                ? "This export has no weekly series, so hardSetsPerWeek is missing; tap \"Export now\"." : .null,
            "note": """
                start/end: the running 1RM estimate after the lift's first and last measured day of the \
                block (± band, 80 %); a change within the bands is noise, look for patterns over several blocks.
                """,
            "source": source
        ])
    }

    private func compareRow(_ block: ExchangeData.Block, deloads: Set<UUID>) -> JSONValue {
        let days = block.cycles.flatMap(\.days)
        let kept = Set(countedDays.filter { $0.block.id == block.id }.map(\.day.id))
        let strength = days.filter { !ExchangeData.isRide($0) }
        var reps: [Double] = []
        var planned: [Double] = []
        var logged: [Double] = []
        for cycle in block.cycles where !deloads.contains(cycle.id) {
            for day in cycle.days where day.status == .completed && !ExchangeData.isRide(day) {
                for slot in day.exercises ?? [] {
                    let kind = ExchangeData.performedExerciseId(slot).flatMap { data.exercise(id: $0)?.kind }
                    guard kind == .mainLift || kind == .variation else { continue }
                    let plan = data.plannedSets(slot)
                    let done = data.loggedSets(slot).filter(ExchangeData.isPerformed)
                    reps += done.compactMap { $0.int("reps") }.filter { $0 > 0 }.map(Double.init)
                    logged += done.compactMap { $0.double("rpe") }.filter { $0 > 0 }
                    // The plan of the sets that were done (CR23), not of the ones left out.
                    planned += done.compactMap { Self.plannedRow(for: $0, in: plan)?.double("rpe") }.filter { $0 > 0 }
                }
            }
        }
        let window = blockWindow(block)
        let rideSeconds = days.filter { ExchangeData.isRide($0) && $0.status == .completed }
            .compactMap { $0.cycling?.result?.durationSeconds }.reduce(0, +)
        let importedSeconds = window.map(importedRideSeconds) ?? 0
        let weeks = window.map { max(1, $0.duration / (7 * 86_400)) }
        let dropped = strength.filter { $0.status == .planned && !kept.contains($0.id) }.count
        return .array([
            .string(block.name),
            dayLabel(block.startDate),
            days.map(\.date).max().map { dayLabel($0) } ?? .null,
            .string(block.status.rawValue),
            .integer(block.cycles.count),
            .integer(strength.filter { $0.status == .completed }.count),
            .integer(strength.count - dropped),
            .integer(strength.filter { $0.status == .skipped }.count),
            Self.tenth(Self.mean(reps)),
            Self.tenth(Self.mean(planned)),
            Self.tenth(Self.mean(logged)),
            Self.tenth(weeks.map { (rideSeconds + importedSeconds) / 3600 / $0 }),
            .integer(dropped > 0 ? dropped : nil),
            importedSeconds > 0 ? Self.tenth(importedSeconds / 3600) : .null
        ])
    }

    /// The span a block was trained in, as the app's load page reads it: from its first day to the
    /// day after its last trained or skipped one once it has ended, else up to now (at most to the
    /// day after its last day). Nil before it began.
    func blockWindow(_ block: ExchangeData.Block) -> DateInterval? {
        let dates = block.cycles.flatMap(\.days).map { calendar.startOfDay(for: $0.date) }
        guard let first = dates.min().map({ min($0, calendar.startOfDay(for: block.startDate)) }), first <= now
        else { return nil }
        let end: Date
        if hasEnded(block, running: runningBlockId) {
            let last = lastHandledDay(block) ?? first
            end = calendar.date(byAdding: .day, value: 1, to: last) ?? last
        } else {
            let afterLast = dates.max().flatMap { calendar.date(byAdding: .day, value: 1, to: $0) } ?? now
            end = min(now, afterLast)
        }
        return end > first ? DateInterval(start: first, end: end) : nil
    }

    /// The moving seconds of the imported rides inside `window` (review finding mcp 4a).
    func importedRideSeconds(_ window: DateInterval) -> Double {
        let rideSports = [ActivitySport.ride.rawValue, ActivitySport.indoorRide.rawValue]
        return data.activities.filter { rideSports.contains($0.sport) && window.contains($0.start) }
            .reduce(0) { $0 + ($1.row.double("movingSeconds") ?? $1.row.double("elapsedSeconds") ?? 0) }
    }

    /// The mean of the weekly series' done hard sets of `liftId` over `block`'s weeks outside
    /// deloads; nil without such a week.
    func hardSetsPerWeek(_ liftId: UUID, block: ExchangeData.Block, deloads: Set<UUID>) -> Double? {
        guard let series = data.weeklySeries, let rows = series.lifts[liftId.uuidString] else { return nil }
        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        // Only the weeks trained in (review finding 30): a week not yet trained, or one a block
        // closed early never reached, isn't a week of zero sets.
        let trained = Set(block.cycles.filter { cycle in
            cycle.days.contains { !ExchangeData.isRide($0) && $0.status == .completed }
        }.map(\.id))
        let values = rows.compactMap { cells -> Double? in
            let row = ExchangeData.Row(cells: cells, columns: series.columns.lifts)
            guard row.uuid("blockId") == block.id, let cycleId = row.uuid("cycleId"), trained.contains(cycleId),
                  !deloads.contains(cycleId), let start = row.date("weekStart"), start < tomorrow
            else { return nil }
            return row.double("hardSets")
        }
        return Self.mean(values)
    }

    /// The weeks that count as a deload: marked in the plan, or so judged by the weekly series
    /// (named like one or light; `InterchangeWeeklySeries.markDeloads`).
    func deloadCycleIDs() -> Set<UUID> {
        var result = Set(data.blocks.flatMap(\.cycles).filter { $0.deload == true }.map(\.id))
        guard let series = data.weeklySeries else { return result }
        let tables = series.lifts.values.map { ($0, series.columns.lifts) } + [(series.rides, series.columns.rides)]
        for (rows, columns) in tables {
            for cells in rows {
                let row = ExchangeData.Row(cells: cells, columns: columns)
                if row.flag("deload"), let id = row.uuid("cycleId") { result.insert(id) }
            }
        }
        return result
    }

    static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}
