import Testing
import Foundation
@testable import CapybaraTraining

/// Issue #1073: notebook entries that stop counting by themselves.
@Suite("CoachNotes currency")
struct CoachNotesCurrencyTests {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .gmt
        return calendar
    }

    private func stamp(_ month: Int, _ day: Int, hour: Int = 12, minute: Int = 0, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))
            ?? Date(timeIntervalSince1970: 0)
    }

    private func issue(
        _ id: String, _ status: CoachNotes.IssueStatus = .limited, recheckOn: String? = nil,
        resolvedOn: String? = nil, updated: Date
    ) -> CoachNotes.Issue {
        CoachNotes.Issue(
            id: id, title: id, status: status, summary: "x", recheckOn: recheckOn, resolvedOn: resolvedOn,
            updatedAt: updated
        )
    }

    @Test("An open complaint is current before its recheck day, unconfirmed from it, lapsed 28 days later")
    func sr_fea6de4a_ak_yfyx_states() {
        let knee = issue("knee", recheckOn: "2026-12-10", updated: stamp(11, 20))
        #expect(knee.currency(today: "2026-12-09", calendar: calendar) == .current)
        #expect(knee.currency(today: "2026-12-10", calendar: calendar) == .unconfirmed)
        #expect(knee.currency(today: "2027-01-06", calendar: calendar) == .unconfirmed)
        #expect(knee.currency(today: "2027-01-07", calendar: calendar) == .lapsed)
        #expect(knee.lapseDay(calendar: calendar) == "2027-01-07")

        let back = issue("back", .resolved, resolvedOn: "2026-12-01", updated: stamp(12, 1))
        for day in ["2026-11-01", "2026-12-10", "2027-06-01"] {
            #expect(back.currency(today: day, calendar: calendar) == .resolved)
        }
        #expect(back.lapseDay(calendar: calendar) == nil)
    }

    @Test("Without a usable recheck day, 28 days after the last change count, also across summer time")
    func sr_fea6de4a_ak_nhss_defaultRecheck() {
        // 23:30 on 10 March: counting 28 × 24 hours would land on 8 April after the clocks go forward.
        let late = stamp(3, 10, hour: 23, minute: 30, year: 2027)
        #expect(issue("knee", updated: late).recheckDay(calendar: calendar) == "2027-04-07")
        #expect(issue("knee", recheckOn: "2027-02-30", updated: late).recheckDay(calendar: calendar) == "2027-04-07")
        #expect(issue("knee", recheckOn: "2027-03-20", updated: late).recheckDay(calendar: calendar) == "2027-03-20")
        // The day of the change is the athlete's: 00:30 in Berlin is still the previous day in UTC.
        let earlyMorning = stamp(12, 1, hour: 0, minute: 30)
        #expect(issue("knee", updated: earlyMorning).recheckDay(calendar: calendar) == "2026-12-29")
    }

    @Test("A resolved complaint stays in view 28 days after it was resolved, else after its last change")
    func sr_fea6de4a_ak_tftz_resolvedInView() {
        let resolved = issue("back", .resolved, resolvedOn: "2026-12-01", updated: stamp(12, 5))
        let notes = CoachNotes(updatedAt: stamp(12, 5), issues: [resolved])
        #expect(notes.current(today: "2026-12-28", calendar: calendar).issues.map(\.id) == ["back"])
        #expect(notes.current(today: "2026-12-29", calendar: calendar).issues.isEmpty)

        let undated = issue("wrist", .resolved, updated: stamp(12, 5))
        #expect(undated.isInView(today: "2027-01-01", calendar: calendar))
        #expect(!undated.isInView(today: "2027-01-02", calendar: calendar))
        // Lapsed complaints are out of view, unconfirmed ones in it.
        #expect(!issue("knee", recheckOn: "2026-11-01", updated: stamp(10, 1)).isInView(today: "2026-11-29", calendar: calendar))
        #expect(issue("knee", recheckOn: "2026-11-01", updated: stamp(10, 1)).isInView(today: "2026-11-28", calendar: calendar))
    }

    @Test("Agreements and decisions stop counting after their end day; without one they hold")
    func sr_fea6de4a_ak_dycq_endDays() {
        let notes = CoachNotes(
            updatedAt: stamp(12, 1),
            agreements: [
                CoachNotes.Agreement(id: "short", text: "No long rides.", until: "2026-12-20", updatedAt: stamp(12, 1)),
                CoachNotes.Agreement(id: "always", text: "60 minutes at most.", updatedAt: stamp(12, 1))
            ],
            decisions: [
                CoachNotes.Decision(id: "block", date: "2026-12-01", title: "Bench +2.5 kg in week 3.", until: "2026-12-20",
                                    updatedAt: stamp(12, 1)),
                CoachNotes.Decision(id: "bike", date: "2026-12-01", title: "Build the bike.", updatedAt: stamp(12, 1))
            ]
        )
        let onTheDay = notes.current(today: "2026-12-20", calendar: calendar)
        #expect(onTheDay.agreements.map(\.id) == ["short", "always"])
        #expect(onTheDay.decisions.map(\.id) == ["block", "bike"])
        let after = notes.current(today: "2026-12-21", calendar: calendar)
        #expect(after.agreements.map(\.id) == ["always"])
        #expect(after.decisions.map(\.id) == ["bike"])
    }

    @Test("The journal's default view holds its last 56 days or starts at a given day; week and preferences stay")
    func sr_fea6de4a_ak_rs90_journalWindow() {
        let days = ["2026-09-01", "2026-10-26", "2026-10-27", "2026-12-20"]
        let notes = CoachNotes(
            updatedAt: stamp(12, 20),
            week: CoachNotes.Week(days: ["mon": .home], updatedAt: stamp(1, 5)),
            preferences: CoachNotes.Preferences(likes: ["Pause bench"], updatedAt: stamp(1, 5)),
            journal: days.enumerated().map {
                CoachNotes.JournalEntry(id: "j\($0.offset)", date: $0.element, text: "x", updatedAt: stamp(12, 20))
            }
        )
        #expect(CoachNotes.journalStart(today: "2026-12-21", calendar: calendar) == "2026-10-26")
        let current = notes.current(today: "2026-12-21", calendar: calendar)
        #expect(current.journal.map(\.date) == ["2026-10-26", "2026-10-27", "2026-12-20"])
        #expect(current.week == notes.week)
        #expect(current.preferences == notes.preferences)
        let further = notes.current(today: "2026-12-21", calendar: calendar, journalFrom: "2026-09-01")
        #expect(further.journal.count == 4)
    }

    @Test("Unconfirmed and recently lapsed complaints are found; the newest journal day, of a kind too")
    func sr_fea6de4a_ak_j0hb_lookups() {
        let notes = CoachNotes(
            updatedAt: stamp(12, 21),
            issues: [
                issue("current", recheckOn: "2026-12-30", updated: stamp(12, 15)),
                issue("due", .watch, recheckOn: "2026-12-21", updated: stamp(12, 1)),
                issue("just-lapsed", recheckOn: "2026-11-20", updated: stamp(11, 1)),
                issue("long-lapsed", recheckOn: "2026-10-01", updated: stamp(9, 1)),
                issue("over", .resolved, resolvedOn: "2026-12-20", updated: stamp(12, 20))
            ],
            journal: [
                CoachNotes.JournalEntry(id: "a", date: "2026-12-19", kind: "session", text: "x", updatedAt: stamp(12, 19)),
                CoachNotes.JournalEntry(id: "b", date: "2026-12-20", kind: "week", text: "x", updatedAt: stamp(12, 20)),
                CoachNotes.JournalEntry(id: "c", date: "2026-12-14", kind: "session", text: "x", updatedAt: stamp(12, 21))
            ]
        )
        let today = "2026-12-21"
        #expect(notes.unconfirmedIssues(today: today, calendar: calendar).map(\.id) == ["due"])
        // "just-lapsed" lapsed on 18 Dec, "long-lapsed" on 29 Oct.
        #expect(notes.recentlyLapsedIssues(today: today, calendar: calendar).map(\.id) == ["just-lapsed"])
        #expect(notes.latestJournalDay() == "2026-12-20")
        #expect(notes.latestJournalDay(kind: "session") == "2026-12-19")
        #expect(notes.latestJournalDay(kind: "pain") == nil)
    }
}
