import CapybaraTraining
import Foundation

/// `export_status`: how fresh the export is and what happened to the plans in the folder.
public struct ExchangeStatus {
    public let folder: ExchangeFolder

    public init(folder: ExchangeFolder) {
        self.folder = folder
    }

    /// Issue #649: how many imported and rejected plans the status lists (newest first); the
    /// rest only as a count.
    static let listedPlans = 5
    /// Issue #649: only the newest rejected plan comes with its error report, cut to this many
    /// characters.
    static let reportCharacters = 2_000

    /// `coachedAthletes` (issue #579): the coached athletes' folders, listed in the own status.
    /// `attention` (issue #1072): the points a coach would bring up now (`ExchangeQueries.attention`),
    /// from the export this status read.
    public func status(
        coachedAthletes: [String] = [], attention: (ExchangeData) -> JSONValue = { _ in .null }
    ) throws(ExchangeError) -> JSONValue {
        let data = try folder.load()
        let context = data.context
        let imported = planFiles(in: [
            folder.url.appending(path: InterchangeFolderLayout.importedPath),
            folder.url.appending(path: InterchangeFolderLayout.Legacy.importedDirectory)
        ])
        let rejected = planFiles(in: [
            folder.url.appending(path: InterchangeFolderLayout.rejectedPath),
            folder.url.appending(path: InterchangeFolderLayout.Legacy.rejectedDirectory)
        ])
        // Split into typed parts: as one literal, the compiler on GitHub's macOS runner (CodeQL in the
        // public repository) gave up type-checking it in reasonable time.
        let pendingEntries: [JSONValue] = waitingPlans().map { JSONValue.string($0.lastPathComponent) }
        let importedEntries: [JSONValue] = imported.prefix(Self.listedPlans).map(fileEntry)
        let rejectedEntries: [JSONValue] = rejected.prefix(Self.listedPlans).enumerated().map { index, file in
            index == 0 ? rejectedEntry(file) : fileEntry(file)
        }
        let coachedList: JSONValue = coachedAthletes.isEmpty ? .null : .array(coachedAthletes.map(JSONValue.string))
        let hint: String? = data.historyLagsBehind
            ? "The history file is older than the context file. Leaving Capybara on the iPhone writes it."
            : nil
        let members: [String: JSONValue] = [
            "folder": .string(folder.url.path),
            "profile": .string(context.profile.name),
            "athleteId": .string(context.profile.id.uuidString),
            "coached": context.profile.coached == true ? .bool(true) : .null,
            "coachedAthletes": coachedList,
            "appVersion": .string(context.appVersion),
            "contextExportedAt": .string(ExchangeDates.timestamp(context.exportedAt)),
            "contextGeneration": .integer(context.generation),
            "historyExportedAt": .text(data.history.map { ExchangeDates.timestamp($0.exportedAt) }),
            "historyGeneration": .integer(data.history?.generation),
            "historyLagsBehind": .bool(data.historyLagsBehind),
            "blocks": .integer(data.blocks.count),
            "exercises": .integer(data.exercises.count),
            "plansFolder": .string(folder.plansURL.path),
            "pendingPlans": .array(pendingEntries),
            "importedPlans": .array(importedEntries),
            "importedPlanCount": .integer(imported.count),
            "rejectedPlans": .array(rejectedEntries),
            "rejectedPlanCount": .integer(rejected.count),
            "attention": attention(data),
            "hint": .text(hint)
        ]
        return .compact(members)
    }

    /// The plans waiting for the app: in `Plans/` (issue #625) and, until the app moved them,
    /// in the folder itself.
    func waitingPlans() -> [URL] {
        planFiles(in: [folder.plansURL, folder.url])
    }

    /// A rejected plan with the app's error report next to it, cut to `reportCharacters`.
    private func rejectedEntry(_ file: URL) -> JSONValue {
        let report = file.deletingLastPathComponent().appending(path: "\(file.lastPathComponent).errors.txt")
        guard case .object(var members) = fileEntry(file),
              let text = try? String(contentsOf: report, encoding: .utf8) else { return fileEntry(file) }
        members["errors"] = .string(text.count > Self.reportCharacters
            ? String(text.prefix(Self.reportCharacters)) + "\n… (cut; the whole report: \(report.lastPathComponent))"
            : text)
        return .object(members)
    }

    private func fileEntry(_ url: URL) -> JSONValue {
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        return .compact([
            "file": .string(url.lastPathComponent),
            "modified": .text(modified.map(ExchangeDates.timestamp))
        ])
    }

    /// `*.capyplan` and `*.capyplan.json` in `urls`, newest first. On a case-insensitive volume
    /// an old and a new folder name can be the same folder, so each file counts once.
    func planFiles(in urls: [URL]) -> [URL] {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        var seen = Set<String>()
        let files = urls
            .flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: keys)) ?? [] }
            .filter { seen.insert($0.standardizedFileURL.resolvingSymlinksInPath().path.lowercased()).inserted }
        return files
            .filter { $0.lastPathComponent.hasSuffix(".capyplan") || $0.lastPathComponent.hasSuffix(".capyplan.json") }
            .filter { !$0.lastPathComponent.hasPrefix(".") }
            .sorted { lhs, rhs in
                let left = (try? lhs.resourceValues(forKeys: Set(keys)))?.contentModificationDate ?? .distantPast
                let right = (try? rhs.resourceValues(forKeys: Set(keys)))?.contentModificationDate ?? .distantPast
                return left > right
            }
    }
}
