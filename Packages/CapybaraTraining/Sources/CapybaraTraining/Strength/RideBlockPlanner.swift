import Foundation
import SwiftData

/// Planning a ride block from the interval library (issue #465): library rides added to a
/// block's weeks, swapped and removed, a week's rides copied to the next one, and a percentage
/// per week ("W2 +2 %", "Deload −10 %"). Every ride stays relative to the power profile until
/// it starts (`RideDayActions.stampStart`), so a profile change or the day's form always applies.
///
/// Rides sit on their own track beside the strength days (#446): at most one ride per date, a
/// ride after a strength day on the same date.
public enum RideBlockPlanner {

    /// The week percentage's range and step (mockup: 1 % per tap, −20 … +10).
    nonisolated public static let scaleRange = InterchangeRidePlan.scalePercentRange

    /// The seven dates of `cycle`'s week: from its first day's date (or `fallback`) on.
    nonisolated public static func weekDates(cycleDates: [Date], fallback: Date, calendar: Calendar) -> [Date] {
        let first = cycleDates.map { calendar.startOfDay(for: $0) }.min() ?? calendar.startOfDay(for: fallback)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
    }

    /// Whole weeks between two cycles' first dates, at least one — how far a copied ride moves.
    nonisolated public static func weeksBetween(_ from: [Date], _ to: [Date], calendar: Calendar) -> Int {
        guard let start = from.map({ calendar.startOfDay(for: $0) }).min(),
              let target = to.map({ calendar.startOfDay(for: $0) }).min() else { return 1 }
        let days = calendar.dateComponents([.day], from: start, to: target).day ?? 7
        return max(1, Int((Double(days) / 7).rounded()))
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

    /// Replaces a planned ride's unit with `template`. Its own percentage goes (it belonged to
    /// the old unit); the week's stays.
    @MainActor
    public static func swapRide(_ day: TrainingDay, to template: RideTemplate, context: ModelContext) {
        guard isEditable(day) else { return }
        day.rideTemplateId = template.id
        day.rideName = template.name
        day.ridePlanPercent = nil
        day.rideSegments = []
        context.saveChanges()
    }

    /// Deletes a planned ride.
    @MainActor
    public static func removeRide(_ day: TrainingDay, context: ModelContext) {
        guard isEditable(day) else { return }
        context.delete(day)
        context.saveChanges()
    }

    /// Sets the week's percentage, within `scaleRange`; 0 is stored as none.
    @MainActor
    public static func setScale(_ percent: Int, on cycle: TrainingCycle, context: ModelContext) {
        let clamped = min(scaleRange.upperBound, max(scaleRange.lowerBound, percent))
        cycle.rideScalePercent = clamped == 0 ? nil : clamped
        context.saveChanges()
    }

    /// "Copy week": the rides of `source` again in `target`, each moved by the whole weeks
    /// between them so it keeps its weekday. A date that already has a ride keeps it, and a ride
    /// the target already plans (e.g. copied by "New iteration") isn't added twice. Returns how
    /// many rides were added.
    @MainActor
    @discardableResult
    public static func copyRides(
        from source: TrainingCycle, to target: TrainingCycle, calendar: Calendar = .current,
        context: ModelContext
    ) -> Int {
        guard let block = target.block else { return 0 }
        let weeks = weeksBetween(source.days.map(\.date), target.days.map(\.date), calendar: calendar)
        var added = 0
        // "New iteration" may have copied the rides already (on its own dates): each ride the
        // target week already plans counts once against the source's copies of it.
        var alreadyPlanned = target.sortedDays.filter(\.isCycling).map { planKey($0) }
        for ride in source.sortedDays where ride.isCycling {
            if let index = alreadyPlanned.firstIndex(of: planKey(ride)) {
                alreadyPlanned.remove(at: index)
                continue
            }
            guard let date = calendar.date(byAdding: .day, value: 7 * weeks, to: ride.date),
                  !hasRide(on: date, in: block, calendar: calendar) else { continue }
            let day = TrainingDay()
            day.date = calendar.startOfDay(for: date)
            day.note = ride.note
            day.copyRidePlan(from: ride)
            context.insert(day)
            insert(day, into: target, calendar: calendar)
            added += 1
        }
        if added > 0 { context.saveChanges() }
        return added
    }

    /// What a ride plans, for telling copies apart: its unit as a copy would ride it (issue #856:
    /// the same key the ride history groups by, with a template day's template as it is now),
    /// else its template id or name and lengths. The template id leads, so two templates of one
    /// lineage with the same lengths (a variant with a cadence target) stay different rides.
    @MainActor
    private static func planKey(_ day: TrainingDay) -> String {
        var source = RideUnitSource(day: day, asPlanned: true)
        // A copy doesn't take the Ride tab's origin, so a free ride's copy counts as the same.
        source.origin = nil
        if let key = RideHistory.key(of: source) { return "\(day.rideTemplateId ?? "")#\(key)" }
        let seconds = day.rideSegments.map { String($0.seconds) }.joined(separator: ",")
        return "other:\(day.rideTemplateId ?? "")|\(day.rideName)|\(seconds)"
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
