import Testing
import Foundation
@testable import CapybaraTraining

/// Issue #662: the coach notebook file, its limits and what the page derives from it.
@Suite("CoachNotes")
struct CoachNotesTests {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .gmt
        return calendar
    }

    private func stamp(_ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour)) ?? Date(timeIntervalSince1970: 0)
    }

    private func issue(
        _ id: String, _ status: CoachNotes.IssueStatus, since: String? = nil, resolvedOn: String? = nil,
        updated day: Int = 1
    ) -> CoachNotes.Issue {
        CoachNotes.Issue(
            id: id, title: id.capitalized, status: status, summary: "Squats up to RPE 7.", since: since,
            resolvedOn: resolvedOn, updatedAt: stamp(day)
        )
    }

    private func sample() -> CoachNotes {
        CoachNotes(
            athleteId: UUID(uuidString: "7F3C0000-0000-0000-0000-000000000001"),
            updatedAt: stamp(25),
            issues: [
                issue("shoulder", .watch, since: "2026-09-01", updated: 2),
                issue("knee", .limited, since: "2026-11-12", updated: 25),
                issue("elbow", .resolved, since: "2026-03-01", resolvedOn: "2026-05-10", updated: 3),
                issue("wrist", .resolved, since: "2026-01-01", resolvedOn: "2026-08-02", updated: 4)
            ],
            week: CoachNotes.Week(
                days: ["mon": .home, "tue": .office, "sat": .free], note: "Office days stay short.",
                updatedAt: stamp(20)
            ),
            agreements: [
                CoachNotes.Agreement(id: "sixty", text: "Strength sessions take 60 minutes at most.", updatedAt: stamp(5))
            ],
            decisions: [
                CoachNotes.Decision(id: "d1", date: "2026-09-04", title: "Deadlift once a week.", updatedAt: stamp(1)),
                CoachNotes.Decision(id: "d2", date: "2026-11-25", title: "Next block builds the bike.", updatedAt: stamp(25)),
                CoachNotes.Decision(id: "d3", date: "2026-11-25", title: "Bench stays twice a week.", updatedAt: stamp(25))
            ],
            preferences: CoachNotes.Preferences(likes: ["Pause bench"], avoids: ["Dips"], updatedAt: stamp(6))
        )
    }

    // MARK: - File

    @Test("A notebook survives writing and reading unchanged")
    func sr_93a83272_ak_y1qn_roundTrips() throws {
        let notes = sample()
        let data = try notes.encoded(timeZone: calendar.timeZone)
        #expect(try CoachNotes.decode(data) == notes)
    }

    @Test("A minimal file reads as an empty notebook")
    func sr_93a83272_ak_y1qn_readsMinimalFile() throws {
        let json = #"{"format":"capybara.notes","version":1,"updatedAt":"2026-11-25T19:00:00+01:00"}"#
        let notes = try CoachNotes.decode(Data(json.utf8))
        #expect(notes.isEmpty)
        #expect(notes.athleteId == nil)
    }

    @Test("Unknown status and weekday values fall back instead of failing the file")
    func sr_93a83272_ak_y1qn_readsUnknownValuesLeniently() throws {
        let json = """
        {"format":"capybara.notes","version":1,"updatedAt":"2026-11-25T19:00:00+01:00",
         "issues":[{"id":"knee","title":"Knee","status":"flaring","summary":"x",
                    "updatedAt":"2026-11-25T19:00:00+01:00"}],
         "week":{"days":{"mon":"night-shift","xyz":"home","tue":"home"},
                 "updatedAt":"2026-11-25T19:00:00+01:00"}}
        """
        let notes = try CoachNotes.decode(Data(json.utf8))
        #expect(notes.issues.first?.status == .watch)
        #expect(notes.week?.days == ["mon": .other, "tue": .home])
    }

    @Test("An entry that can't be read or repeats an id is left out, the rest stays")
    func sr_93a83272_ak_y1qn_skipsBrokenEntries() throws {
        let json = """
        {"format":"capybara.notes","version":1,"updatedAt":"2026-11-25T19:00:00+01:00",
         "agreements":[{"id":"a","text":"First.","updatedAt":"2026-11-25T19:00:00+01:00"},
                       {"id":"b","text":"No stamp."},
                       {"id":"a","text":"Same id again.","updatedAt":"2026-11-25T19:00:00+01:00"},
                       {"id":"c","text":"Third.","updatedAt":"2026-11-25T19:00:00+01:00"}],
         "week":{"days":{"mon":"home"}},
         "preferences":{"likes":["Dips","dips","Rows"],"updatedAt":"2026-11-25T19:00:00+01:00"}}
        """
        let notes = try CoachNotes.decode(Data(json.utf8))
        #expect(notes.agreements.map(\.id) == ["a", "c"])
        #expect(notes.agreements.first?.text == "First.")
        #expect(notes.week == nil)
        #expect(notes.preferences?.likes == ["Dips", "Rows"])
    }

    @Test("Another format or a newer version is refused with its reason")
    func sr_93a83272_ak_mp2v_refusesForeignFiles() {
        let plan = #"{"format":"capybara.plan","version":1,"updatedAt":"2026-11-25T19:00:00+01:00"}"#
        #expect(throws: CoachNotes.ReadError.notANotebook) { _ = try CoachNotes.decode(Data(plan.utf8)) }
        let newer = #"{"format":"capybara.notes","version":2,"updatedAt":"2026-11-25T19:00:00+01:00"}"#
        #expect(throws: CoachNotes.ReadError.unsupported(version: 2)) { _ = try CoachNotes.decode(Data(newer.utf8)) }
    }

    @Test("Calendar days parse and print without a time zone shifting them")
    func sr_93a83272_ak_mp2v_calendarDays() {
        let date = CoachNotes.date(fromDay: "2026-11-12", calendar: calendar)
        #expect(date.map { CoachNotes.day(from: $0, calendar: calendar) } == "2026-11-12")
        #expect(CoachNotes.date(fromDay: "2026-02-30", calendar: calendar) == nil)
        #expect(CoachNotes.date(fromDay: "12.11.2026", calendar: calendar) == nil)
        #expect(CoachNotes.date(fromDay: "2026-1-2", calendar: calendar) == nil)
    }

    @Test("The notebook file lies in Coach/ of the athlete's folder")
    func sr_93a83272_ak_y1qn_folderPath() {
        let folder = URL(fileURLWithPath: "/tmp/exchange", isDirectory: true)
        let file = InterchangeFolderLayout.coachNotesFile(in: folder)
        #expect(file.path(percentEncoded: false).hasSuffix("/exchange/Coach/coach-notes.json"))
    }

    // MARK: - Page

    @Test("Open complaints come restrictions first, resolved ones newest first")
    func sr_68c8dcba_ak_wy31_ordersIssues() {
        let notes = sample()
        #expect(notes.openIssues.map(\.id) == ["knee", "shoulder"])
        #expect(notes.resolvedIssues.map(\.id) == ["wrist", "elbow"])
    }

    @Test("Decisions come newest first and keep the file's order within a day")
    func sr_68c8dcba_ak_wy31_ordersDecisions() {
        #expect(sample().decisionsNewestFirst.map(\.id) == ["d2", "d3", "d1"])
    }

    @Test("The week lists all seven days, Monday first")
    func sr_68c8dcba_ak_wy31_weekDays() {
        let days = sample().weekDays
        #expect(days.map(\.key) == ["mon", "tue", "wed", "thu", "fri", "sat", "sun"])
        #expect(days.map(\.kind) == [.home, .office, nil, nil, nil, .free, nil])
        #expect(CoachNotes(updatedAt: stamp(1)).weekDays.isEmpty)
    }

    @Test("Changes are what was edited after the last look; a first look marks nothing")
    func sr_68c8dcba_ak_hz6b_changes() {
        let notes = sample()
        #expect(notes.changes(since: nil).isEmpty)

        let changes = notes.changes(since: stamp(10))
        #expect(changes.issues == ["knee"])
        #expect(changes.week)
        #expect(changes.agreements.isEmpty)
        #expect(changes.decisions == ["d2", "d3"])
        #expect(!changes.preferences)
        #expect(changes.count == 4)

        #expect(notes.changes(since: stamp(26)).isEmpty)
    }

    @Test("Seen means the newest stamp in the notebook, so a later edit always counts")
    func sr_68c8dcba_ak_hz6b_latestChange() {
        var notes = sample()
        #expect(notes.latestChange == stamp(25))
        #expect(notes.changes(since: notes.latestChange).isEmpty)

        notes.agreements[0].updatedAt = stamp(25, hour: 13)
        #expect(notes.changes(since: stamp(25)).agreements == ["sixty"])
        #expect(CoachNotes(updatedAt: stamp(3)).latestChange == stamp(3))
    }

    @Test("The card's headline names the restrictions and counts the rest")
    func sr_68c8dcba_ak_g3rs_headline() {
        let headline = sample().headline(lastSeen: stamp(10))
        #expect(headline == CoachNotes.Headline(limited: ["Knee"], watching: 1, changes: 4))
    }

    // MARK: - Limits

    @Test("The sample notebook keeps every rule")
    func sr_516c8ec6_ak_hsvj_sampleIsValid() {
        #expect(CoachNotesValidator.problems(in: sample(), calendar: calendar).isEmpty)
    }

    @Test("Too long, empty and multi-line texts are named with their place")
    func sr_516c8ec6_ak_cgvc_textLimits() {
        var notes = sample()
        notes.issues[1].summary = String(repeating: "a", count: CoachNotesValidator.Limits.issueSummary + 1)
        notes.issues[0].title = "  "
        notes.agreements[0].text = "Line one\nline two"
        let paths = CoachNotesValidator.problems(in: notes, calendar: calendar).map(\.path)
        #expect(paths == ["issues › shoulder › title", "issues › knee › summary", "agreements › sixty › text"])
    }

    @Test("Ids are lowercase keys and unique within their section")
    func sr_516c8ec6_ak_cgvc_idRules() {
        #expect(CoachNotesValidator.isValidID("left-knee-2"))
        #expect(!CoachNotesValidator.isValidID("Left Knee"))
        #expect(!CoachNotesValidator.isValidID(""))
        #expect(!CoachNotesValidator.isValidID(String(repeating: "a", count: 41)))

        var notes = sample()
        notes.decisions[1].id = "d1"
        let problems = CoachNotesValidator.problems(in: notes, calendar: calendar)
        #expect(problems.map(\.path) == ["decisions › d1"])
    }

    @Test("Dates must be real days; a resolved complaint needs its date, an open one has none")
    func sr_516c8ec6_ak_cgvc_dateRules() {
        var notes = sample()
        notes.issues[1].since = "12.11.2026"
        notes.issues[2].resolvedOn = nil
        notes.issues[0].resolvedOn = "2026-10-01"
        notes.decisions[0].date = "2026-13-01"
        let paths = CoachNotesValidator.problems(in: notes, calendar: calendar).map(\.path)
        #expect(paths == [
            "issues › shoulder › resolvedOn", "issues › knee › since", "issues › elbow › resolvedOn",
            "decisions › d1 › date"
        ])
    }

    @Test("Each section has a ceiling")
    func sr_516c8ec6_ak_cgvc_countLimits() {
        var notes = sample()
        notes.issues = (0..<6).map { issue("open-\($0)", .watch) }
        notes.agreements = (0..<9).map {
            CoachNotes.Agreement(id: "a\($0)", text: "Rule \($0).", updatedAt: stamp(1))
        }
        notes.preferences = CoachNotes.Preferences(
            likes: (0..<9).map { "Lift \($0)" }, avoids: ["Dips", "dips"], updatedAt: stamp(1)
        )
        let paths = CoachNotesValidator.problems(in: notes, calendar: calendar).map(\.path)
        #expect(paths == ["issues", "agreements", "preferences › likes", "preferences › avoids › dips"])
    }
}
