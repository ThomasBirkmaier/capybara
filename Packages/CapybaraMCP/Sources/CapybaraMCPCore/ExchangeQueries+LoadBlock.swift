import CapybaraTraining
import Foundation

/// Issue #1140: `load_block`, a block as a draft Claude changes in small steps instead of
/// rebuilding it. By the rule of #720: a block that hasn't begun becomes a block plan that replaces
/// it (with its frozen 1RMs, so no weight moves), a running one a revision of its open days with
/// each day as loaded kept as the draft's baseline, so only the days that differ are checked and
/// saved. Nothing is checked while loading: an unchanged revision would be `revisionEmpty`.
extension ExchangeQueries {

    /// A loaded block: the plan, a revision's baseline by `dayId`, and what was written out.
    struct LoadedBlock {
        var kind: String
        var plan: JSONValue
        var baseline: [String: JSONValue]?
        var block: ExchangeData.Block
        var notes: [String]
    }

    /// The block `argument` names (name or part of it, id), by default the running block, else the
    /// next one that hasn't begun.
    func loadBlockTarget(_ argument: String?) throws(ExchangeError) -> ExchangeData.Block {
        if let argument, !argument.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return try resolveBlock(argument)
        }
        if let running = runningBlockId, let block = data.trainingBlocks.first(where: { $0.id == running }) {
            return block
        }
        let replaceable = Set(data.existingBlocks.filter { $0.replaceability == .replaceable }.map(\.id))
        guard let next = data.trainingBlocks.filter({ $0.status != .closed && replaceable.contains($0.id) })
            .min(by: { $0.startDate < $1.startDate }) else {
            throw ExchangeError("No running block and none that hasn't begun. Name the block (list_blocks).")
        }
        return next
    }

    func loadBlock(_ block: ExchangeData.Block) throws(ExchangeError) -> LoadedBlock {
        let state = data.existingBlocks.first { $0.id == block.id }?.replaceability
        guard block.status != .closed, state != .closed else {
            throw ExchangeError("\(block.name) is closed: a closed block can't be changed. Plan a new block instead.")
        }
        guard !ExchangeData.hasPendingWeeks(block) else {
            throw ExchangeError("""
                \(block.name) has repeat weeks not yet created: first "Create weeks" in the Plan tab, then \
                load it again once Capybara exported.
                """)
        }
        if state == .replaceable { return replacingPlan(block) }
        return try revision(block)
    }

    /// The header every loaded plan carries.
    private func header() -> [String: JSONValue] {
        [
            "format": .string(InterchangePlan.formatIdentifier),
            "formatVersion": 1,
            "createdAt": .string(ExchangeDates.timestamp(now)),
            "createdBy": "Claude",
            "basedOnExportAt": .string(ExchangeDates.timestamp(data.context.exportedAt)),
            "athleteId": .string(data.context.profile.id.uuidString)
        ]
    }

    /// The week's open days in the order `plan_days` lists them; `counted` nil takes every planned
    /// day (a block that hasn't begun is replaced whole, a day before today included).
    private func openDays(_ cycle: ExchangeData.Cycle, counted: Set<UUID>?) -> [ExchangeData.Day] {
        cycle.days.filter { day in
            day.status == .planned && !hasRecordedSets(day) && counted.map { $0.contains(day.id) } != false
        }
        .sorted { ($0.date, $0.startTime ?? "") < ($1.date, $1.startTime ?? "") }
    }

    /// A block that hasn't begun as a block plan replacing it: its weeks one by one (repeat weeks
    /// written out), its frozen main-lift 1RMs as start 1RMs, an older export's week percentage
    /// folded into each library ride. A strength day moved in the app onto a weekday outside the
    /// block's `trainingWeekdays` (#788) adds that weekday, so the unchanged plan still passes.
    private func replacingPlan(_ block: ExchangeData.Block) -> LoadedBlock {
        var notes: [String] = []
        var strengthWeekdays: Set<Int> = []
        let weeks: [JSONValue] = block.cycles.map { cycle in
            let percent = cycle.rideScalePercent ?? 0
            if percent != 0 {
                notes.append("""
                    \(cycle.name) scaled its library rides by \(percent) %; that is in each ride's scalePercent now.
                    """)
            }
            if let root = cycle.generatedFromCycleId, let source = block.cycles.first(where: { $0.id == root }),
               !notes.contains(where: { $0.contains("'\(source.name)'") }) {
                notes.append("The progression of '\(source.name)' is written out per week.")
            }
            let open = openDays(cycle, counted: nil)
            for day in open where !ExchangeData.isRide(day) {
                strengthWeekdays.insert(calendar.component(.weekday, from: day.date))
            }
            let days = open.map { day in
                planDay(PlacedDay(block: block, cycle: cycle, day: day), form: .block, weekPercent: percent)
            }
            return .compact([
                "name": .string(cycle.name),
                "deload": cycle.deload == true ? .bool(true) : .null,
                "days": .array(days)
            ])
        }
        let mainLifts: [JSONValue] = (block.plannedOneRepMaxes ?? [:])
            .compactMap { key, kg -> (name: String, value: JSONValue)? in
                guard let id = UUID(uuidString: key), let exercise = data.exercise(id: id), exercise.kind == .mainLift
                else { return nil }
                return (exercise.name, .object(["exerciseId": .string(id.uuidString), "valueKg": .decimal(kg)]))
            }
            .sorted { $0.name < $1.name }
            .map(\.value)
        let weekdays = Self.trainingWeekdays(block, strength: strengthWeekdays, notes: &notes)
        var plan = header()
        plan["replacesBlockId"] = .string(block.id.uuidString)
        plan["block"] = .compact([
            "name": .string(block.name),
            "trainingWeekdays": .array(weekdays.map { .integer($0) }),
            "startOneRepMaxes": mainLifts.isEmpty ? .null : .array(mainLifts)
        ])
        plan["weeks"] = .array(weeks)
        return LoadedBlock(kind: "block", plan: .object(plan), baseline: nil, block: block, notes: notes)
    }

    /// The block's `trainingWeekdays` with the weekdays its strength days were moved onto (#788).
    private static func trainingWeekdays(
        _ block: ExchangeData.Block, strength: Set<Int>, notes: inout [String]
    ) -> [Int] {
        let moved = strength.subtracting(block.trainingWeekdays).sorted()
        if !moved.isEmpty {
            notes.append("""
                Strength days were moved onto weekdays outside trainingWeekdays; \
                \(moved.map(String.init).joined(separator: ", ")) (1 = Sunday) were added to it.
                """)
        }
        return Set(block.trainingWeekdays).union(strength).sorted()
    }

    /// A running block as a revision of every open day, each with its id and checksum; the days
    /// as loaded are the baseline.
    private func revision(_ block: ExchangeData.Block) throws(ExchangeError) -> LoadedBlock {
        let counted = Set(countedDays.map(\.day.id))
        var days: [JSONValue] = []
        var baseline: [String: JSONValue] = [:]
        for cycle in block.cycles {
            for day in openDays(cycle, counted: counted) {
                guard let checksum = day.checksum, !checksum.isEmpty else {
                    throw ExchangeError("""
                        The export has no checksum for the day on \(ExchangeDates.day(day.date, calendar: calendar)): \
                        open Capybara so it exports again.
                        """)
                }
                let value = planDay(PlacedDay(block: block, cycle: cycle, day: day), form: .revision)
                days.append(value)
                baseline[day.id.uuidString] = value
            }
        }
        var plan = header()
        plan["kind"] = "revision"
        plan["blockId"] = .string(block.id.uuidString)
        plan["days"] = .array(days)
        return LoadedBlock(kind: "revision", plan: .object(plan), baseline: baseline, block: block, notes: [])
    }
}
