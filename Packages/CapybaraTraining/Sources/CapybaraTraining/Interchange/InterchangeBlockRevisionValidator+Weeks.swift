import Foundation

/// The existing weeks a revision removes (issue #855): those it names under `removeWeeks` and
/// those it leaves without a day. Split from `InterchangeBlockRevisionValidator` for length.
nonisolated extension InterchangeBlockRevisionValidator.Check {

    /// The indices of the existing weeks that go. A week named under `removeWeeks` must be empty
    /// afterwards: every day it still holds is removed by its own entry (with its checksum, so a day
    /// changed or added on the phone since the export is never deleted unseen) or moved elsewhere.
    /// A named week that can't go is an error; a week the revision only empties stays, empty, with a
    /// warning, when it can't.
    mutating func resolveRemovedWeeks(
        _ block: InterchangeWeekPlanState.Block, weekNames: [String],
        operations: [InterchangeBlockRevisionOperation], finals: [InterchangeBlockRevisionValidator.FinalDay]
    ) -> Set<Int> {
        let named = namedWeeks(block)
        var touched = Set(operations.map(\.weekIndex))
        touched.formUnion(operations.compactMap(\.oldWeekIndex))
        let emptied = touched.filter { week in
            week < block.weeks.count && !named.contains(week) && !finals.contains { $0.week == week }
        }
        for week in named.sorted() {
            checkDaysLeft(in: week, weekNames: weekNames, operations: operations, finals: finals)
        }
        let removed = removable(named.union(emptied), block: block)
        for week in named.sorted() where !removed.contains(week) {
            error(
                .revisionWeekNotRemovable, weekNames[week],
                "Week 1 and a week later weeks were created from stay in the block; this week can't be removed."
            )
        }
        for week in emptied.sorted() where !removed.contains(week) {
            warning(
                .emptyWeek, weekNames[week],
                "No day is left in this week; it stays in the block, empty, because week 1 and a week later "
                    + "weeks were created from are never removed."
            )
        }
        if let first = removed.min() {
            let names = removed.sorted().map { weekNames[$0] }.joined(separator: ", ")
            let movesUp = (first..<weekNames.count).contains { !removed.contains($0) }
            warning(
                .revisionShortensBlock, "removeWeeks",
                "The revision removes \(names) from “\(block.name)”."
                    + (movesUp ? " The weeks after it move up." : "")
            )
        }
        return removed
    }

    /// The weeks `removeWeeks` names, as indices; an unknown or duplicated one is an error.
    private mutating func namedWeeks(_ block: InterchangeWeekPlanState.Block) -> Set<Int> {
        var named: Set<Int> = []
        for (index, reference) in (plan.removeWeeks ?? []).enumerated() {
            let path = "removeWeeks[\(index)]"
            let trimmed = reference.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let id = UUID(uuidString: trimmed),
                  let week = block.weeks.firstIndex(where: { $0.id == id }) else {
                error(.revisionUnknownWeek, path, "No week \"\(reference)\" in “\(block.name)” — use a week id.")
                continue
            }
            if !named.insert(week).inserted {
                error(.revisionUnknownWeek, path, "This week is named twice.")
            }
        }
        return named
    }

    /// A named week holds no day afterwards: each day left in it is one the revision didn't remove
    /// or one it moves or adds there.
    private mutating func checkDaysLeft(
        in week: Int, weekNames: [String], operations: [InterchangeBlockRevisionOperation],
        finals: [InterchangeBlockRevisionValidator.FinalDay]
    ) {
        let operated = Set(operations.filter { $0.kind != .remove }.compactMap(\.dayId))
        for day in finals where day.week == week {
            let path = label(weekNames[week], day.date)
            guard let id = day.id, !operated.contains(id) else {
                error(
                    .revisionWeekNotRemovable, path,
                    "The revision puts this day into a week it removes; move it to another week."
                )
                continue
            }
            error(
                .revisionWeekNotRemovable, path,
                day.isOpen
                    ? "This day's week is removed: remove the day too (\"remove\": true with its checksum) "
                        + "or move it to another week."
                    : "This day is trained, skipped, started, past or running, so its week can't be removed."
            )
        }
    }

    /// `candidates` without week 1 (the first week, and the root of a block that marks one) and
    /// without a week another staying week was created from — repeated, since dropping one
    /// candidate can keep the week it was created from.
    private func removable(_ candidates: Set<Int>, block: InterchangeWeekPlanState.Block) -> Set<Int> {
        var removed = candidates
        var changed = true
        while changed {
            changed = false
            for week in removed.sorted() {
                let id = block.weeks[week].id
                let isSource = block.weeks.indices.contains { other in
                    !removed.contains(other) && block.weeks[other].generatedFromWeekId == id
                }
                if week == 0 || block.weeks[week].isProtected || isSource {
                    removed.remove(week)
                    changed = true
                }
            }
        }
        return removed
    }
}
