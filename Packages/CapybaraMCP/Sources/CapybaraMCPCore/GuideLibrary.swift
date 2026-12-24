import CapybaraTraining
import Foundation

/// The planning guide and the format docs the extension carries (issue #620). `build-mcpb.sh` copies
/// them from `docs/interchange/` next to the server (`docs/` beside `server/`), so a new extension
/// brings its own guide and the Claude Desktop project needs only one fixed line of instructions.
nonisolated public struct GuideLibrary: Sendable {
    /// The guide. Claude gets its core, the section `pasteHeading`, in every conversation, and one
    /// topic section at a time when the task needs it (issue #661).
    public static let guideFile = "claude-desktop-anleitung.md"
    public static let pasteHeading = "## Text zum Einfügen"
    /// Issue #661: the guide's topics, each the `##` section "Thema <name>: …"; `coach` since #1072.
    public static let topics = [
        "block", "methods", "concurrent", "injury", "week", "review", "coach", "history", "log"
    ]

    static func topicHeading(_ topic: String) -> String { "Thema \(topic):" }
    /// The format docs the guide refers to, by name without `.md`.
    public static let formatDocs = ["plan-v1", "export-v2", "export-v1"]
    /// Issue #649: the parts of `plan-v1.md` one task needs, by heading (a `##` or `###` title it
    /// starts with), so Claude reads 5–15 KB instead of all 46 KB before a plan.
    nonisolated public struct PlanSection: Sendable {
        public let name: String
        public let headings: [String]
        public let summary: String
    }

    public static let planSections: [PlanSection] = [
        PlanSection(
            name: "block", headings: ["What the import creates", "Ground rules", "Structure", "Validation"],
            summary: "block plan with strength and ride days"
        ),
        PlanSection(
            name: "week", headings: ["Ground rules", "`exerciseAdjustments[]`", "Week plan"],
            summary: "week plan"
        ),
        PlanSection(
            name: "history", headings: ["Ground rules", "`newExercises[]`", "History"],
            summary: "history from old records"
        ),
        PlanSection(name: "log", headings: ["Ground rules", "Training sheet"], summary: "training sheet"),
        PlanSection(name: "focus", headings: ["Ground rules", "Focus"], summary: "focus per main lift and the bike"),
        PlanSection(
            name: "revision", headings: ["Ground rules", "Structure", "Adjusting the running block"],
            summary: "adjusting an open block's days (coaching mode)"
        ),
        PlanSection(name: "example", headings: ["Annotated example"], summary: "annotated example")
    ]

    /// Every file `build-mcpb.sh` packs into `docs/`.
    public static let fileNames = [guideFile] + formatDocs.map { "\($0).md" }

    /// The folder holding the files; nil when the server runs without them (e.g. `swift run`).
    public let folder: URL?

    public init(folder: URL?) {
        self.folder = folder
    }

    /// `docs/` next to the server's `server/` folder inside the unpacked extension, if it exists.
    public static func bundledFolder(executable: URL?) -> URL? {
        guard let executable else { return nil }
        let docs = executable.resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "docs", directoryHint: .isDirectory)
        let guide = docs.appending(path: guideFile)
        return FileManager.default.fileExists(atPath: guide.path) ? docs : nil
    }

    /// The stamp ("<version> <hash>") the app build packed next to the docs (review M2), nil for a
    /// hand-built extension or a server without its docs.
    public func packedStamp() -> String? {
        guard let folder else { return nil }
        let file = folder.appending(path: InterchangeClaudeExtension.stampFileName)
        return try? String(contentsOf: file, encoding: .utf8)
    }

    /// One topic of the guide (issue #661), as Markdown under its own heading.
    public func topic(_ name: String) throws(ExchangeError) -> String {
        guard Self.topics.contains(name) else {
            throw ExchangeError(
                "Unknown topic \"\(name)\". Available: \(Self.topics.joined(separator: ", "))."
            )
        }
        let heading = Self.topicHeading(name)
        guard let part = Self.part(of: try read(Self.guideFile), heading: heading) else {
            throw ExchangeError("The packed guide has no section \"\(heading)\"; rebuild the extension.")
        }
        // "## Thema block: Einen Block planen" reads better as the title of what Claude gets.
        return "#" + String(part.dropFirst(2))
    }

    /// The core of the planning guide as Claude should follow it, with a note on where the format
    /// docs come from. `waitingVersion` is the version of a newer extension the app left in the
    /// exchange folder (`Claude Desktop/`, see `InterchangeClaudeExtension.offersUpdate`); Claude
    /// then tells the athlete to install it.
    public func guide(version: String, waitingVersion: String? = nil) throws(ExchangeError) -> String {
        let text = try read(Self.guideFile)
        let coreHeading = String(Self.pasteHeading.dropFirst(3))
        guard let core = Self.part(of: text, heading: coreHeading) else {
            throw ExchangeError("The packed guide has no section \"\(Self.pasteHeading)\"; rebuild the extension.")
        }
        let body = core.dropFirst(Self.pasteHeading.count).trimmingCharacters(in: .whitespacesAndNewlines)
        let docs = Self.formatDocs.map { "`\($0).md`" }.joined(separator: ", ")
        var update = ""
        if let waitingVersion {
            // Same number: the content changed without a version bump (review M2).
            let waiting = waitingVersion == version
                ? "eine geänderte Fassung der Capybara-Erweiterung \(version)"
                : "die neuere Capybara-Erweiterung \(waitingVersion)"
            update = """
                Sag dem Athleten zuerst: Im Austauschordner liegt \(waiting), installiert ist \(version). \
                Er soll auf dem Mac `Claude Desktop/capybara.mcpb` im Austauschordner \
                doppelklicken, „Installieren“ wählen und danach ein neues Gespräch beginnen.


                """
        }
        return update + """
            Planungsanleitung aus der Capybara-Erweiterung \(version). Sie gilt vor älteren Anleitungen in \
            den Projektanweisungen oder im Projektwissen. Das ist der Kern; die Themen darin holst du mit \
            `planning_guide` und `topic`. Die genannten Formatbeschreibungen (\(docs)) liefert das Werkzeug \
            `format_doc`; vom Planformat liest du vor dem ersten Plan einer Art genau den Abschnitt, den das \
            Thema dafür nennt, nicht das ganze Dokument.

            \(body)
            """
    }

    /// One format doc, by name with or without `.md`; for `plan-v1` optionally one `section`
    /// (issue #649), with `skipShared` (issue #1140) without the parts it shares with section block,
    /// which Claude has read before.
    public func formatDoc(
        _ name: String?, section: String? = nil, skipShared: Bool = false
    ) throws(ExchangeError) -> String {
        let available = Self.formatDocs.joined(separator: ", ")
        guard let name, !name.isEmpty else { throw ExchangeError("\"name\" is required: one of \(available).") }
        let base = name.hasSuffix(".md") ? String(name.dropLast(3)) : name
        guard Self.formatDocs.contains(base) else {
            throw ExchangeError("Unknown format doc \"\(name)\". Available: \(available).")
        }
        let text = try read("\(base).md")
        guard let section, !section.isEmpty else { return text }
        let names = Self.planSections.map(\.name).joined(separator: ", ")
        guard base == "plan-v1" else { throw ExchangeError("Only plan-v1 has sections (\(names)).") }
        guard let wanted = Self.planSections.first(where: { $0.name == section }) else {
            throw ExchangeError("Unknown section \"\(section)\" of plan-v1. Available: \(names).")
        }
        let shared = skipShared ? Self.sharedHeadings(of: wanted) : []
        var parts: [String] = []
        for heading in wanted.headings where !shared.contains(heading) {
            guard let part = Self.part(of: text, heading: heading) else {
                throw ExchangeError("plan-v1.md has no heading \"\(heading)\"; rebuild the extension.")
            }
            parts.append(part)
        }
        if !shared.isEmpty {
            parts.append("Left out, as in section block: \(shared.joined(separator: ", ")).")
        }
        return "# plan-v1.md, section \(wanted.name): \(wanted.summary)\n\n" + parts.joined(separator: "\n\n")
    }

    /// The headings `section` shares with section block; none for block itself and for example.
    static func sharedHeadings(of section: PlanSection) -> [String] {
        guard section.name != "block", section.name != "example",
              let block = planSections.first(where: { $0.name == "block" }) else { return [] }
        return section.headings.filter(block.headings.contains)
    }

    /// The text below the first `##`/`###` heading whose title starts with `heading`, up to the next
    /// heading of the same or a higher level; nil without one. Lines inside code fences never count
    /// as headings.
    public static func part(of markdown: String, heading: String) -> String? {
        let lines = markdown.components(separatedBy: "\n")
        var inCode = false
        var levels: [Int?] = []
        for line in lines {
            if line.hasPrefix("```") { inCode.toggle() }
            levels.append(inCode ? nil : headingLevel(line))
        }
        guard let start = lines.indices.first(where: { index in
            guard let level = levels[index], level >= 2 else { return false }
            return lines[index].dropFirst(level + 1).hasPrefix(heading)
        }), let level = levels[start] else { return nil }
        let end = lines.indices.first { $0 > start && (levels[$0] ?? Int.max) <= level } ?? lines.count
        return lines[start..<end].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 1 for `# `, 2 for `## ` …; nil for a line that is no heading.
    static func headingLevel(_ line: String) -> Int? {
        let hashes = line.prefix { $0 == "#" }.count
        guard hashes > 0, line.dropFirst(hashes).hasPrefix(" ") else { return nil }
        return hashes
    }

    private func read(_ file: String) throws(ExchangeError) -> String {
        guard let folder else {
            throw ExchangeError("""
                This server runs without its guide files (docs/ next to server/). Install the extension built \
                by Packages/CapybaraMCP/Extension/build-mcpb.sh, or start the server with --docs <folder>.
                """)
        }
        do {
            return try String(contentsOf: folder.appending(path: file), encoding: .utf8)
        } catch {
            throw ExchangeError("Can't read \(file) from \(folder.path): \(error.localizedDescription)")
        }
    }
}
