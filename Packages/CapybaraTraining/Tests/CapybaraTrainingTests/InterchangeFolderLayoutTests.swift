import Testing
import Foundation
@testable import CapybaraTraining

/// Issue #625: moving an exchange folder from before #625 into `InterchangeFolderLayout`.
@Suite("InterchangeFolderLayout")
struct InterchangeFolderLayoutTests {

    private let manager = FileManager.default

    private func makeFolder() throws -> URL {
        let url = manager.temporaryDirectory.appending(path: "capybara-layout-\(UUID().uuidString)")
        try manager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ text: String, _ path: String, in folder: URL) throws {
        let url = folder.appending(path: path)
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func read(_ path: String, in folder: URL) -> String? {
        (try? Data(contentsOf: folder.appending(path: path))).map { String(decoding: $0, as: UTF8.self) }
    }

    /// The entries of `path` with their real spelling, sorted, hidden files left out.
    private func entries(_ path: String, in folder: URL) -> [String] {
        let url = path.isEmpty ? folder : folder.appending(path: path)
        return ((try? manager.contentsOfDirectory(atPath: url.path(percentEncoded: false))) ?? [])
            .filter { !$0.hasPrefix(".") }.sorted()
    }

    /// The folder as an app from before #625 left it.
    private func makeLegacyFolder() throws -> URL {
        let folder = try makeFolder()
        try write("context", "capybara-context.json", in: folder)
        try write("history", "capybara-history.json", in: folder)
        try write("readme", "README.txt", in: folder)
        try write("waiting", "Waiting.capyplan", in: folder)
        try write("done", "imported/Done.capyplan", in: folder)
        try write("bad", "rejected/Bad.capyplan", in: folder)
        try write("why", "rejected/Bad.capyplan.errors.txt", in: folder)
        try write("ride", "fit/capybara-ride-2026-11-23.fit", in: folder)
        try write("anna", "athletes/Anna/capybara-context.json", in: folder)
        try write("anna plan", "athletes/Anna/Anna.capyplan", in: folder)
        try write("anna done", "athletes/Anna/imported/Old.capyplan", in: folder)
        try write("mcpb", "Claude Desktop/capybara.mcpb", in: folder)
        return folder
    }

    @Test("An old folder moves into Export/, Plans/, FIT/ and Athletes/, nothing lost")
    func sr_f7dfc47b_ak_tvk4_tidiesLegacyFolder() throws {
        let folder = try makeLegacyFolder()
        InterchangeFolderLayout.tidyLegacyLayout(in: folder)

        #expect(entries("", in: folder) == ["Athletes", "Claude Desktop", "Export", "FIT", "Plans", "README.txt"])
        #expect(entries("Export", in: folder) == ["capybara-context.json", "capybara-history.json"])
        #expect(read("Export/capybara-context.json", in: folder) == "context")
        #expect(entries("Plans", in: folder) == ["Imported", "Rejected", "Waiting.capyplan"])
        #expect(read("Plans/Imported/Done.capyplan", in: folder) == "done")
        #expect(entries("Plans/Rejected", in: folder) == ["Bad.capyplan", "Bad.capyplan.errors.txt"])
        #expect(entries("FIT", in: folder) == ["capybara-ride-2026-11-23.fit"])
        #expect(entries("Athletes", in: folder) == ["Anna"])
        #expect(entries("Athletes/Anna", in: folder) == ["Export", "Plans"])
        #expect(read("Athletes/Anna/Export/capybara-context.json", in: folder) == "anna")
        #expect(entries("Athletes/Anna/Plans", in: folder) == ["Anna.capyplan", "Imported"])
        #expect(read("Athletes/Anna/Plans/Imported/Old.capyplan", in: folder) == "anna done")
        #expect(entries("Claude Desktop", in: folder) == ["capybara.mcpb"])
    }

    @Test("Running it again on a tidy folder changes nothing")
    func sr_f7dfc47b_ak_tvk4_idempotent() throws {
        let folder = try makeLegacyFolder()
        InterchangeFolderLayout.tidyLegacyLayout(in: folder)
        let before = entries("", in: folder)
        #expect(InterchangeFolderLayout.tidyLegacyLayout(in: folder).isEmpty)
        #expect(entries("", in: folder) == before)
    }

    @Test("A loose export file next to a newer one in Export/ is dropped, a plan never overwritten")
    func sr_f7dfc47b_ak_nsfw_conflicts() throws {
        let folder = try makeFolder()
        try write("new context", "Export/capybara-context.json", in: folder)
        try write("old context", "capybara-context.json", in: folder)
        try write("first", "Plans/Same.capyplan", in: folder)
        try write("second", "Same.capyplan", in: folder)
        try write("kept", "Plans/Imported/Done.capyplan", in: folder)
        try write("also kept", "imported/Done.capyplan", in: folder)
        let now = Date(timeIntervalSince1970: 1_000)
        InterchangeFolderLayout.tidyLegacyLayout(in: folder, now: now)

        #expect(entries("", in: folder) == ["Export", "Plans"])
        #expect(read("Export/capybara-context.json", in: folder) == "new context")
        #expect(read("Plans/Same.capyplan", in: folder) == "first")
        #expect(read("Plans/1000-Same.capyplan", in: folder) == "second")
        #expect(read("Plans/Imported/Done.capyplan", in: folder) == "kept")
        #expect(read("Plans/Imported/1000-Done.capyplan", in: folder) == "also kept")
    }

    @Test("Loose plans stay where they are when the caller says so")
    func sr_f7dfc47b_ak_tvk4_keepsLoosePlans() throws {
        let folder = try makeLegacyFolder()
        InterchangeFolderLayout.tidyLegacyLayout(in: folder, includeLoosePlans: false)
        #expect(read("Waiting.capyplan", in: folder) == "waiting")
        #expect(read("Athletes/Anna/Anna.capyplan", in: folder) == "anna plan")
        #expect(read("Export/capybara-context.json", in: folder) == "context")
        #expect(entries("Plans", in: folder) == ["Imported", "Rejected"])
    }

    @Test("A move that fails leaves the file in place for the next run")
    func sr_f7dfc47b_ak_tvk4_failedMove() throws {
        let folder = try makeLegacyFolder()
        let failing = InterchangeFolderLayout.FileOperations(
            move: { _, _ in throw CocoaError(.fileWriteNoPermission) },
            remove: { _ in throw CocoaError(.fileWriteNoPermission) }
        )
        #expect(InterchangeFolderLayout.tidyLegacyLayout(in: folder, operations: failing).isEmpty)
        #expect(read("capybara-context.json", in: folder) == "context")
        #expect(entries("fit", in: folder) == ["capybara-ride-2026-11-23.fit"])
        #expect(entries("athletes", in: folder) == ["Anna"])
        InterchangeFolderLayout.tidyLegacyLayout(in: folder)
        #expect(read("Export/capybara-context.json", in: folder) == "context")
    }
}
