import Foundation
import SwiftData

/// Planning a ride block from the interval library (issue #465): library rides added to a
/// block's weeks, swapped and removed, each with its own percentage (#1062). Every ride stays
/// relative to the power profile until it starts (`RideDayActions.stampStart`), so a profile
/// change or the day's form always applies.
///
/// Rides sit on their own track beside the strength days (#446): at most one ride per date, a
/// ride after a strength day on the same date.
public enum RideBlockPlanner {

    /// The range of a ride's own percentage (#1062), as a plan from Claude may set it.
    nonisolated public static let scaleRange = InterchangeRidePlan.scalePercentRange

    /// The seven dates of `cycle`'s week: from its first day's date (or `fallback`) on.
    nonisolated public static func weekDates(cycleDates: [Date], fallback: Date, calendar: Calendar) -> [Date] {
        let first = cycleDates.map { calendar.startOfDay(for: $0) }.min() ?? calendar.startOfDay(for: fallback)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
    }

    /// Whether the block screen offers "Ride from the library" (issue #995): only while the block
    /// isn't running yet (a draft, or scheduled and waiting for its first day). Once it runs, an
    /// extra ride is started from the Ride tab and joins the week by itself (`RideTabStart`).
    @MainActor
    public static func offersAddRide(
        in block: TrainingBlock, today: Date = Date(), calendar: Calendar = .current
    ) -> Bool {
        BlockLifecycle.isInPlanning(block.lifecycleCandidate, today: today, calendar: calendar)
    }

    // MARK: - Days

    /// Whether `day` may still be swapped or removed: a ride not ridden, not started.
    @MainActor
    public static func isEditable(_ day: TrainingDay) -> Bool {
        day.isCycling && day.status == .planned && day.startedAt == nil && day.rideResult == nil
    }

    /// Whether `block` already has a ride on `date`.
    @MainActor
    public static func hasRide(on date: Date, in block: TrainingBlock, calendar: Calendar) -> Bool {
        let day = calendar.startOfDay(for: date)
        return block.allDays.contains { $0.isCycling && calendar.startOfDay(for: $0.date) == day }
    }

    /// Adds `template` as a ride on `date` in `cycle`; nil when the block already has a ride on
    /// that date.
    @MainActor
    @discardableResult
    public static func addRide(
        _ template: RideTemplate, on date: Date, to cycle: TrainingCycle,
        calendar: Calendar = .current, context: ModelContext
    ) -> TrainingDay? {
        if let block = cycle.block, hasRide(on: date, in: block, calendar: calendar) { return nil }
        let day = TrainingDay()
        day.date = calendar.startOfDay(for: date)
        day.sessionType = .cycling
        day.rideTemplateId = template.id
        day.rideName = template.name
        context.insert(day)
        insert(day, into: cycle, calendar: calendar)
        context.saveChanges()
        return day
    }

    /// Replaces a planned ride's unit with `template`. Its own percentage stays (issue #1062: the
    /// ride's build-up in its week, which the new unit takes over).
    @MainActor
    public static func swapRide(_ day: TrainingDay, to template: RideTemplate, context: ModelContext) {
        guard isEditable(day) else { return }
        day.rideTemplateId = template.id
        day.rideName = template.name
        day.rideSegments = []
        context.saveChanges()
    }

    /// Deletes a planned ride. Returns the calendar entry it was linked to, for the app to remove
    /// (review 57): `CalendarSync` only walks days that still exist.
    @MainActor
    @discardableResult
    public static func removeRide(_ day: TrainingDay, context: ModelContext) -> [String] {
        guard isEditable(day) else { return [] }
        let eventIdentifiers = [day.calendarEventIdentifier].compactMap { $0 }
        context.delete(day)
        context.saveChanges()
        return eventIdentifiers
    }

    /// Issue #1062: sets a planned library ride's own percentage, within `scaleRange`; 0 is
    /// stored as none. A started or ridden ride, or one in watts, keeps its own.
    @MainActor
    public static func setRidePercent(_ percent: Int, on day: TrainingDay, context: ModelContext) {
        guard isEditable(day), day.rideTemplateId != nil else { return }
        let clamped = InterchangeRidePlan.clampedPercent(percent)
        day.ridePlanPercent = clamped == 0 ? nil : clamped
        context.saveChanges()
    }

    /// Puts `day` among `cycle`'s days by date and renumbers them.
    @MainActor
    private static func insert(_ day: TrainingDay, into cycle: TrainingCycle, calendar: Calendar) {
        var ordered = cycle.sortedDays
        let index = RideTabStart.insertionIndex(dayDates: ordered.map(\.date), date: day.date, calendar: calendar)
        ordered.insert(day, at: index)
        day.cycle = cycle
        for (order, existing) in ordered.enumerated() { existing.sortOrder = order }
    }
}
