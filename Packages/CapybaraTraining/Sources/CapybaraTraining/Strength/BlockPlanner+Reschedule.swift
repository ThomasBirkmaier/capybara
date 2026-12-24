import Foundation
import SwiftData

/// Rescheduling the first week while the block has nothing but it (start date and weekdays from
/// the block form).
@MainActor
extension BlockPlanner {
    /// Whether the block's schedule (start date + default weekdays) can still be edited: only
    /// while the block has nothing beyond its root cycle. Once a cycle was appended ("Add cycle")
    /// or generated (materialize), those already carry concrete dates derived from the original
    /// schedule, so re-deriving would desync them from the root.
    public static func canRescheduleRootCycle(_ block: TrainingBlock) -> Bool {
        block.cycles.count == 1
    }

    /// Whether the first week's days may still move with the block's settings: nothing but the root
    /// cycle, and none of its strength days trained (issue #1114), so a trained session keeps its
    /// date. Rides never move with the settings, so a ridden one doesn't matter.
    public static func canChangeSchedule(_ block: TrainingBlock) -> Bool {
        canRescheduleRootCycle(block) && !block.allDays.contains { !$0.isCycling && $0.hasTrainingRecord }
    }

    /// Re-derives the root cycle's `TrainingDay`s after the block's start date or default
    /// weekdays changed — the root cycle is meant to be a fixed reflection of the block settings,
    /// so editing those settings should visibly move (or add/remove) its days. Reconciles
    /// positionally against the existing sorted days: a kept day just moves date, a newly added
    /// weekday appends a fresh empty day, and any day beyond the new schedule (with its exercises
    /// and logs, via cascade) is removed. No-op unless `canChangeSchedule`, and when
    /// neither the start date nor the weekdays changed: a day the athlete moved stays moved.
    /// Returns the calendar entries of the removed days, for the app to remove (review 57).
    @discardableResult
    public static func rescheduleRootCycle(
        of block: TrainingBlock,
        weekdays: [Int],
        startDate: Date,
        context: ModelContext,
        calendar: Calendar = .current
    ) -> [String] {
        guard canChangeSchedule(block),
              changesSchedule(of: block, weekdays: weekdays, startDate: startDate, calendar: calendar),
              let root = block.sortedCycles.first
        else { return [] }

        block.startDate = calendar.startOfDay(for: startDate)
        block.defaultTrainingWeekdays = weekdays

        let normalized = TrainingWeekdaySchedule.normalized(weekdays)
        let dates = normalized.isEmpty ? [] : TrainingWeekdaySchedule.dates(
            count: normalized.count, startingAt: block.startDate,
            weekdays: normalized, calendar: calendar
        )

        // The weekdays schedule the strength days only. Ride days (issue #446) keep their date;
        // they are planned by Claude and never created or removed by a weekday change.
        let existing = root.sortedDays.filter { !$0.isCycling }
        for (index, date) in dates.enumerated() {
            if index < existing.count {
                existing[index].date = date
            } else {
                let day = TrainingDay()
                day.date = date
                day.sortOrder = root.days.count
                day.iterationIndex = 0
                day.cycle = root
                root.days.append(day)
                context.insert(day)
            }
        }
        var removedEvents: [String] = []
        if existing.count > dates.count {
            removedEvents = existing[dates.count...].compactMap(\.calendarEventIdentifier)
            for day in existing[dates.count...] {
                root.days.removeAll { $0.id == day.id }
                context.delete(day)
            }
        }
        // Renumber by date (strength before a ride on the same date) so the lists stay in order.
        let ordered = root.days.sorted {
            if $0.date != $1.date { return $0.date < $1.date }
            if $0.isCycling != $1.isCycling { return !$0.isCycling }
            return $0.sortOrder < $1.sortOrder
        }
        for (index, day) in ordered.enumerated() {
            day.sortOrder = index
        }

        context.saveChanges()
        return removedEvents
    }

    /// Whether `weekdays` or `startDate` differ from the block's settings.
    private static func changesSchedule(
        of block: TrainingBlock, weekdays: [Int], startDate: Date, calendar: Calendar
    ) -> Bool {
        !calendar.isDate(startDate, inSameDayAs: block.startDate)
            || TrainingWeekdaySchedule.normalized(weekdays)
                != TrainingWeekdaySchedule.normalized(block.defaultTrainingWeekdays)
    }

    /// Whether calling `rescheduleRootCycle` with the same values would silently discard a root-cycle
    /// day that still has planned exercises — the gate the edit sheet
    /// uses to decide whether the save needs a destructive confirmation first.
    public static func rescheduleWouldDiscardPlannedContent(
        of block: TrainingBlock, weekdays: [Int], startDate: Date, calendar: Calendar = .current
    ) -> Bool {
        guard canChangeSchedule(block),
              changesSchedule(of: block, weekdays: weekdays, startDate: startDate, calendar: calendar),
              let root = block.sortedCycles.first
        else { return false }
        let keep = TrainingWeekdaySchedule.normalized(weekdays).count
        let existing = root.sortedDays.filter { !$0.isCycling }
        guard existing.count > keep else { return false }
        return existing[keep...].contains { !$0.exercises.isEmpty }
    }
}
