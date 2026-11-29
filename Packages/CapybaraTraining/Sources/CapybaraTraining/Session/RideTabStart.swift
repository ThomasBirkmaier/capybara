import Foundation
import SwiftData

/// How a ride started from the Ride tab came about (issue #464), persisted as
/// `TrainingDay.rideOriginRaw`.
nonisolated public enum RideOrigin: String, Codable, Sendable {
    /// "Ride free": one open segment, settings changed during the ride.
    case free
    /// A template from the interval library, started right away.
    case library
}

/// A ride started from the Ride tab (issue #464) becomes a cycling day like a planned one, so
/// the live ride, the summary, History, statistics, the FIT file and the export all treat it
/// the same. It lands on today's date in the running block, on its ride track, or, without a
/// running block, in a plain "Free rides" container. The container is created closed and no block
/// list shows it (issue #502); its rides appear in the Ride tab's ride list.
public enum RideTabStart {

    /// Name of the container block and its one cycle.
    public static let containerName = "Free rides"

    // MARK: - Pure placement

    /// The cycle a ride on `date` joins: the one whose days span the date, else the last one
    /// that started on or before it, else the first. `cycleDays` holds each cycle's day dates
    /// in cycle order; nil without cycles.
    nonisolated public static func cycleIndex(cycleDays: [[Date]], on date: Date, calendar: Calendar) -> Int? {
        guard !cycleDays.isEmpty else { return nil }
        let day = calendar.startOfDay(for: date)
        let spans = cycleDays.map { dates -> ClosedRange<Date>? in
            let days = dates.map { calendar.startOfDay(for: $0) }
            guard let first = days.min(), let last = days.max() else { return nil }
            return first...last
        }
        if let index = spans.firstIndex(where: { $0?.contains(day) == true }) { return index }
        if let index = spans.lastIndex(where: { ($0?.lowerBound ?? .distantFuture) <= day }) { return index }
        return 0
    }

    /// Where a day on `date` goes among a cycle's days (in their order): after every day on or
    /// before that date, so a ride on a strength day's date comes after the strength day.
    nonisolated public static func insertionIndex(dayDates: [Date], date: Date, calendar: Calendar) -> Int {
        let day = calendar.startOfDay(for: date)
        return dayDates.lastIndex { calendar.startOfDay(for: $0) <= day }.map { $0 + 1 } ?? 0
    }

    // MARK: - Creating the day

    /// The running block of `profile`, as the Today tab picks it (`PlanOverview.runningID`), when
    /// it has a week to put the ride in. Never the "Free rides" container.
    @MainActor
    public static func runningBlock(
        of profile: AthleteProfile, today: Date = Date(), calendar: Calendar = .current
    ) -> TrainingBlock? {
        let block = PlanOverview.runningBlock(
            in: profile.blocks, profileID: profile.id, today: today, calendar: calendar
        )
        return block?.cycles.isEmpty == false ? block : nil
    }

    /// Creates the day for a ride started now: a free ride (`template` nil) or a library ride
    /// with the form chosen on its preview. Saved, so the live route finds it.
    @MainActor
    @discardableResult
    public static func makeRide(
        template: RideTemplate?, scaling: DailyScaling = DailyScaling(), freeRideName: String = "Free ride",
        profile: AthleteProfile, now: Date = Date(), calendar: Calendar = .current, context: ModelContext
    ) -> TrainingDay {
        let cycle = targetCycle(profile: profile, now: now, calendar: calendar, context: context)
        let day = TrainingDay()
        day.date = calendar.startOfDay(for: now)
        day.sessionType = .cycling
        if let template {
            day.rideOrigin = .library
            day.rideTemplateId = template.id
            day.rideName = template.name
            day.rideScaling = scaling.isNeutral ? nil : AppliedRideScaling(profile: nil, scaling: scaling)
        } else {
            day.rideOrigin = .free
            day.rideName = freeRideName
        }
        context.insert(day)
        var ordered = cycle.sortedDays
        let index = insertionIndex(dayDates: ordered.map(\.date), date: day.date, calendar: calendar)
        ordered.insert(day, at: index)
        day.cycle = cycle
        for (order, existing) in ordered.enumerated() { existing.sortOrder = order }
        context.saveChanges()
        return day
    }

    /// The running block's cycle for today, else the container's (created on first use).
    @MainActor
    static func targetCycle(
        profile: AthleteProfile, now: Date, calendar: Calendar, context: ModelContext
    ) -> TrainingCycle {
        if let block = runningBlock(of: profile, today: now, calendar: calendar) {
            let cycles = block.sortedCycles
            if let index = cycleIndex(cycleDays: cycles.map { $0.days.map(\.date) }, on: now, calendar: calendar) {
                return cycles[index]
            }
        }
        let today = calendar.startOfDay(for: now)
        if let container = profile.blocks.first(where: \.holdsFreeRides), let cycle = container.sortedCycles.first {
            if container.startDate > today { container.startDate = today }
            return cycle
        }
        let container = TrainingBlock()
        container.name = containerName
        container.holdsFreeRides = true
        container.isClosed = true
        container.startDate = today
        container.sortOrder = (profile.blocks.map(\.sortOrder).max() ?? -1) + 1
        container.profile = profile
        context.insert(container)
        let cycle = TrainingCycle()
        cycle.name = containerName
        cycle.isRoot = true
        cycle.block = container
        context.insert(cycle)
        return cycle
    }

    // MARK: - Abandoned rides

    /// A ride from the Ride tab that never got going or was thrown away: still planned, not
    /// started, never ridden, and not the session the stopwatch holds.
    @MainActor
    public static func isAbandoned(_ day: TrainingDay, stopwatchDayID: UUID?) -> Bool {
        day.isCycling && day.rideOrigin != nil && day.status == .planned && day.startedAt == nil
            && day.rideResult == nil && day.id != stopwatchDayID
    }

    /// Deletes the abandoned Ride-tab rides among `days` — called once their screen is gone (a
    /// deleted day must not be read by a view still on screen) and when the Ride tab appears.
    @MainActor
    public static func removeAbandoned(_ days: [TrainingDay], stopwatchDayID: UUID?, context: ModelContext) {
        let abandoned = days.filter { isAbandoned($0, stopwatchDayID: stopwatchDayID) }
        guard !abandoned.isEmpty else { return }
        for day in abandoned { context.delete(day) }
        context.saveChanges()
    }
}

// MARK: - Hidden container repair (#502)

extension RideTabStart {
    /// Issue #502: before the container was hidden it showed in History, where "Reopen" moved it
    /// to the Start tab. Puts any reopened container back to closed, keeping its rides. Returns
    /// `true` when the pass ran to completion (including "nothing to fix") so the caller may
    /// stamp its write-once flag; `false` when the fetch or the save threw.
    @MainActor
    @discardableResult
    public static func closeReopenedContainers(context: ModelContext) -> Bool {
        guard let blocks = try? context.fetch(FetchDescriptor<TrainingBlock>()) else { return false }
        var changed = false
        for block in blocks where block.holdsFreeRides && block.isClosed != true {
            block.isClosed = true
            changed = true
        }
        guard changed else { return true }
        do {
            try context.saveChangesOrThrow()
            return true
        } catch {
            return false
        }
    }
}
