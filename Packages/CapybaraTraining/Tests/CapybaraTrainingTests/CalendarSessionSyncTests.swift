import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `CalendarSessionSync` (issue #519): the entry "Add week to calendar" writes, and how it follows
/// its day — moved, finished, skipped.
@Suite("CalendarSessionSync")
struct CalendarSessionSyncTests {

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 3_600) ?? .gmt
        return calendar
    }()

    /// Monday 2026-11-23 00:00 (+01:00) plus `day` days, `hour` hours and `minute` minutes.
    private static func date(_ day: Int, hour: Int = 0, minute: Int = 0) -> Date {
        Date(timeIntervalSince1970: 1_795_388_400 + TimeInterval(day * 86_400 + hour * 3_600 + minute * 60))
    }

    private let times = CalendarSessionSync.Times(strengthStartMinute: 18 * 60, rideStartMinute: nil)

    private func strength(_ status: TrainingDayStatus = .planned, day: Int = 1) -> CalendarSessionSync.Session {
        CalendarSessionSync.Session(
            date: Self.date(day), status: status, isCycling: false, blockName: "Hypertrophy", note: "Short"
        )
    }

    @Test("A planned strength session lands at the chosen time for an hour")
    func sr_41049d55_ak_vjrp_newTimedEvent() {
        let event = CalendarSessionSync.newEvent(for: strength(), times: times, calendar: Self.calendar)
        #expect(event.title == "Strength · Hypertrophy")
        #expect(event.start == Self.date(1, hour: 18))
        #expect(event.end == Self.date(1, hour: 19))
        #expect(!event.isAllDay)
        #expect(event.notes == "Planned in Capybara.\n\nNote: Short")
    }

    @Test("Without a time a session is an all-day entry; a ride is named after the ride")
    func sr_41049d55_ak_vjrp_newAllDayRide() {
        let ride = CalendarSessionSync.Session(
            date: Self.date(2, hour: 7), status: .planned, isCycling: true, rideName: "Threshold 3 × 8",
            plannedSeconds: 3_180
        )
        let event = CalendarSessionSync.newEvent(for: ride, times: times, calendar: Self.calendar)
        #expect(event.title == "Ride · Threshold 3 × 8")
        #expect(event.isAllDay)
        #expect(event.start == Self.date(2))
        #expect(event.end == Self.date(3))

        let timed = CalendarSessionSync.Times(strengthStartMinute: nil, rideStartMinute: 6 * 60)
        let morning = CalendarSessionSync.newEvent(for: ride, times: timed, calendar: Self.calendar)
        #expect(morning.start == Self.date(2, hour: 6))
        #expect(morning.end == Self.date(2, hour: 6, minute: 53))
    }

    @Test("Moving the day moves the entry by whole days and keeps its time; unchanged is nil")
    func sr_d6426004_ak_fwhq_moveKeepsTime() throws {
        let event = CalendarSessionSync.newEvent(for: strength(), times: times, calendar: Self.calendar)
        #expect(CalendarSessionSync.updated(event, for: strength(), calendar: Self.calendar) == nil)

        var edited = event
        edited.start = Self.date(1, hour: 7)
        edited.end = Self.date(1, hour: 8)
        let moved = try #require(CalendarSessionSync.updated(
            edited, for: strength(day: 3), calendar: Self.calendar
        ))
        #expect(moved.start == Self.date(3, hour: 7))
        #expect(moved.end == Self.date(3, hour: 8))
    }

    @Test("Finished, the entry runs from Start to the last set and lists what was done")
    func sr_d6426004_ak_qgc9_finished() throws {
        let event = CalendarSessionSync.newEvent(for: strength(), times: times, calendar: Self.calendar)
        var done = strength(.completed)
        done.startedAt = Self.date(1, hour: 19, minute: 2).addingTimeInterval(37)
        done.latestCompletedAt = Self.date(1, hour: 20, minute: 10).addingTimeInterval(12)
        done.durationSeconds = 4_080
        done.doneNotes = "Squat\nSet 1: 100 kg × 5"
        let updated = try #require(CalendarSessionSync.updated(
            event, for: done, calendar: Self.calendar
        ))
        #expect(updated.title == "✓ Strength · Hypertrophy")
        #expect(updated.start == Self.date(1, hour: 19, minute: 2).addingTimeInterval(37))
        #expect(updated.end == Self.date(1, hour: 20, minute: 10).addingTimeInterval(12))
        #expect(updated.notes == "Squat\nSet 1: 100 kg × 5\n\nNote: Short")

        var ride = CalendarSessionSync.Session(date: Self.date(2), status: .completed, isCycling: true)
        ride.rideStartedAt = Self.date(2, hour: 6, minute: 30)
        ride.rideFinishedAt = Self.date(2, hour: 7, minute: 30)
        let allDay = CalendarSessionSync.Event(
            title: "Ride", notes: "", start: Self.date(2), end: Self.date(3), isAllDay: true
        )
        let rode = try #require(CalendarSessionSync.updated(
            allDay, for: ride, calendar: Self.calendar
        ))
        #expect(!rode.isAllDay)
        #expect(rode.start == Self.date(2, hour: 6, minute: 30))
        #expect(rode.end == Self.date(2, hour: 7, minute: 30))
        #expect(rode.title == "✓ Ride")
    }

    @Test("Skipped, the entry stays where it is and is marked")
    func sr_d6426004_ak_fwhq_skipped() throws {
        let event = CalendarSessionSync.newEvent(for: strength(), times: times, calendar: Self.calendar)
        let updated = try #require(CalendarSessionSync.updated(
            event, for: strength(.skipped), calendar: Self.calendar
        ))
        #expect(updated.title == "Skipped: Strength · Hypertrophy")
        #expect(updated.start == event.start)
        #expect(updated.end == event.end)
        #expect(updated.notes.hasPrefix("Skipped in Capybara."))
    }

    @Test("Finished, the planned hour gives way to the time from Start to the last set")
    func sr_d6426004_ak_qgc9_finishedReplacesPlannedLength() throws {
        let planned = CalendarSessionSync.newEvent(for: strength(), times: times, calendar: Self.calendar)
        var done = strength(.completed)
        done.startedAt = Self.date(1, hour: 18, minute: 7).addingTimeInterval(41)
        done.latestCompletedAt = Self.date(1, hour: 19, minute: 31).addingTimeInterval(5)
        // The stopwatch's own duration (pauses left out) differs; the entry still spans the session.
        done.durationSeconds = 4_200
        let updated = try #require(CalendarSessionSync.updated(
            planned, for: done, calendar: Self.calendar
        ))
        #expect(updated.start == done.startedAt)
        #expect(updated.end == done.latestCompletedAt)
        #expect(!updated.isAllDay)

        // "Add to Calendar" after the session writes the same window.
        let added = CalendarSessionSync.newEvent(for: done, times: times, calendar: Self.calendar)
        #expect(added.start == done.startedAt)
        #expect(added.end == done.latestCompletedAt)
    }
}

@Suite("CalendarSessionSync — integration")
@MainActor
struct CalendarSessionSyncIntegrationTests {
    @Test("The session reads the day, its block and the planned ride length; the link persists")
    func sr_41049d55_ak_vjrp_sessionFromDay() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let block = TrainingBlock()
        block.name = "Hypertrophy"
        context.insert(block)
        let cycle = TrainingCycle()
        cycle.block = block
        context.insert(cycle)
        let ride = TrainingDay()
        ride.sessionType = .cycling
        ride.rideTemplateId = "threshold-3x8"
        ride.rideName = "Threshold 3 × 8"
        ride.cycle = cycle
        context.insert(ride)
        ride.calendarEventIdentifier = "EVENT-1"
        context.saveChanges()

        let session = CalendarSessionSync.session(for: ride, unit: .kg)
        #expect(session.isCycling)
        #expect(session.blockName == "Hypertrophy")
        #expect((session.plannedSeconds ?? 0) > 0)
        #expect(session.doneNotes.isEmpty)
        // What was done is written only for a finished day.
        let lifted = TrainingDay()
        lifted.cycle = cycle
        lifted.status = .completed
        context.insert(lifted)
        let squat = Exercise(); squat.name = "Squat"
        context.insert(squat)
        let slot = PlannedExercise(); slot.exercise = squat; slot.day = lifted
        context.insert(slot)
        let set = LoggedSet(); set.reps = 5; set.weight = 100; set.completedAt = lifted.date; set.exercise = slot
        context.insert(set)
        context.saveChanges()
        #expect(CalendarSessionSync.session(for: lifted, unit: .kg).doneNotes.contains("Squat"))
        lifted.status = .planned
        #expect(CalendarSessionSync.session(for: lifted, unit: .kg).doneNotes.isEmpty)
        let fetched = try context.fetch(FetchDescriptor<TrainingDay>()).first { $0.id == ride.id }
        #expect(fetched?.calendarEventIdentifier == "EVENT-1")
    }
    @Test("Add week offers the days without an entry the calendar still holds (review 57)")
    func sr_41049d55_ak_k3w1_weekToAddSkipsOnlyLiveEntries() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let monday = Date(timeIntervalSince1970: 1_795_392_000)    // 2026-11-23 00:00 UTC
        func day(_ offset: Int, event: String? = nil, ride: Bool = false) -> TrainingDay {
            let day = TrainingDay()
            day.date = monday.addingTimeInterval(TimeInterval(offset * 86_400))
            day.calendarEventIdentifier = event
            if ride { day.sessionType = .cycling }
            context.insert(day)
            return day
        }
        let past = day(0)
        let linked = day(2, event: "live")
        let orphaned = day(3, event: "gone")
        let ride = day(4, ride: true)
        let strength = day(4)
        let now = monday.addingTimeInterval(86_400 + 3_600)

        let week = CalendarSessionSync.weekToAdd(
            [ride, past, linked, orphaned, strength], now: now, calendar: calendar, eventExists: { $0 == "live" }
        )
        #expect(week.pending.map(\.id) == [orphaned.id, strength.id, ride.id])
        #expect(week.linkedCount == 1)
    }
}

