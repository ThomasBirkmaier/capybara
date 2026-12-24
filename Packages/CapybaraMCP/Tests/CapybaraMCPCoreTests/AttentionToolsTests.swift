import CapybaraMCPCore
import Foundation
import Testing

/// Issue #1072: `export_status` › `attention`, what a coach would bring up now. "Now" is the
/// fixture's Thursday 2026-11-05; the running block trained Monday 2026-11-02 (squat as planned,
/// lat pulldown one of two sets) and plans Monday 2026-11-09.
@Suite("Points a coach would bring up (#1072)")
struct AttentionToolsTests {
    private static let ownID = "0B7E1C5A-2D4F-4E8A-9C3B-6A1D2E3F4A01"
    private static let trainedDayID = "DA100001-0000-4000-8000-000000000001"

    /// The attention items of `export_status`.
    private static func items(_ tools: CapybaraTools) throws -> [JSONValue] {
        let status = try tools.call("export_status", arguments: [:])
        guard case .array(let items)? = status["attention"]?["items"] else { return [] }
        return items
    }

    private static func texts(_ items: [JSONValue], kind: String) -> [String] {
        items.filter { $0["kind"]?.stringValue == kind }.compactMap { $0["text"]?.stringValue }
    }

    /// Replaces text in the context file of `folder`.
    private static func editContext(_ folder: URL, _ edits: [(String, String)]) throws {
        let url = ExchangeFixture.contextFile(in: folder)
        var text = try String(contentsOf: url, encoding: .utf8)
        for (old, new) in edits {
            #expect(text.contains(old), "the fixture has no \(old)")
            text = text.replacingOccurrences(of: old, with: new)
        }
        try Data(text.utf8).write(to: url)
    }

    /// Writes a notebook (format `capybara.notes` 2) with these sections into `folder`.
    private static func writeNotes(
        _ folder: URL, issues: String = "", decisions: String = "", journal: String = ""
    ) throws {
        let text = #"""
        {"format":"capybara.notes","version":2,"athleteId":"\#(ownID)","updatedAt":"2026-11-01T10:00:00.000+01:00",
         "issues":[\#(issues)],"agreements":[],"decisions":[\#(decisions)],"journal":[\#(journal)]}
        """#
        let coach = folder.appending(path: "Coach", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: coach, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: coach.appending(path: "coach-notes.json"))
    }

    private static func journal(_ id: String, date: String, kind: String, dayId: String? = nil) -> String {
        let day = dayId.map { #","dayId":"\#($0)""# } ?? ""
        return #"{"id":"\#(id)","date":"\#(date)","kind":"\#(kind)","text":"Noted.""#
            + day + #","updatedAt":"\#(date)T20:00:00.000+01:00"}"#
    }

    private static func decision(_ id: String) -> String {
        #"{"id":"\#(id)","date":"2026-11-01","title":"Decision \#(id)","inPlan":false,"#
            + #""updatedAt":"2026-11-01T10:00:00.000+01:00"}"#
    }

    /// The focus section of `FocusToolsTests`, applied on `appliedAt`, or without a focus.
    private static func focusSection(appliedAt: String?) -> String {
        let current = appliedAt.map { day in
            #""current":{"appliedAt":"\#(day)T10:00:00.000+01:00","createdBy":"Claude","#
                + #""focus":{"lifts":[{"exerciseId":"\#(ExchangeFixture.squatID)","stance":"build"}],"weekly":[]}},"#
        } ?? ""
        return #""focus":{"# + current + #""standing":[{"exerciseId":"\#(ExchangeFixture.squatID)","#
            + #""name":"Squat","unit":"kg","now":180.1}],"weeks":[]},"#
    }

    // MARK: - Focus

    @Test("A missing focus is named, and a focus 16 weeks old but not one 15 weeks old")
    func sr_5200117c_ak_fg9h_focus() throws {
        func focusTexts(_ appliedAt: String?) throws -> [String] {
            let folder = try ExchangeFixture.makeFolder()
            try Self.editContext(folder, [(#""blocks":["#, Self.focusSection(appliedAt: appliedAt) + #""blocks":["#)])
            return Self.texts(try Self.items(ExchangeFixture.tools(folder: folder)), kind: "focus")
        }
        #expect(try focusTexts(nil).first?.contains("No focus set") == true)
        // 2026-07-16 is 112 days (16 weeks) before the fixture's Thursday, 2026-07-23 105 days.
        #expect(try focusTexts("2026-07-16").first?.contains("unchanged for 16 weeks") == true)
        #expect(try focusTexts("2026-07-23").isEmpty)
        // An export without a focus section has nothing to say about it.
        #expect(Self.texts(try Self.items(ExchangeFixture.tools(folder: ExchangeFixture.makeFolder())), kind: "focus")
            .isEmpty)
    }

    // MARK: - Complaints

    @Test("A complaint past its re-check day and a lapsed one are named, a current one is not")
    func sr_5200117c_ak_cwq3_complaints() throws {
        let folder = try ExchangeFixture.makeFolder()
        func issue(_ id: String, recheckOn: String) -> String {
            #"{"id":"\#(id)","title":"\#(id)","status":"watch","summary":"Watch it.","recheckOn":"\#(recheckOn)","#
                + #""updatedAt":"2026-09-01T10:00:00.000+02:00"}"#
        }
        try Self.writeNotes(folder, issues: [
            issue("shoulder", recheckOn: "2026-11-04"),
            issue("elbow", recheckOn: "2026-09-20"),
            issue("knee", recheckOn: "2026-11-20")
        ].joined(separator: ","))
        let texts = Self.texts(try Self.items(ExchangeFixture.tools(folder: folder)), kind: "issue")
        #expect(texts.count == 2)
        #expect(texts.contains { $0.contains("\"shoulder\" is due for a re-check") })
        #expect(texts.contains { $0.contains("\"elbow\" lapsed") })
        #expect(!texts.contains { $0.contains("knee") })
    }

    // MARK: - Sessions

    @Test("Sessions off their plan are named with what differs; one that went as planned is not")
    func sr_5200117c_ak_fbht_sessions() throws {
        // The fixture's Monday: lat pulldown one of two sets.
        let base = ExchangeFixture.tools(folder: try ExchangeFixture.makeFolder())
        let fewer = Self.texts(try Self.items(base), kind: "session")
        #expect(fewer.count == 1)
        #expect(fewer.first?.contains("Lat Pulldown 1 of 2 sets") == true)
        #expect(fewer.first?.contains("Strength day on Mon 2026-11-02: ") == true)

        let asPlanned = #"[1,10,60,8,null,1000,0]"#
        let planned = try ExchangeFixture.makeFolder()
        try Self.editContext(planned, [(#"[1,null,null,null,null,null,1]"#, asPlanned)])
        #expect(Self.texts(try Self.items(ExchangeFixture.tools(folder: planned)), kind: "session").isEmpty)

        let harder = try ExchangeFixture.makeFolder()
        try Self.editContext(harder, [
            (#"[1,null,null,null,null,null,1]"#, asPlanned),
            (#"[0,5,140,7.5,null,412,0]"#, #"[0,5,140,8.5,null,412,0]"#)
        ])
        let harderTexts = Self.texts(try Self.items(ExchangeFixture.tools(folder: harder)), kind: "session")
        #expect(harderTexts.first?.contains("Squat first set RPE +1 over plan") == true)

        let skipped = try ExchangeFixture.makeFolder()
        try Self.editContext(skipped, [(#""status":"completed","note":"Knee"#, #""status":"skipped","note":"Knee"#)])
        #expect(Self.texts(try Self.items(ExchangeFixture.tools(folder: skipped)), kind: "session").first?
            .contains("skipped") == true)

        // A ride braked by the heart rate (the ride fixture's 2026-10-08), two days later.
        var rides = ExchangeFixture.tools(folder: try RideHistoryToolTests.makeFolder())
        rides.now = { ExchangeDates.parse("2026-10-10T12:00:00.000+02:00") ?? Date() }
        // The planned Monday 2026-11-09, a day later with nothing logged.
        var missed = ExchangeFixture.tools(folder: try ExchangeFixture.makeFolder())
        missed.now = { ExchangeDates.parse("2026-11-10T12:00:00.000+01:00") ?? Date() }
        #expect(Self.texts(try Self.items(missed), kind: "session")
            .contains { $0.contains("passed with nothing logged") })
        #expect(!Self.texts(try Self.items(base), kind: "session").contains { $0.contains("nothing logged") })

        let rideTexts = Self.texts(try Self.items(rides), kind: "session")
        #expect(rideTexts.contains { $0.hasPrefix("Tempo 2 × 20") && $0.contains("heart-rate brake -10 W") })
        #expect(!rideTexts.contains { $0.hasPrefix("Sonntagsrunde") })
    }

    @Test("A session the journal names, one a weekly entry covers, or one older than 14 days is not named")
    func sr_5200117c_ak_qfzy_sessionsTalkedAbout() throws {
        let named = try ExchangeFixture.makeFolder()
        try Self.writeNotes(named, journal: Self.journal("monday", date: "2026-11-03", kind: "session",
                                                         dayId: Self.trainedDayID))
        #expect(Self.texts(try Self.items(ExchangeFixture.tools(folder: named)), kind: "session").isEmpty)

        let week = try ExchangeFixture.makeFolder()
        try Self.writeNotes(week, journal: Self.journal("week-45", date: "2026-11-02", kind: "week"))
        #expect(Self.texts(try Self.items(ExchangeFixture.tools(folder: week)), kind: "session").isEmpty)

        // A journal entry on another day names nothing.
        let other = try ExchangeFixture.makeFolder()
        try Self.writeNotes(other, journal: Self.journal("sleep", date: "2026-11-04", kind: "wellbeing"))
        #expect(Self.texts(try Self.items(ExchangeFixture.tools(folder: other)), kind: "session").count == 1)

        var later = ExchangeFixture.tools(folder: try ExchangeFixture.makeFolder())
        later.now = { ExchangeDates.parse("2026-11-17T12:00:00.000+01:00") ?? Date() }
        #expect(!Self.texts(try Self.items(later), kind: "session").contains { $0.contains("Lat Pulldown") })
    }

    @Test("ERG intervals short on average but in target are no finding; one off target or ridden free is")
    func sr_5200117c_ak_tbcm_ergShortIntervalsInTarget() throws {
        // The ride fixture's tempo ride of 2026-10-08: two 20-minute ERG intervals against 240 W
        // and, after the brake step, 230 W. At 215 W both average under 95 % of their target.
        func findings(_ first: String, _ second: String) throws -> (review: [String], attention: [String]) {
            let folder = try RideHistoryToolTests.makeFolder()
            let url = ExchangeFixture.contextFile(in: folder)
            var text = try String(contentsOf: url, encoding: .utf8)
            let interval = #""modeUsed":"erg","avgPower":240,"avgHeartRate":150,"timeInTarget":{"power":0.9}}"#
            for replacement in [first, second] {
                let range = try #require(text.range(of: interval))
                text.replaceSubrange(range, with: replacement)
            }
            try Data(text.utf8).write(to: url)
            var tools = ExchangeFixture.tools(folder: folder)
            tools.now = { ExchangeDates.parse("2026-10-10T12:00:00.000+02:00") ?? Date() }
            guard case .array(let review)? = try tools.call("session_review", arguments: ["day": "2026-10-08"])["findings"]
            else { return ([], []) }
            let attention = Self.texts(try Self.items(tools), kind: "session").filter { $0.hasPrefix("Tempo 2 × 20") }
            return (review.compactMap(\.stringValue), attention)
        }
        func interval(mode: String, inTarget: Double) -> String {
            #""modeUsed":"\#(mode)","avgPower":215,"avgHeartRate":150,"timeInTarget":{"power":\#(inTarget)}}"#
        }
        let inTarget = try findings(interval(mode: "erg", inTarget: 0.95), interval(mode: "erg", inTarget: 0.95))
        #expect(!inTarget.review.contains { $0.contains("averaged under") })
        #expect(!inTarget.attention.contains { $0.contains("averaged under") })

        let offTarget = try findings(interval(mode: "erg", inTarget: 0.8), interval(mode: "erg", inTarget: 0.95))
        #expect(offTarget.review.contains { $0.hasPrefix("1 of 2 intervals averaged under 95 %") })
        #expect(offTarget.attention.contains { $0.contains("1 of 2 intervals averaged under 95 %") })

        let free = try findings(interval(mode: "free", inTarget: 0.95), interval(mode: "erg", inTarget: 0.95))
        #expect(free.review.contains { $0.hasPrefix("1 of 2 intervals averaged under 95 %") })
    }

    // MARK: - Gaps

    @Test("No strength session for 14 days before a planned one is named; after 13 days it is not")
    func sr_5200117c_ak_d9x4_gap() throws {
        let folder = try ExchangeFixture.makeFolder()
        try Self.editContext(folder, [
            (#""date":"2026-11-09T00:00:00.000+01:00""#, #""date":"2026-11-20T00:00:00.000+01:00""#)
        ])
        var tools = ExchangeFixture.tools(folder: folder)
        tools.now = { ExchangeDates.parse("2026-11-16T12:00:00.000+01:00") ?? Date() }
        let gap = Self.texts(try Self.items(tools), kind: "gap")
        #expect(gap.count == 1)
        #expect(gap.first?.contains("No strength session for 14 days (last on 2026-11-02)") == true)
        #expect(gap.first?.contains("plans the next on 2026-11-20") == true)
        tools.now = { ExchangeDates.parse("2026-11-15T12:00:00.000+01:00") ?? Date() }
        #expect(Self.texts(try Self.items(tools), kind: "gap").isEmpty)

        // Before the first strength session ever there is no break to ask about.
        let first = try ExchangeFixture.makeFolder(withHistory: false)
        try Self.editContext(first, [(#""status":"completed","note":"Knee"#, #""status":"skipped","note":"Knee"#)])
        var newcomer = ExchangeFixture.tools(folder: first)
        newcomer.now = { ExchangeDates.parse("2026-11-08T12:00:00.000+01:00") ?? Date() }
        #expect(Self.texts(try Self.items(newcomer), kind: "gap").isEmpty)
    }

    // MARK: - Decisions and wellbeing

    @Test("Decisions not in a plan and a missing check on how the athlete feels are named")
    func sr_5200117c_ak_m1wv_decisionsAndWellbeing() throws {
        let folder = try ExchangeFixture.makeFolder()
        try Self.writeNotes(
            folder, decisions: Self.decision("bike") + "," + Self.decision("bench"),
            journal: Self.journal("tired", date: "2026-10-20", kind: "wellbeing")
        )
        let items = try Self.items(ExchangeFixture.tools(folder: folder))
        let decisions = Self.texts(items, kind: "decision")
        #expect(decisions.count == 2)
        #expect(decisions.first?.contains("\"Decision bike\" is noted but in no plan yet") == true)
        #expect(Self.texts(items, kind: "wellbeing").first?.contains("Last asked on 2026-10-20") == true)

        let fresh = try ExchangeFixture.makeFolder()
        try Self.writeNotes(fresh, journal: Self.journal("week-44", date: "2026-11-01", kind: "week"))
        #expect(Self.texts(try Self.items(ExchangeFixture.tools(folder: fresh)), kind: "wellbeing").isEmpty)

        // A block left running through a break: no session in 14 days, no question every conversation.
        var resting = ExchangeFixture.tools(folder: folder)
        resting.now = { ExchangeDates.parse("2026-11-30T12:00:00.000+01:00") ?? Date() }
        #expect(Self.texts(try Self.items(resting), kind: "wellbeing").isEmpty)
    }

    // MARK: - Order and limit

    @Test("A cut list keeps the first point of every kind and names the rest")
    func sr_5200117c_ak_hj81_everyKindListed() throws {
        let folder = try ExchangeFixture.makeFolder()
        try Self.writeNotes(folder, decisions: (1...12).map { Self.decision("d\($0)") }.joined(separator: ","))
        let attention = try ExchangeFixture.tools(folder: folder).call("export_status", arguments: [:])["attention"]
        guard case .array(let listed)? = attention?["items"] else {
            Issue.record("no attention items")
            return
        }
        let kinds = listed.compactMap { $0["kind"]?.stringValue }
        #expect(kinds.count == 8)
        // Twelve decisions come before the wellbeing point; it is listed all the same.
        #expect(kinds.contains("wellbeing"))
        #expect(kinds.contains("session"))
        #expect(attention?["moreKinds"]?.stringValue == "\(attention?["more"]?.intValue ?? 0) decision")
    }

    @Test("A newer extension comes first, the list stops at 8, and a missing notebook is named")
    func sr_5200117c_ak_djpt_orderAndLimit() throws {
        let folder = try ExchangeFixture.makeFolder()
        let stampFolder = folder.appending(path: "Claude Desktop", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: stampFolder, withIntermediateDirectories: true)
        try Data("99.0.0 abc\n".utf8).write(to: stampFolder.appending(path: "version.txt"))
        let tools = ExchangeFixture.tools(folder: folder)
        let missing = try Self.items(tools)
        #expect(missing.first?["kind"]?.stringValue == "extension")
        #expect(missing.first?["text"]?.stringValue?.contains("99.0.0") == true)
        #expect(Self.texts(missing, kind: "notebook").first?.contains("No notebook yet") == true)

        try Self.writeNotes(folder, decisions: (1...10).map { Self.decision("d\($0)") }.joined(separator: ","))
        let status = try tools.call("export_status", arguments: [:])
        guard case .array(let listed)? = status["attention"]?["items"] else {
            Issue.record("no attention items")
            return
        }
        #expect(listed.count == 8)
        #expect(listed.first?["kind"]?.stringValue == "extension")
        // Extension, the session, 10 decisions, wellbeing: 13 points, 8 listed.
        #expect(status["attention"]?["more"]?.intValue == 5)
        #expect(Self.texts(listed, kind: "notebook").isEmpty)

        // A notebook that can't be read is named as such, not taken as empty.
        try Data("{ not json".utf8).write(to: folder.appending(path: "Coach/coach-notes.json"))
        let broken = try Self.items(tools)
        #expect(Self.texts(broken, kind: "notebook").first?.contains("can't be read now") == true)
        #expect(Self.texts(broken, kind: "wellbeing").isEmpty)
        #expect(Self.texts(broken, kind: "decision").isEmpty)
    }
}
