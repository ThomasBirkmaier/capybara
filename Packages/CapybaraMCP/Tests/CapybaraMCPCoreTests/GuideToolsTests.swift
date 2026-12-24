import CapybaraMCPCore
import Foundation
import Testing

@Suite("Planning guide packed with the extension (#620)")
struct GuideToolsTests {

    /// The repo's `docs/interchange/`, the folder build-mcpb.sh packs from.
    private static let repoDocs = URL(filePath: #filePath)
        .deletingLastPathComponent()   // CapybaraMCPCoreTests
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // CapybaraMCP
        .deletingLastPathComponent()   // Packages
        .deletingLastPathComponent()   // repo root
        .appending(path: "docs/interchange", directoryHint: .isDirectory)

    private static let extensionFolder = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Extension", directoryHint: .isDirectory)

    private func server(docs: URL?, exchange: URL? = nil) throws -> MCPServer {
        let folder = ExchangeFolder(url: try exchange ?? ExchangeFixture.makeFolder())
        var tools = CapybaraTools(folder: folder, calendar: ExchangeFixture.calendar, guides: GuideLibrary(folder: docs))
        tools.now = { ExchangeFixture.now }
        return MCPServer(tools: tools)
    }

    /// The text of a tools/call result and whether it is an error.
    private func call(_ server: MCPServer, _ name: String, _ arguments: String = "{}") throws -> (String, Bool) {
        let line = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":""#
            + name + #"","arguments":"# + arguments + "}}"
        let reply = try JSONValue.decode(Data(try #require(server.handle(line: line)).utf8))
        guard case .array(let content)? = reply["result"]?["content"],
              let text = content.first?["text"]?.stringValue else {
            Issue.record("no content for \(name)")
            return ("", true)
        }
        return (text, reply["result"]?["isError"]?.boolValue ?? true)
    }

    @Test("planning_guide sends the core as plain Markdown, without the setup notes and the topics")
    func sr_55a6a9e0_ak_ttmf_guide() throws {
        let (text, isError) = try call(try server(docs: Self.repoDocs), "planning_guide")
        #expect(!isError)
        #expect(text.hasPrefix("Planungsanleitung aus der Capybara-Erweiterung \(MCPServer.version)"))
        #expect(text.contains("**Deine Rolle.**"))
        #expect(text.contains("**Themen.**"))
        #expect(text.contains("format_doc"))
        #expect(!text.contains("Wer den Text ändert"))
        #expect(!text.contains(GuideLibrary.pasteHeading))
        #expect(!text.contains("## Thema"))
        #expect(!text.contains("**Formatregeln.**"))
        #expect(!text.hasPrefix("\""))   // not a JSON string
    }

    @Test("Issue #661: planning_guide with a topic sends that section only")
    func sr_55a6a9e0_ak_ttmf_topics() throws {
        let server = try server(docs: Self.repoDocs)
        let (block, blockError) = try call(server, "planning_guide", #"{"topic":"block"}"#)
        #expect(!blockError)
        #expect(block.hasPrefix("# Thema block:"))
        #expect(block.contains("**Formatregeln.**"))
        #expect(block.contains("**6. Deload.**"))
        #expect(!block.contains("Thema concurrent:"))
        let (injury, _) = try call(server, "planning_guide", #"{"topic":"injury"}"#)
        #expect(injury.contains("| Pause | Kraft | Rad |"))
        #expect(!injury.contains("Thema week:"))
        let (log, _) = try call(server, "planning_guide", #"{"topic":"log"}"#)
        #expect(log.contains("`sheetCode`"))
        let (unknown, unknownError) = try call(server, "planning_guide", #"{"topic":"nutrition"}"#)
        #expect(unknownError)
        #expect(unknown.contains(GuideLibrary.topics.joined(separator: ", ")))
        // A topic that is no name is a mistake, not a request for the core.
        #expect(try call(server, "planning_guide", #"{"topic":""}"#).1)
        #expect(try call(server, "planning_guide", #"{"topic":["block"]}"#).1)
    }

    @Test("Issue #661: the core names every topic, every topic exists, and all stay small")
    func sr_55a6a9e0_ak_ttmf_guideSizes() throws {
        let server = try server(docs: Self.repoDocs)
        let (core, _) = try call(server, "planning_guide")
        // The core rides along in every conversation; a topic is read once per task.
        #expect(core.count < 8_400, "the core has \(core.count) characters")
        var all = core.count
        for topic in GuideLibrary.topics {
            #expect(core.contains("`\(topic)`"), "the core doesn't name the topic \(topic)")
            let (text, isError) = try call(server, "planning_guide", #"{"topic":""# + topic + #""}"#)
            #expect(!isError, "\(topic)")
            #expect(text.count < 6_700, "\(topic) has \(text.count) characters")
            all += text.count
        }
        // Every `## ` section below the core is a topic, so nothing in the file is out of reach.
        let file = try String(contentsOf: Self.repoDocs.appending(path: GuideLibrary.guideFile), encoding: .utf8)
        let sections = file.components(separatedBy: "\n").filter { $0.hasPrefix("## ") }
        #expect(sections.count == GuideLibrary.topics.count + 1)
        // #734 added the load curve, the RPE drift over straight sets and the ride the day before;
        // #762 rebuilding the running block (topic injury); #765 the topic methods; #856 own ride
        // templates and the heart-rate brake (topics block and methods); #936 the heart-rate hold;
        // #946 the segment names of the RPO 1-12 test; #1062 each ride's own build-up, its watts in
        // week_details and validate_plan, and decisions not yet in the plan; #1072 the topic coach
        // (reviewing a session, the weekly look back) and the points Claude raises on its own; #1140
        // load_block, show_draft and patching by date, hard and heavy-lift days, a block 1RM above the
        // estimate, stale estimates, the RPE step per set and the ride trend's caveats.
        #expect(all < 36_600, "core and topics have \(all) characters")
    }

    @Test("Issue #765: the core names the model it was written for and asks another one to say so")
    func sr_55a6a9e0_ak_ttmf_guideNamesItsModel() throws {
        let server = try server(docs: Self.repoDocs)
        let (core, isError) = try call(server, "planning_guide")
        #expect(!isError)
        #expect(core.contains("**Modell.** Geschrieben und geprüft für Claude "))
        #expect(core.contains("Läufst du als\nanderes Modell, sag mir das einmal zu Beginn"))
    }

    @Test("planning_guide asks to install a different extension version the app left in the folder")
    func sr_55a6a9e0_ak_npfr_waitingExtension() throws {
        let exchange = try ExchangeFixture.makeFolder()
        let stampFolder = exchange.appending(path: "Claude Desktop", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: stampFolder, withIntermediateDirectories: true)
        let stamp = stampFolder.appending(path: "version.txt")
        var tools = CapybaraTools(
            folder: ExchangeFolder(url: exchange), calendar: ExchangeFixture.calendar,
            guides: GuideLibrary(folder: Self.repoDocs)
        )
        tools.now = { ExchangeFixture.now }
        let server = MCPServer(tools: tools)

        try Data("99.0.0 abc\n".utf8).write(to: stamp)
        let (newer, _) = try call(server, "planning_guide")
        #expect(newer.hasPrefix("Sag dem Athleten zuerst"))
        #expect(newer.contains("99.0.0"))
        #expect(newer.contains("Claude Desktop/capybara.mcpb"))

        try Data("\(MCPServer.version) abc\n".utf8).write(to: stamp)
        let (same, _) = try call(server, "planning_guide")
        #expect(same.hasPrefix("Planungsanleitung"))

        // Review M2: an older extension in the folder (the app went back a version) is never offered.
        try Data("1.0.0 abc\n".utf8).write(to: stamp)
        let (older, _) = try call(server, "planning_guide")
        #expect(older.hasPrefix("Planungsanleitung"))
    }

    @Test("Review M2: with the same version number, a different content hash is offered")
    func sr_55a6a9e0_ak_npfr_waitingSameVersionNewContent() throws {
        let docs = FileManager.default.temporaryDirectory.appending(path: "capybara-docs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        for file in GuideLibrary.fileNames {
            try FileManager.default.copyItem(at: Self.repoDocs.appending(path: file), to: docs.appending(path: file))
        }
        try Data("\(MCPServer.version) aaa\n".utf8).write(to: docs.appending(path: "version.txt"))
        let exchange = try ExchangeFixture.makeFolder()
        let stampFolder = exchange.appending(path: "Claude Desktop", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: stampFolder, withIntermediateDirectories: true)
        let stamp = stampFolder.appending(path: "version.txt")
        var tools = CapybaraTools(
            folder: ExchangeFolder(url: exchange), calendar: ExchangeFixture.calendar, guides: GuideLibrary(folder: docs)
        )
        tools.now = { ExchangeFixture.now }
        let server = MCPServer(tools: tools)

        try Data("\(MCPServer.version) aaa\n".utf8).write(to: stamp)
        #expect(try call(server, "planning_guide").0.hasPrefix("Planungsanleitung"))
        try Data("\(MCPServer.version) bbb\n".utf8).write(to: stamp)
        let (changed, _) = try call(server, "planning_guide")
        #expect(changed.hasPrefix("Sag dem Athleten zuerst"))
    }

    @Test("Review L1: an unreadable export names the newer extension waiting in the folder")
    func sr_55a6a9e0_ak_npfr_unreadableExportNamesWaitingExtension() throws {
        let exchange = try ExchangeFixture.makeFolder()
        try Data(#"{"format":"capybara.export"}"#.utf8).write(to: ExchangeFixture.contextFile(in: exchange))
        let server = try server(docs: Self.repoDocs, exchange: exchange)
        let (plain, plainError) = try call(server, "export_status")
        #expect(plainError)
        #expect(plain.contains("Is the app up to date?"))

        let stampFolder = exchange.appending(path: "Claude Desktop", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: stampFolder, withIntermediateDirectories: true)
        try Data("99.0.0 abc\n".utf8).write(to: stampFolder.appending(path: "version.txt"))
        let (hint, hintError) = try call(try self.server(docs: Self.repoDocs, exchange: exchange), "export_status")
        #expect(hintError)
        #expect(hint.contains("install the extension 99.0.0"))
    }

    @Test("format_doc returns a packed format doc by name, with or without .md")
    func sr_55a6a9e0_ak_rrrw_formatDoc() throws {
        let server = try server(docs: Self.repoDocs)
        let file = try String(contentsOf: Self.repoDocs.appending(path: "plan-v1.md"), encoding: .utf8)
        let (plain, plainError) = try call(server, "format_doc", #"{"name":"plan-v1"}"#)
        #expect(!plainError)
        #expect(plain == file)
        let (suffixed, _) = try call(server, "format_doc", #"{"name":"plan-v1.md"}"#)
        #expect(suffixed == file)
        let (unknown, unknownError) = try call(server, "format_doc", #"{"name":"backup-v1"}"#)
        #expect(unknownError)
        #expect(unknown.contains("plan-v1, export-v2, export-v1"))
    }

    @Test("Issue #649: format_doc gives one section of plan-v1, much smaller than the whole")
    func sr_55a6a9e0_ak_rrrw_formatDocSections() throws {
        let server = try server(docs: Self.repoDocs)
        let file = try String(contentsOf: Self.repoDocs.appending(path: "plan-v1.md"), encoding: .utf8)
        let (block, blockError) = try call(server, "format_doc", #"{"name":"plan-v1","section":"block"}"#)
        #expect(!blockError)
        #expect(block.contains("## Ground rules"))
        #expect(block.contains("### `sets[]`"))
        #expect(block.contains("Ride days from the library"))
        #expect(!block.contains("## Week plan"))
        #expect(!block.contains("## Annotated example"))
        #expect(block.count < file.count / 2)
        let (week, _) = try call(server, "format_doc", #"{"name":"plan-v1","section":"week"}"#)
        #expect(week.contains("## Week plan"))
        #expect(week.contains("`exerciseAdjustments[]`"))
        #expect(!week.contains("## History"))
        let (history, _) = try call(server, "format_doc", #"{"name":"plan-v1","section":"history"}"#)
        #expect(history.contains("`newExercises[]`"))
        #expect(!history.contains("## Training sheet"))
        let (unknown, unknownError) = try call(server, "format_doc", #"{"name":"plan-v1","section":"nope"}"#)
        #expect(unknownError)
        #expect(unknown.contains("block, week, history, log, focus, revision, example"))
        let (_, exportError) = try call(server, "format_doc", #"{"name":"export-v2","section":"block"}"#)
        #expect(exportError)
    }

    @Test("Issue #1140: skipShared leaves out what a section shares with section block and names it")
    func sr_55a6a9e0_ak_chth_formatDocSkipShared() throws {
        let server = try server(docs: Self.repoDocs)
        let (full, _) = try call(server, "format_doc", #"{"name":"plan-v1","section":"revision"}"#)
        let (short, shortError) = try call(
            server, "format_doc", #"{"name":"plan-v1","section":"revision","skipShared":true}"#
        )
        #expect(!shortError)
        #expect(full.contains("## Ground rules"))
        #expect(!short.contains("## Ground rules"))
        #expect(short.contains("## Adjusting the running block"))
        #expect(short.hasSuffix("Left out, as in section block: Ground rules, Structure."))
        #expect(short.count < full.count)
        let (block, _) = try call(server, "format_doc", #"{"name":"plan-v1","section":"block"}"#)
        let (blockSkipped, _) = try call(
            server, "format_doc", #"{"name":"plan-v1","section":"block","skipShared":true}"#
        )
        #expect(blockSkipped == block)
    }

    @Test("Issue #1140: export_status names the extension's version and changes, documented in mcp-server.md")
    func sr_55a6a9e0_ak_szcz_exportStatusNamesVersion() throws {
        let (text, isError) = try call(try server(docs: Self.repoDocs), "export_status")
        #expect(!isError)
        let status = try JSONValue.decode(Data(text.utf8))
        #expect(status["extension"]?["version"]?.stringValue == MCPServer.version)
        #expect(status["extension"]?["changes"]?.stringValue == MCPServer.changes)
        #expect(!MCPServer.changes.isEmpty)
        let doc = try String(contentsOf: Self.repoDocs.appending(path: "mcp-server.md"), encoding: .utf8)
        #expect(doc.contains("**\(MCPServer.version)**"), "mcp-server.md has no entry for \(MCPServer.version)")
    }

    @Test("Issue #649: every heading of plan-v1 belongs to a section, so no rule is lost")
    func sr_55a6a9e0_ak_rrrw_sectionsCoverPlanFormat() throws {
        let file = try String(contentsOf: Self.repoDocs.appending(path: "plan-v1.md"), encoding: .utf8)
        // Only for people: how a file gets into the app.
        let skipped = ["Ways into the app"]
        let covered = GuideLibrary.planSections.flatMap(\.headings)
        for line in file.components(separatedBy: "\n") where line.hasPrefix("## ") {
            let title = String(line.dropFirst(3))
            guard !skipped.contains(where: title.hasPrefix) else { continue }
            #expect(covered.contains { title.hasPrefix($0) }, "plan-v1.md › \(title) is in no section")
        }
        for section in GuideLibrary.planSections {
            for heading in section.headings {
                #expect(GuideLibrary.part(of: file, heading: heading) != nil, "\(section.name): \(heading)")
            }
        }
    }

    @Test("Issue #649: the guide names every tool, so Claude needs no file")
    func sr_55a6a9e0_ak_ttmf_guideNamesEveryTool() throws {
        let (text, _) = try call(try server(docs: Self.repoDocs), "planning_guide")
        for tool in CapybaraTools.tools.map(\.name) where tool != "planning_guide" {
            #expect(text.contains("`\(tool)`"), "the guide doesn't mention \(tool)")
        }
        #expect(!text.contains("Mobile Documents"))
    }

    @Test("Without its docs the server says how to get them instead of failing silently")
    func sr_55a6a9e0_ak_n6jg_missingDocs() throws {
        let (text, isError) = try call(try server(docs: nil), "planning_guide")
        #expect(isError)
        #expect(text.contains("build-mcpb.sh"))
    }

    @Test("The docs folder is found next to the server inside the unpacked extension")
    func sr_55a6a9e0_ak_n6jg_bundledFolder() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "capybara-mcpb-\(UUID().uuidString)")
        let server = root.appending(path: "server/capybara-mcp")
        try FileManager.default.createDirectory(
            at: server.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data().write(to: server)
        #expect(GuideLibrary.bundledFolder(executable: server) == nil)
        let docs = root.appending(path: "docs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: docs.appending(path: GuideLibrary.guideFile))
        #expect(GuideLibrary.bundledFolder(executable: server)?.standardizedFileURL.path
            == docs.resolvingSymlinksInPath().standardizedFileURL.path)
        #expect(GuideLibrary.bundledFolder(executable: nil) == nil)
    }

    @Test("build-mcpb.sh packs every guide file, and the manifest matches the server")
    func sr_55a6a9e0_ak_n6jg_packaging() throws {
        let script = try String(contentsOf: Self.extensionFolder.appending(path: "build-mcpb.sh"), encoding: .utf8)
        for file in GuideLibrary.fileNames {
            #expect(FileManager.default.fileExists(atPath: Self.repoDocs.appending(path: file).path), "\(file)")
            #expect(script.contains(file), "build-mcpb.sh doesn't pack \(file)")
        }
        let manifestData = try Data(contentsOf: Self.extensionFolder.appending(path: "manifest.json"))
        let manifest = try JSONValue.decode(manifestData)
        #expect(manifest["version"]?.stringValue == MCPServer.version)
        guard case .array(let tools)? = manifest["tools"] else {
            Issue.record("manifest has no tools")
            return
        }
        #expect(Set(tools.compactMap { $0["name"]?.stringValue }) == Set(CapybaraTools.tools.map(\.name)))
    }
}
