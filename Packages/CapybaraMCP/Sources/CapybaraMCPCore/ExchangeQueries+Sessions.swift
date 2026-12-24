import CapybaraTraining
import Foundation

/// Issue #1117 (review findings 29 and 33): one rule for which sessions count, and one order for
/// them, shared by every tool, so `attention`, `readiness`, `week_details`, `session_review` and the
/// plan check never disagree about a missed day or about which of two sessions came first.
///
/// The rule mirrors the app (`BlockOutcome`, `BlockDayMark`, `PlanBlockScreen.hasEnded`): an archived
/// block counts nowhere; a block that has ended (closed, or left open when a later block started)
/// keeps its planned days as missed only before its last trained or skipped day, the days after it
/// were dropped with the block; a draft's planned days are no sessions yet; a ride started from the
/// Ride tab that never got going is none either.
extension ExchangeQueries {

    /// The running block as the app picks it (`PlanOverview.runningID`): of the started blocks the
    /// most recently started one with a session left, else the most recently started one.
    var runningBlockId: UUID? {
        let started = data.trainingBlocks.filter { $0.status == .active && $0.archived != true }
        let unfinished = started.filter { block in
            block.cycles.contains { cycle in cycle.days.contains { $0.status == .planned } }
        }
        return (unfinished.isEmpty ? started : unfinished)
            .max { ($0.startDate, $0.createdAt) < ($1.startDate, $1.createdAt) }?.id
    }

    /// Whether `block` has ended: closed, or started and superseded by the running block.
    func hasEnded(_ block: ExchangeData.Block, running: UUID?) -> Bool {
        block.status == .closed || (block.status == .active && block.id != running)
    }

    /// The start of a block's last trained or skipped day; nil before any.
    func lastHandledDay(_ block: ExchangeData.Block) -> Date? {
        block.cycles.flatMap(\.days).filter { $0.status != .planned }
            .map { calendar.startOfDay(for: $0.date) }.max()
    }

    /// The placed days that count as sessions (see the type's comment), in the order they were
    /// trained.
    var countedDays: [PlacedDay] {
        let running = runningBlockId
        var cutOffs: [UUID: Date?] = [:]
        return placedDays.filter { placed in
            let block = placed.block
            guard block.archived != true else { return false }
            guard placed.day.status == .planned else { return true }
            if block.holdsFreeRides == true { return false }
            if block.status == .planning { return placed.day.date >= calendar.startOfDay(for: now) }
            guard hasEnded(block, running: running) else { return true }
            if cutOffs[block.id] == nil { cutOffs[block.id] = .some(lastHandledDay(block)) }
            guard case let cutOff?? = cutOffs[block.id] else { return false }
            return calendar.startOfDay(for: placed.day.date) < cutOff
        }
    }

    /// Whether a counted day is missed: planned, its day before today, and nothing recorded.
    func isMissed(_ placed: PlacedDay) -> Bool {
        placed.day.status == .planned && placed.day.date < calendar.startOfDay(for: now)
            && !hasRecordedSets(placed.day)
    }

    /// Whether a strength session holds a recorded set (issue #919: a row laid out on opening it
    /// doesn't count) or a ride a result, though the day isn't finished.
    func hasRecordedSets(_ day: ExchangeData.Day) -> Bool {
        (day.exercises ?? []).contains { slot in
            data.loggedSets(slot).contains { ExchangeData.holdsRecordedValue($0) }
        } || day.cycling?.result != nil
    }

    /// The status a row shows: `started` for a planned day with recorded sets.
    func shownStatus(_ day: ExchangeData.Day) -> String {
        day.status == .planned && hasRecordedSets(day) ? "started" : day.status.rawValue
    }

    // MARK: - Order

    /// When a session began: the ride's start, the day's, else its planned start time, else the
    /// calendar day (review finding 33: two sessions on one day in the order they were trained).
    func startTime(_ day: ExchangeData.Day) -> Date {
        if let started = day.cycling?.result?.startedAt ?? day.startedAt { return started }
        if let text = day.startTime, let minute = PlannedStartTime.minute(from: text) {
            return calendar.startOfDay(for: day.date).addingTimeInterval(Double(minute) * 60)
        }
        return day.date
    }

    /// `HH:mm` of a time.
    func clockLabel(_ date: Date) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
}
