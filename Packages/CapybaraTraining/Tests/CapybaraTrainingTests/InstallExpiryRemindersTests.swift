import Testing
import Foundation
@testable import CapybaraTraining

/// Issue #840: reminders two days and one day before the developer profile runs out.
@Suite("InstallExpiryReminders")
struct InstallExpiryRemindersTests {

    private func berlinCalendar() throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        return calendar
    }

    private func date(
        _ calendar: Calendar, _ day: Int, _ hour: Int, _ minute: Int = 0
    ) throws -> Date {
        // December 2026: Monday the 7th, Tuesday the 8th, Wednesday the 9th.
        try #require(calendar.date(from: DateComponents(
            year: 2026, month: 12, day: day, hour: hour, minute: minute
        )))
    }

    @Test("An install running out on Wednesday 14:29 is reminded on Monday and Tuesday at 19:00")
    func sr_a0a6d3_ak_xz22_remindsTwoDaysAndOneDayBeforeInTheEvening() throws {
        let calendar = try berlinCalendar()
        let expiresAt = try date(calendar, 9, 14, 29)
        let mondayMorning = try date(calendar, 7, 10)
        let reminders = InstallExpiryReminders.plan(
            expiresAt: expiresAt, now: mondayMorning, calendar: calendar
        )
        let expected = [try date(calendar, 7, 19), try date(calendar, 8, 19)]
        #expect(reminders.map(\.fireDate) == expected)
        #expect(reminders.map(\.daysBefore) == [2, 1])
        #expect(reminders.allSatisfy { $0.expiresAt == expiresAt })
    }

    @Test("Reminder times that have passed and an install that has run out get no reminder")
    func sr_a0a6d3_ak_mtzk_leavesOutWhatHasPassed() throws {
        let calendar = try berlinCalendar()
        let expiresAt = try date(calendar, 9, 14, 29)
        let justAfterFirst = try date(calendar, 7, 19, 1)
        let afterFirst = InstallExpiryReminders.plan(
            expiresAt: expiresAt, now: justAfterFirst, calendar: calendar
        )
        #expect(afterFirst.map(\.daysBefore) == [1])
        let tuesdayEvening = try date(calendar, 8, 19)
        #expect(afterFirst.first?.fireDate == tuesdayEvening)
        let tuesdayNight = try date(calendar, 8, 20)
        let afterBoth = InstallExpiryReminders.plan(
            expiresAt: expiresAt, now: tuesdayNight, calendar: calendar
        )
        #expect(afterBoth.isEmpty)
        let wednesdayAfternoon = try date(calendar, 9, 15)
        let runOut = InstallExpiryReminders.plan(
            expiresAt: expiresAt, now: wednesdayAfternoon, calendar: calendar
        )
        #expect(runOut.isEmpty)
    }

    @Test("A renewed install's reminders take the same places as the old ones")
    func sr_a0a6d3_ak_n5c6_renewalReplacesTheOldReminders() throws {
        let calendar = try berlinCalendar()
        let now = try date(calendar, 3, 9)
        let oldExpiry = try date(calendar, 9, 14, 29)
        let renewedExpiry = try date(calendar, 12, 8, 5)
        let old = InstallExpiryReminders.plan(expiresAt: oldExpiry, now: now, calendar: calendar)
        let renewed = InstallExpiryReminders.plan(expiresAt: renewedExpiry, now: now, calendar: calendar)
        #expect(old.map(\.identifier) == renewed.map(\.identifier))
        #expect(Set(renewed.map(\.identifier)) == Set(InstallExpiryReminders.identifiers))
        let expected = [try date(calendar, 10, 19), try date(calendar, 11, 19)]
        #expect(renewed.map(\.fireDate) == expected)
    }

    @Test("The expiry is read from the embedded profile; none without a readable one")
    func sr_a0a6d3_ak_gzng_readsTheExpiryFromTheEmbeddedProfile() throws {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>AppIDName</key><string>Capybara</string>
            <key>CreationDate</key><date>2026-12-02T13:29:00Z</date>
            <key>ExpirationDate</key><date>2026-12-09T13:29:00Z</date>
        </dict>
        </plist>
        """
        // The CMS envelope around the list: binary bytes before and after it.
        var profile = Data([0x30, 0x82, 0x2A, 0x00, 0x06, 0x09, 0xFF])
        profile.append(Data(plist.utf8))
        profile.append(Data([0xA0, 0x82, 0x00, 0x00, 0x3C]))
        let expected = try #require(ISO8601DateFormatter().date(from: "2026-12-09T13:29:00Z"))
        #expect(InstallExpiryReminders.expirationDate(fromEmbeddedProfile: profile) == expected)

        #expect(InstallExpiryReminders.expirationDate(fromEmbeddedProfile: Data()) == nil)
        #expect(InstallExpiryReminders.expirationDate(
            fromEmbeddedProfile: Data("<?xml version=\"1.0\"?><plist><dict>".utf8)
        ) == nil)
        let withoutExpiry = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict><key>Name</key><string>x</string></dict></plist>
        """.utf8)
        #expect(InstallExpiryReminders.expirationDate(fromEmbeddedProfile: withoutExpiry) == nil)
    }
}
