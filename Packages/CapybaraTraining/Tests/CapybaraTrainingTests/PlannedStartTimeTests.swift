import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #942: a session's planned start time — reading `"HH:mm"`, showing it while the session is
/// still planned, exporting it, putting it into the calendar, and leaving it out of sessions the
/// app adds or copies itself.
@Suite("PlannedStartTime")
@MainActor
struct PlannedStartTimeTests {

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 3_600) ?? .gmt
        return calendar
    }()

    /// Monday 2026-11-23 00:00 (+01:00) plus `day` days and `hour` hours.
    private static func date(_ day: Int, hour: Int = 0, minute: Int = 0) -> Date {
        Date(timeIntervalSince1970: 1_795_388_400 + TimeInterval(day * 86_400 + hour * 3_600 + minute * 60))
    }

    // MARK: - Reading

    @Test("Only HH:mm on a 24-hour clock is a start time")
    func sr_79b11e03_ak_drgz_parsing() {
        #expect(PlannedStartTime.minute(from: "00:00") == 0)
        #expect(PlannedStartTime.minute(from: "07:15") == 435)
        #expect(PlannedStartTime.minute(from: "18:30") == 1_110)
        #expect(PlannedStartTime.minute(from: "23:59") == 1_439)
        for text in ["24:00", "7:30", "18:5", "18:60", " 18:30", "18.30", "", "evening", "١٨:٣٠"] {
            #expect(PlannedStartTime.minute(from: text) == nil, "\(text)")
        }
        #expect(PlannedStartTime.text(435) == "07:15")
        #expect(PlannedStartTime.Change(field: nil) == .keep)
        #expect(PlannedStartTime.Change(field: "") == .clear)
        #expect(PlannedStartTime.Change(field: "18:30") == .set(1_110))
        #expect(PlannedStartTime.Change(field: "25:00") == nil)
    }

    // MARK: - Showing

    private func makeDay(context: ModelContext, minute: Int? = 435) -> TrainingDay {
        let day = TrainingDay()
        day.date = Self.date(1)
        day.plannedStartMinute = minute
        context.insert(day)
        return day
    }

    @Test("A planned session's start time reads in the phone's time format")
    func sr_398c786b_ak_m57p_label() throws {
        let container = try TestSchema.makeContainer()
        let day = makeDay(context: container.mainContext)
        #expect(day.scheduledStartMinute == 435)
        let german = Locale(identifier: "de_DE")
        // Whether the hour has a leading zero is up to the system formatter.
        #expect(PlannedStartTime.label(435, locale: german, calendar: Self.calendar).hasSuffix("7:15"))
        #expect(PlannedStartTime.label(1_110, locale: german, calendar: Self.calendar) == "18:30")
        let american = PlannedStartTime.label(1_110, locale: Locale(identifier: "en_US"), calendar: Self.calendar)
        #expect(american.hasPrefix("6:30"))
        #expect(day.startTimeLabel != nil)
        #expect(makeDay(context: container.mainContext, minute: nil).startTimeLabel == nil)
    }

    @Test("A trained, skipped, started or logged session shows no start time")
    func sr_398c786b_ak_zd7m_hiddenOnceTrained() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let completed = makeDay(context: context)
        completed.status = .completed
        let skipped = makeDay(context: context)
        skipped.status = .skipped
        let started = makeDay(context: context)
        started.startedAt = Self.date(1, hour: 7)
        let logged = makeDay(context: context)
        let slot = PlannedExercise()
        context.insert(slot)
        slot.day = logged
        let set = LoggedSet()
        set.reps = 5
        set.weight = 100
        set.completedAt = Self.date(1, hour: 7)
        context.insert(set)
        set.exercise = slot
        context.saveChanges()
        for day in [completed, skipped, started, logged] {
            #expect(day.scheduledStartMinute == nil)
            #expect(day.startTimeLabel == nil)
        }
    }

    @Test("A missed session moved to today loses its start time and keeps its time of day")
    func sr_398c786b_ak_ghgz_movedToTodayDropsStartTime() throws {
        let container = try TestSchema.makeContainer()
        let day = makeDay(context: container.mainContext)
        day.date = Self.date(1, hour: 18)
        TodayOverview.moveToToday(day, today: Self.date(3, hour: 15), calendar: Self.calendar)
        #expect(day.date == Self.date(3, hour: 18))
        #expect(day.plannedStartMinute == nil)
    }

    // MARK: - Export

    @Test("The export names a planned session's start time")
    func sr_de00e2fe_ak_gfcd_exportNamesStartTime() throws {
        let container = try TestSchema.makeContainer()
        let day = makeDay(context: container.mainContext, minute: 1_110)
        let record = InterchangeExportBuilder.dayRecord(day)
        #expect(record.startTime == "18:30")
        #expect(InterchangeCompactExport.day(record).startTime == "18:30")
    }

    @Test("A session without a start time exports none and keeps its checksum")
    func sr_de00e2fe_ak_q7hb_noStartTimeKeepsChecksum() throws {
        let container = try TestSchema.makeContainer()
        let day = makeDay(context: container.mainContext, minute: nil)
        let record = InterchangeExportBuilder.dayRecord(day)
        #expect(record.startTime == nil)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = String(decoding: try encoder.encode(record), as: UTF8.self)
        // Without the key the fingerprint is made of the same bytes as before start times existed.
        #expect(!json.contains("startTime"))
        // A start time is part of the fingerprint, so a time set on the phone after the export shows.
        day.plannedStartMinute = 600
        #expect(InterchangeDayChecksum.checksum(of: day) != InterchangeDayChecksum.checksum(of: record))
    }

    @Test("A trained, skipped, started or logged session exports no start time")
    func sr_de00e2fe_ak_t9yx_noStartTimeOnceTrained() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let skipped = makeDay(context: context)
        skipped.status = .skipped
        let started = makeDay(context: context)
        started.startedAt = Self.date(1, hour: 7)
        let completed = makeDay(context: context)
        completed.status = .completed
        let ride = makeDay(context: context)
        ride.sessionType = .cycling
        ride.rideResult = RideResult(
            source: .trainer, startedAt: Self.date(1, hour: 7), finishedAt: Self.date(1, hour: 8),
            durationSeconds: 3_600, avgPower: 200, avgHeartRate: nil
        )
        for day in [skipped, started, completed, ride] {
            #expect(InterchangeExportBuilder.dayRecord(day).startTime == nil)
        }
    }

    // MARK: - Calendar

    @Test("A planned session with its own start time lands at it, before the chosen time or all day")
    func sr_41049d55_ak_j2vf_calendarUsesStartTime() throws {
        let session = CalendarSessionSync.Session(
            date: Self.date(1), status: .planned, isCycling: false, startMinute: 1_110
        )
        let chosen = CalendarSessionSync.Times(strengthStartMinute: 7 * 60, rideStartMinute: nil)
        let event = CalendarSessionSync.newEvent(for: session, times: chosen, calendar: Self.calendar)
        #expect(event.start == Self.date(1, hour: 18, minute: 30))
        #expect(event.end == Self.date(1, hour: 19, minute: 30))
        #expect(!event.isAllDay)

        let allDay = CalendarSessionSync.Times(strengthStartMinute: nil, rideStartMinute: nil)
        let timed = CalendarSessionSync.newEvent(for: session, times: allDay, calendar: Self.calendar)
        #expect(timed.start == Self.date(1, hour: 18, minute: 30))
        #expect(!timed.isAllDay)

        // The day the clocks go forward in Berlin (2027-03-28): still 18:30 on the wall clock.
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        let changeDay = try #require(berlin.date(from: DateComponents(year: 2027, month: 3, day: 28)))
        let spring = CalendarSessionSync.Session(
            date: changeDay, status: .planned, isCycling: false, startMinute: 1_110
        )
        let springEvent = CalendarSessionSync.newEvent(for: spring, times: allDay, calendar: berlin)
        let clock = berlin.dateComponents([.day, .hour, .minute], from: springEvent.start)
        #expect(clock.day == 28)
        #expect(clock.hour == 18)
        #expect(clock.minute == 30)

        // The calendar's view of a day carries the start time only while it is planned.
        let container = try TestSchema.makeContainer()
        let day = makeDay(context: container.mainContext, minute: 1_110)
        #expect(CalendarSessionSync.session(for: day, unit: .kg).startMinute == 1_110)
        day.status = .skipped
        #expect(CalendarSessionSync.session(for: day, unit: .kg).startMinute == nil)
    }

    // MARK: - Sessions the app makes

    @Test("Weeks the app adds or rides it copies carry no start time")
    func sr_79b11e03_ak_wdz2_derivedSessionsHaveNone() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let block = TrainingBlock()
        block.name = "Strength"
        block.startDate = Self.date(0)
        context.insert(block)
        let week = TrainingCycle()
        week.name = "W1"
        week.isRoot = true
        week.block = block
        context.insert(week)
        for (offset, cycling) in [(0, false), (2, false), (4, true)] {
            let day = TrainingDay()
            day.date = Self.date(offset)
            day.sortOrder = offset
            day.plannedStartMinute = 1_110
            if cycling {
                day.sessionType = .cycling
                day.rideTemplateId = "threshold-3x8"
            }
            day.cycle = week
            context.insert(day)
        }
        context.saveChanges()

        let added = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: Self.calendar))
        #expect(!added.days.isEmpty)
        #expect(added.days.allSatisfy { $0.plannedStartMinute == nil })

        let target = TrainingCycle()
        target.name = "W3"
        target.sortOrder = 2
        target.block = block
        context.insert(target)
        _ = RideBlockPlanner.copyRides(from: week, to: target, calendar: Self.calendar, context: context)
        #expect(!target.days.isEmpty)
        #expect(target.days.allSatisfy { $0.plannedStartMinute == nil })
        #expect(week.days.allSatisfy { $0.plannedStartMinute == 1_110 })
    }
}
