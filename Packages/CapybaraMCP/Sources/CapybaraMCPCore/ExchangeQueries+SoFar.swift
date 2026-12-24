import CapybaraTraining
import Foundation

/// Testing round 2 of #1117: a running block's review measured against what was due by today, so
/// "half the sets done" isn't read as falling behind when half the block is still ahead.
extension ExchangeQueries {

    /// The counted days of `block` that are due (up to today, or already trained or skipped) and
    /// those still ahead, with the strength sets planned and done in the due ones.
    func soFar(_ block: ExchangeData.Block, counted: [PlacedDay]) -> JSONValue {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let placed = counted.filter { $0.block.id == block.id }
        let days = placed.map(\.day)
        let due = days.filter { $0.date < tomorrow || $0.status != .planned }
        let ahead = days.filter { $0.date >= tomorrow && $0.status == .planned }
        let slots = due.filter { !ExchangeData.isRide($0) }.flatMap { $0.exercises ?? [] }
        let plannedSets = slots.reduce(0) { $0 + data.plannedSets($1).count }
        let doneSets = slots.reduce(0) { $0 + data.loggedSets($1).filter(ExchangeData.isPerformed).count }
        let aheadSets = ahead.flatMap { $0.exercises ?? [] }.reduce(0) { $0 + data.plannedSets($1).count }
        return .compact([
            "dueSessions": .integer(due.count),
            "done": .integer(due.filter { $0.status == .completed }.count),
            "skipped": .integer(due.filter { $0.status == .skipped }.count),
            "missed": .integer(placed.filter(isMissed).count),
            "plannedSetsDue": .integer(plannedSets),
            "performedSets": .integer(doneSets),
            "setsDonePercent": plannedSets > 0
                ? .integer(Int((Double(doneSets) / Double(plannedSets) * 100).rounded())) : .null,
            "sessionsAhead": .integer(ahead.count),
            "ridesAhead": .integer(ahead.filter(ExchangeData.isRide).count),
            "plannedSetsAhead": .integer(aheadSets),
            "hint": .string("Due = days up to today plus days already trained or skipped; today's open "
                + "session counts as due, missed are past open days as in `week_details`.")
        ])
    }
}
