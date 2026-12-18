import Foundation
import Testing
import CapybaraDesignTokens

/// Issue #962: what the "This week" widget reads from its snapshot, and the file it reads.
struct WeekSnapshotTests {

    /// A fixed UTC Gregorian calendar so weekday math never depends on the test machine.
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    /// Monday, 14 Dec 2026, 00:00 UTC, plus `days` and `hour`.
    private func date(_ days: Int, hour: Int = 0) -> Date {
        let monday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 14)) ?? Date()
        return calendar.date(byAdding: DateComponents(day: days, hour: hour), to: monday) ?? monday
    }

    private func session(
        _ days: Int, ride: Bool = false, _ status: WeekSnapshot.Status = .planned,
        title: String = "Strength", minute: Int? = nil
    ) -> WeekSnapshot.Session {
        WeekSnapshot.Session(day: date(days), isRide: ride, status: status, title: title, startMinute: minute)
    }

    private func snapshot(_ sessions: [WeekSnapshot.Session], theme: String? = "lavender") -> WeekSnapshot {
        WeekSnapshot(themeRawValue: theme, weekStart: date(0), sessions: sessions)
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("WeekSnapshotTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // MARK: - The week

    @Test("A day done and skipped reads done; a day only skipped reads skipped")
    func sr_1e8eb9_ak_hzp9_doneWinsOverSkipped() {
        let week = snapshot([
            session(0, .done), session(0, ride: true, .skipped),
            session(1, ride: true, .skipped)
        ]).week(at: date(2, hour: 9), calendar: calendar)
        #expect(week[0].mark == .done(isRide: false))
        #expect(week[1].mark == .skipped(isRide: true))
        #expect(week[2].mark == .rest)
    }

    @Test("After the Monday midnight the widget shows the new week from the snapshot")
    func sr_1e8eb9_ak_w0q0_newWeekAfterMidnight() {
        // Written on Sunday the 20th: this week and the next.
        let written = snapshot([
            session(6, .done), session(7, ride: true, title: "Endurance"), session(9)
        ])
        let sunday = written.week(at: date(6, hour: 20), calendar: calendar)
        #expect(sunday[6].isToday)
        #expect(sunday[6].mark == .done(isRide: false))
        let monday = written.week(at: date(7, hour: 0), calendar: calendar)
        #expect(monday.map(\.date) == (7..<14).map { date($0) })
        #expect(monday[0].isToday)
        #expect(monday[0].mark == .planned(isRide: true))
        #expect(monday[2].mark == .planned(isRide: false))
        #expect(monday.filter(\.isToday).count == 1)
        #expect(written.nextSession(at: date(7, hour: 0), calendar: calendar)?.title == "Endurance")
        // The widget's next entry is that midnight.
        #expect(WeekSnapshot.nextMidnight(after: date(6, hour: 20), calendar: calendar) == date(7))
    }

    @Test("The widget draws in the scheme the snapshot names, else in Lavender")
    func sr_1e8eb9_ak_j6q6_schemeOrLavender() {
        #expect(snapshot([], theme: "fjord").theme == .fjord)
        #expect(snapshot([], theme: nil).theme == .lavender)
        #expect(snapshot([], theme: "sunset").theme == .lavender)
    }

    @Test("Only the widget's own link opens Today")
    func sr_1e8eb9_ak_gjck_todayLink() throws {
        let link = try #require(WeekSnapshot.todayURL)
        let otherTab = try #require(URL(string: "capybara://plan"))
        let web = try #require(URL(string: "https://example.com/today"))
        #expect(WeekSnapshot.isTodayLink(link))
        #expect(!WeekSnapshot.isTodayLink(otherTab))
        #expect(!WeekSnapshot.isTodayLink(web))
        #expect(!WeekSnapshot.isTodayLink(URL(fileURLWithPath: "/tmp/today.capyplan")))
    }

    @Test("The next session is the earliest still to do from today on, by start time")
    func sr_1e8eb9_ak_frgk_nextSessionByDayAndTime() {
        let written = snapshot([
            session(0, .done), session(1),                             // Tuesday missed
            session(3, ride: true, title: "Threshold", minute: 18 * 60),
            session(3, title: "Strength", minute: 7 * 60),
            session(4)
        ])
        let next = written.nextSession(at: date(2, hour: 9), calendar: calendar)
        #expect(next?.title == "Strength")
        #expect(next?.startMinute == 7 * 60)
        #expect(written.nextSession(at: date(5), calendar: calendar) == nil)
    }

    // MARK: - The file

    @Test("The written snapshot reads back the same from its folder")
    func sr_22bb4a_ak_h0tr_roundTrip() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let written = snapshot(
            [session(0, .done), session(3, ride: true, title: "Threshold", minute: 1_080)], theme: "moss"
        )
        #expect(try WeekSnapshotFile.write(written, to: folder))
        #expect(WeekSnapshotFile.read(from: folder) == written)
        #expect(WeekSnapshotFile.url(in: folder).lastPathComponent == WeekSnapshot.fileName)
    }

    @Test("The same week isn't written again")
    func sr_22bb4a_ak_f5d7_unchangedWeekIsNotWritten() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let written = snapshot([session(1), session(2, ride: true, .done, title: "Ride")])
        #expect(try WeekSnapshotFile.write(written, to: folder))
        let before = try Data(contentsOf: WeekSnapshotFile.url(in: folder))
        #expect(try WeekSnapshotFile.write(written, to: folder) == false)
        #expect(try Data(contentsOf: WeekSnapshotFile.url(in: folder)) == before)
        var changed = written
        changed.sessions[0].status = .done
        #expect(try WeekSnapshotFile.write(changed, to: folder))
    }

    @Test("The file holds only days, kinds, states, titles, start times and the scheme")
    func sr_22bb4a_ak_n8tm_onlyTheWeeksFacts() throws {
        let data = try snapshot([session(3, ride: true, title: "Threshold", minute: 1_080)]).encoded()
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["version", "themeRawValue", "weekStart", "sessions"])
        let sessions = try #require(object["sessions"] as? [[String: Any]])
        #expect(Set(sessions[0].keys) == ["day", "isRide", "status", "title", "startMinute"])
    }

    @Test("A file of another version or damaged reads as no snapshot")
    func sr_22bb4a_ak_h0tr_otherVersionReadsAsNone() throws {
        let other = WeekSnapshot(themeRawValue: nil, weekStart: date(0), sessions: [], version: 99)
        #expect(WeekSnapshot.decode(try other.encoded()) == nil)
        #expect(WeekSnapshot.decode(Data("{".utf8)) == nil)
    }
}
