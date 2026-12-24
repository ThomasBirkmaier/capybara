import CapybaraTraining
import Foundation

/// Testing round 2 of #1117: what a week plan leaves behind, so the proposal needs no second look
/// at `week_details`: the whole week with the moves applied, each ride's watts, and a word when a
/// day moves past the block's last day.
extension ExchangeQueries {

    static let plannedWeekColumns = ["date", "weekday", "startTime", "kind", "name", "status", "targetW", "movedFrom"]

    /// The week of `plan` after it: its days by their new date, and the notes on days moved past the
    /// block's last day. Nil when the week can't be found.
    func weekAfterPlan(_ plan: InterchangeValidatedWeekPlan) -> (week: JSONValue, notes: [String])? {
        let changes = Dictionary(plan.changes.map { ($0.dayId, $0) }, uniquingKeysWith: { first, _ in first })
        guard let anyDay = plan.changes.first?.dayId,
              let placed = placedDays.first(where: { $0.day.id == anyDay }) else { return nil }
        let cycle = placed.cycle
        let rows: [(date: Date, row: [JSONValue])] = cycle.days.map { day in
            let change = changes[day.id]
            let date = change.map { calendar.startOfDay(for: $0.newDate) } ?? day.date
            let start = change.map { $0.newStartMinute.map(Self.clockText) } ?? day.startTime
            let ride = day.cycling.flatMap { rideTarget($0, on: date, weekPercent: cycle.rideScalePercent).watts }
            return (date, [
                dayLabel(date), .string(weekdayName(calendar.component(.weekday, from: date))), .text(start),
                .string(ExchangeData.isRide(day) ? "ride" : "strength"), .text(sessionName(day)),
                .string(shownStatus(day)), .integer(ride),
                change?.movesDate == true ? dayLabel(change?.oldDate ?? date) : .null
            ])
        }
        let week = Self.table(columns: Self.plannedWeekColumns, rows: rows.sorted { $0.date < $1.date }.map(\.row))
        return (week, pastTheEnd(plan, block: placed.block))
    }

    /// A day moved past the block's last day before the plan, with the next block's first day.
    private func pastTheEnd(_ plan: InterchangeValidatedWeekPlan, block: ExchangeData.Block) -> [String] {
        guard let lastDay = block.cycles.flatMap(\.days).map(\.date).max() else { return [] }
        let next = data.trainingBlocks.filter { $0.id != block.id && $0.startDate > lastDay }
            .min { $0.startDate < $1.startDate }
        return plan.changes.filter { $0.movesDate && calendar.startOfDay(for: $0.newDate) > lastDay }.map { change in
            var text = "\(ExchangeDates.day(change.newDate, calendar: calendar)) lies after the block's last day "
                + "(\(ExchangeDates.day(lastDay, calendar: calendar))); the block then ends with it"
            if let next {
                let gap = calendar.dateComponents([.day], from: calendar.startOfDay(for: change.newDate),
                                                  to: calendar.startOfDay(for: next.startDate)).day ?? 0
                text += ", \(gap) day(s) before \(next.name) starts on "
                    + ExchangeDates.day(next.startDate, calendar: calendar)
            }
            return text + "."
        }
    }

    /// Minutes after midnight as HH:mm.
    static func clockText(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }
}
