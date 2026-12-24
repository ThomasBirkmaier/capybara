import CapybaraMCPCore
import Foundation
import Testing

/// Issue #1072: the guide has Claude raise open points on its own and coach a session and a week.
@Suite("Guide: raising open points and coaching (#1072)")
struct CoachGuideTests {
    private static let guides = GuideLibrary(
        folder: URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "docs/interchange", directoryHint: .isDirectory)
    )

    @Test("The core answers first, then raises at most two points of attention, and names coach and session_review")
    func sr_30f94f84_ak_nfpc_core() throws {
        let core = try Self.guides.guide(version: MCPServer.version)
        #expect(core.contains("**Von dir aus.**"))
        #expect(core.contains("`attention`"))
        #expect(core.contains("Beantworte\nzuerst, was ich frage"))
        #expect(core.contains("höchstens zwei dieser Punkte"))
        #expect(core.contains("auch wenn ich etwas anderes gefragt habe"))
        #expect(core.contains("`coach`"))
        #expect(core.contains("`session_review`"))
        // The journal takes what the athlete says in conversation; nothing is filled in in the app.
        #expect(core.contains("ins\nTagebuch") || core.contains("ins Tagebuch"))
        #expect(core.contains("Fehlt er, schlag ihn vor."))
    }

    @Test("The topic coach lays out reviewing a session and the week, each ending in the journal")
    func sr_30f94f84_ak_vqr6_topic() throws {
        let coach = try Self.guides.topic("coach")
        #expect(coach.hasPrefix("# Thema coach:"))
        #expect(coach.contains("**Eine Einheit bewerten.**"))
        #expect(coach.contains("`session_review`"))
        #expect(coach.contains("**Wochenrückblick.**"))
        #expect(coach.contains("Ins Tagebuch: ein Eintrag mit der `dayId`"))
        #expect(coach.contains("Ins Tagebuch: ein Eintrag `week`"))
        #expect(coach.contains("**Ausgelassen oder verschoben.**"))
        #expect(coach.contains("Thema\n`injury`") || coach.contains("Thema `injury`"))
        #expect(!coach.contains("## Thema history:"))
    }

    @Test("Without a focus, focus asks Claude to propose one and to save it only after the go")
    func sr_30f94f84_ak_jt45_focusHint() throws {
        let folder = try ExchangeFixture.makeFolder()
        let url = ExchangeFixture.contextFile(in: folder)
        let focus = #""focus":{"standing":[{"exerciseId":"\#(ExchangeFixture.squatID)","name":"Squat","unit":"kg","#
            + #""now":180.1}],"weeks":[]},"#
        let text = try String(contentsOf: url, encoding: .utf8)
            .replacingOccurrences(of: #""blocks":["#, with: focus + #""blocks":["#)
        try Data(text.utf8).write(to: url)
        let current = try ExchangeFixture.tools(folder: folder).call("focus", arguments: [:])["current"]?.stringValue
        #expect(current?.contains("Propose one") == true)
        #expect(current?.contains("only after the athlete's go") == true)
        #expect(current?.contains("only when the athlete asks") == false)
    }
}
