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
        var notes = sample()
        // Issue #1073: the journal, a recheck day and end days come along.
        notes.issues[1].recheckOn = "2026-12-10"
        notes.agreements[0].until = "2027-01-31"
        notes.decisions[0].until = "2026-12-20"
        notes.journal = [
            CoachNotes.JournalEntry(
                id: "2026-11-24-1", date: "2026-11-24", kind: "session", text: "Squats easy.\nKnee quiet.",
                dayId: "DA100001", issueId: "knee", values: ["pain": 1.5], updatedAt: stamp(24)
            )
        ]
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

    @Test("A version 1 file reads without journal, recheck or end days and is written again as version 2")
    func sr_93a83272_ak_p9tc_readsVersionOne() throws {
        let json = """
        {"format":"capybara.notes","version":1,"updatedAt":"2026-11-25T19:00:00+01:00",
         "issues":[{"id":"knee","title":"Knee","status":"limited","summary":"RPE 7.",
                    "check":"End of block","updatedAt":"2026-11-25T19:00:00+01:00"}],
         "agreements":[{"id":"a","text":"First.","updatedAt":"2026-11-25T19:00:00+01:00"}],
         "decisions":[{"id":"d","date":"2026-11-25","title":"Bike.","updatedAt":"2026-11-25T19:00:00+01:00"}]}
        """
        let notes = try CoachNotes.decode(Data(json.utf8))
        #expect(notes.version == 1)
        #expect(notes.journal.isEmpty)
        #expect(notes.issues.first?.recheckOn == nil)
        #expect(notes.issues.first?.check == "End of block")
        #expect(notes.agreements.first?.until == nil)
        #expect(notes.decisions.first?.until == nil)

        let again = try CoachNotes.decode(notes.encoded(timeZone: calendar.timeZone))
        #expect(again.version == 2)
        #expect(again.issues == notes.issues)
    }

    @Test("Another format or a newer version is refused with its reason")
    func sr_93a83272_ak_mp2v_refusesForeignFiles() {
        let plan = #"{"format":"capybara.plan","version":1,"updatedAt":"2026-11-25T19:00:00+01:00"}"#
        #expect(throws: CoachNotes.ReadError.notANotebook) { _ = try CoachNotes.decode(Data(plan.utf8)) }
        let newer = #"{"format":"capybara.notes","version":3,"updatedAt":"2026-11-25T19:00:00+01:00"}"#
        #expect(throws: CoachNotes.ReadError.unsupported(version: 3)) { _ = try CoachNotes.decode(Data(newer.utf8)) }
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

    @Test("Decisions not in the plan yet come first, each part newest first (#1062)")
    func sr_68c8dcba_ak_wy31_openDecisionsFirst() {
        var notes = sample()
        let today = "2026-11-26"
        #expect(notes.decisionsForDisplay(today: today).map(\.id) == ["d2", "d3", "d1"])
        notes.decisions[notes.decisions.firstIndex { $0.id == "d1" } ?? 0].inPlan = false
        #expect(notes.decisionsForDisplay(today: today).map(\.id) == ["d1", "d2", "d3"])
        notes.decisions[notes.decisions.firstIndex { $0.id == "d3" } ?? 0].inPlan = false
        #expect(notes.decisionsForDisplay(today: today).map(\.id) == ["d3", "d1", "d2"])
    }

    @Test("A decision with inPlan false is marked; true or none is not, and the field round-trips")
    func sr_68c8dcba_ak_h84m_notInPlanMark() throws {
        let open = CoachNotes.Decision(id: "a", date: "2026-12-21", title: "30/15 at 260 W", inPlan: false, updatedAt: stamp(1))
        let done = CoachNotes.Decision(id: "b", date: "2026-12-21", title: "Two rides", inPlan: true, updatedAt: stamp(1))
        let plain = CoachNotes.Decision(id: "c", date: "2026-12-21", title: "Deload", updatedAt: stamp(1))
        #expect(open.isOpenInPlan)
        #expect(!done.isOpenInPlan)
        #expect(!plain.isOpenInPlan)

        var notes = sample()
        notes.decisions = [open, done, plain]
        let back = try CoachNotes.decode(notes.encoded(timeZone: calendar.timeZone))
        #expect(back.decisions.map(\.inPlan) == [false, true, nil])
    }

    @Test("The week lists all seven days, Monday first")
    func sr_68c8dcba_ak_wy31_weekDays() {
        let days = sample().weekDays
        #expect(days.map(\.key) == ["mon", "tue", "wed", "thu", "fri", "sat", "sun"])
        #expect(days.map(\.kind) == [.home, .office, nil, nil, nil, .free, nil])
        #expect(CoachNotes(updatedAt: stamp(1)).weekDays.isEmpty)
    }

    @Test("Changes are what was edited after the last look, journal included; a first look marks nothing")
    func sr_68c8dcba_ak_hz6b_changes() {
        var notes = sample()
        #expect(notes.changes(since: nil).isEmpty)

        let changes = notes.changes(since: stamp(10))
        #expect(changes.issues == ["knee"])
        #expect(changes.week)
        #expect(changes.agreements.isEmpty)
        #expect(changes.decisions == ["d2", "d3"])
        #expect(!changes.preferences)
        #expect(changes.journal.isEmpty)
        #expect(changes.count == 4)

        #expect(notes.changes(since: stamp(26)).isEmpty)

        // Issue #1073: a journal entry written after the last look is a change too.
        notes.journal = [
            CoachNotes.JournalEntry(id: "j1", date: "2026-11-26", text: "Good squat day.", updatedAt: stamp(26, hour: 20))
        ]
        #expect(notes.changes(since: stamp(26)).journal == ["j1"])
        #expect(notes.latestChange == stamp(26, hour: 20))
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

    @Test("The card's headline names the confirmed restrictions and counts the rest")
    func sr_68c8dcba_ak_g3rs_headline() {
        let notes = sample()
        // The knee changed on 25 Nov (recheck 23 Dec), the shoulder on 2 Nov (recheck 30 Nov).
        #expect(notes.headline(lastSeen: stamp(10), today: "2026-11-26", calendar: calendar)
            == CoachNotes.Headline(limited: ["Knee"], watching: 1, toCheck: 0, changes: 4))
        #expect(notes.headline(lastSeen: stamp(10), today: "2026-12-01", calendar: calendar)
            == CoachNotes.Headline(limited: ["Knee"], watching: 0, toCheck: 1, changes: 4))
        // 28 Dec: the shoulder lapsed and counts nowhere, the knee is to check.
        #expect(notes.headline(lastSeen: nil, today: "2026-12-28", calendar: calendar)
            == CoachNotes.Headline(limited: [], watching: 0, toCheck: 1, changes: 0))
    }

    @Test("Complaints to check are listed now and marked, lapsed ones with the past, ended entries last")
    func sr_68c8dcba_ak_gz79_currencyOnThePage() {
        var notes = sample()
        notes.agreements.append(
            CoachNotes.Agreement(id: "short", text: "No long rides in December.", until: "2026-11-30", updatedAt: stamp(5))
        )
        notes.decisions[0].until = "2026-11-30"
        let today = "2026-12-01"
        #expect(notes.issuesRightNow(today: today, calendar: calendar).map(\.id) == ["knee", "shoulder"])
        #expect(notes.unconfirmedIssues(today: today, calendar: calendar).map(\.id) == ["shoulder"])
        #expect(notes.agreementsForDisplay(today: today).map(\.id) == ["sixty", "short"])
        #expect(notes.decisionsForDisplay(today: today).map(\.id) == ["d2", "d3", "d1"])
        #expect(notes.decisionsForDisplay(today: today).last?.hasEnded(today: today) == true)

        // 28 Dec: the shoulder lapsed (recheck 30 Nov + 28 days) and joins the resolved ones by the day
        // it ended, the newest first.
        let later = "2026-12-28"
        #expect(notes.issuesRightNow(today: later, calendar: calendar).map(\.id) == ["knee"])
        #expect(notes.pastIssues(today: later, calendar: calendar).map(\.id) == ["shoulder", "wrist", "elbow"])
    }

    @Test("The journal lists the newest day first, within a day the entry written last")
    func sr_68c8dcba_ak_p23n_journalOrder() {
        var notes = sample()
        notes.journal = [
            CoachNotes.JournalEntry(id: "a", date: "2026-11-20", text: "A", updatedAt: stamp(20)),
            CoachNotes.JournalEntry(id: "b", date: "2026-11-24", text: "B", updatedAt: stamp(24)),
            CoachNotes.JournalEntry(id: "c", date: "2026-11-20", text: "C", updatedAt: stamp(21)),
            CoachNotes.JournalEntry(id: "d", date: "2026-11-22", text: "D", updatedAt: stamp(22))
        ]
        #expect(notes.journalNewestFirst.map(\.id) == ["b", "d", "c", "a"])
    }

    // MARK: - Limits

    @Test("The sample notebook keeps every rule")
    func sr_516c8ec6_ak_hsvj_sampleIsValid() {
        #expect(CoachNotesValidator.problems(in: sample(), calendar: calendar).isEmpty)
    }

    @Test("Empty, over-long and multi-line titles are named; long texts with line breaks pass")
    func sr_516c8ec6_ak_cgvc_textLimits() {
        var notes = sample()
        // Issue #1073: a summary of 5,000 characters over several lines is fine.
        notes.issues[0].summary = String(repeating: "Squats are fine. ", count: 300) + "\nLeg press too."
        notes.agreements[0].text = "Line one\nline two"
        #expect(CoachNotesValidator.problems(in: notes, calendar: calendar).isEmpty)

        notes.issues[1].summary = String(repeating: "a", count: CoachNotesValidator.Limits.text + 1)
        notes.issues[0].title = "  "
        notes.decisions[0].title = "Deadlift\nonce a week."
        notes.preferences?.likes = ["Pause\nbench"]
        let paths = CoachNotesValidator.problems(in: notes, calendar: calendar).map(\.path)
        #expect(paths == [
            "issues › shoulder › title", "issues › knee › summary", "decisions › d1 › title",
            "preferences › likes › Pause\nbench"
        ])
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

    @Test("Dates must be real days; a resolved complaint needs its date and no recheck day, an open one no resolved date")
    func sr_516c8ec6_ak_cgvc_dateRules() {
        var notes = sample()
        notes.issues[1].since = "12.11.2026"
        notes.issues[2].resolvedOn = nil
        notes.issues[0].resolvedOn = "2026-10-01"
        notes.issues[0].recheckOn = "2026-12-40"
        notes.issues[3].recheckOn = "2026-12-01"
        notes.decisions[0].date = "2026-13-01"
        notes.decisions[1].until = "soon"
        notes.agreements[0].until = "2026-02-29"
        let paths = CoachNotesValidator.problems(in: notes, calendar: calendar).map(\.path)
        #expect(paths == [
            "issues › shoulder › recheckOn", "issues › shoulder › resolvedOn", "issues › knee › since",
            "issues › elbow › resolvedOn", "issues › wrist › recheckOn", "agreements › sixty › until",
            "decisions › d1 › date", "decisions › d2 › until"
        ])
    }

    @Test("Each section has a technical ceiling")
    func sr_516c8ec6_ak_cgvc_countLimits() {
        typealias Limits = CoachNotesValidator.Limits
        var notes = sample()
        // Issue #1073: many open complaints and agreements are no longer a problem by themselves.
        notes.issues = (0..<20).map { issue("open-\($0)", .watch) }
        notes.agreements = (0..<20).map {
            CoachNotes.Agreement(id: "a\($0)", text: "Rule \($0).", updatedAt: stamp(1))
        }
        #expect(CoachNotesValidator.problems(in: notes, calendar: calendar).isEmpty)

        notes.issues = (0...Limits.issues).map { issue("open-\($0)", .watch) }
        notes.agreements = (0...Limits.agreements).map {
            CoachNotes.Agreement(id: "a\($0)", text: "Rule \($0).", updatedAt: stamp(1))
        }
        notes.preferences = CoachNotes.Preferences(
            likes: (0...Limits.preferencesPerList).map { "Lift \($0)" }, avoids: ["Dips", "dips"], updatedAt: stamp(1)
        )
        notes.journal = (0...Limits.journal).map {
            CoachNotes.JournalEntry(id: "j\($0)", date: "2026-11-20", text: "Note.", updatedAt: stamp(20))
        }
        let paths = CoachNotesValidator.problems(in: notes, calendar: calendar).map(\.path)
        #expect(paths == ["issues", "agreements", "preferences › likes", "preferences › avoids › dips", "journal"])
    }

    @Test("Journal entries need a text and a real day; kinds, references and figure names are keys")
    func sr_516c8ec6_ak_g8qn_journalRules() {
        var notes = sample()
        notes.journal = [
            CoachNotes.JournalEntry(
                id: "fine", date: "2026-11-24", kind: "session", text: "Squats easy.\nKnee quiet.",
                dayId: "DA100001-0000-4000-8000-000000000001", issueId: "knee", values: ["pain": 1, "sleep": 4],
                updatedAt: stamp(24)
            ),
            CoachNotes.JournalEntry(id: "empty", date: "2026-11-31", text: " ", updatedAt: stamp(24)),
            CoachNotes.JournalEntry(
                id: "keys", date: "2026-11-24", kind: "Long Ride", text: "x", issueId: "Left Knee",
                values: ["Pain Level": 2, "rpe": .nan], updatedAt: stamp(24)
            ),
            CoachNotes.JournalEntry(
                id: "many", date: "2026-11-24", text: "x",
                values: Dictionary(uniqueKeysWithValues: (0...20).map { ("v\($0)", Double($0)) }), updatedAt: stamp(24)
            )
        ]
        let paths = CoachNotesValidator.problems(in: notes, calendar: calendar).map(\.path)
        #expect(paths == [
            "journal › empty › date", "journal › empty › text", "journal › keys › kind", "journal › keys › issueId",
            "journal › keys › values › Pain Level", "journal › keys › values › rpe", "journal › many › values"
        ])
    }
}
