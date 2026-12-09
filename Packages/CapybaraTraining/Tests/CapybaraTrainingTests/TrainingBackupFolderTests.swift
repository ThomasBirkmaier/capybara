import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #899: writing and pruning backup files, and the order of a restore, run in the package
/// with the file work handed in, so these steps are tested on a real temporary folder.
@MainActor
@Suite("Backup folder and restore order")
struct TrainingBackupFolderTests {

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour)) ?? .distantPast
    }

    /// Plain file work on a local folder, as the app's without coordination and iCloud.
    private static func plain(writeOverride: (@Sendable (Data, URL) throws -> Void)? = nil)
        -> TrainingBackupFolderWrite.Operations {
        TrainingBackupFolderWrite.Operations(
            write: writeOverride ?? { data, url in try data.write(to: url, options: .atomic) },
            size: { url in
                let attributes = try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
                return (attributes?[.size] as? NSNumber)?.intValue
            },
            names: { try FileManager.default.contentsOfDirectory(atPath: $0.path(percentEncoded: false)) },
            delete: { try FileManager.default.removeItem(at: $0) }
        )
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "backup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test("Pruning deletes only this install's backups, and a short write is removed and reported")
    func sr_33cd5582_ak_hrxp_ownFilesOnlyAndVerified() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let name = { (day: Int, hour: Int) in TrainingBackupPolicy.fileName(for: self.date(day, hour)) }
        // Today: four backups, so the oldest of them may go. Two weeks back: may go as well.
        let own = [name(24, 8), name(24, 9), name(24, 10), name(5, 9)]
        let foreign = [name(24, 7), name(4, 9)]
        for file in own + foreign + ["notes.txt"] {
            try Data("x".utf8).write(to: folder.appending(path: file))
        }

        let data = Data(repeating: 7, count: 64)
        let written = try TrainingBackupFolderWrite.write(
            data, createdAt: date(24, 11), into: folder, ownFiles: Set(own),
            calendar: calendar, operations: Self.plain()
        )

        #expect(written.name == name(24, 11))
        #expect(Set(written.deleted) == [name(24, 8), name(5, 9)])
        let left = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)))
        #expect(left == Set(foreign + ["notes.txt", name(24, 9), name(24, 10), name(24, 11)]))
        #expect(Set(written.names) == left)
        #expect(try Data(contentsOf: folder.appending(path: name(24, 11))) == data)

        // A write that lands short: the file is removed again and the size reported.
        let short = Self.plain { data, url in try data.prefix(10).write(to: url, options: .atomic) }
        #expect(throws: TrainingBackupFolderWrite.NotVerified(file: name(24, 12), expected: 64, found: 10)) {
            try TrainingBackupFolderWrite.write(
                data, createdAt: date(24, 12), into: folder, ownFiles: Set(own),
                calendar: calendar, operations: short
            )
        }
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: name(24, 12)).path(percentEncoded: false)))
        // Nothing was pruned after the failed write.
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) == left)
    }

    @Test("A restore keeps the current data first and stops when it can't")
    func sr_7d21a6be_ak_pdh2_keepsCurrentFirst() throws {
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        let backup = try TrainingBackupBuilder.build(context: source.mainContext, appVersion: "test")

        let target = try TestSchema.makeContainer()
        let context = target.mainContext
        let existing = AthleteProfile()
        existing.name = "Keep me"
        context.insert(existing)
        context.saveChanges()
        let current = { try TrainingBackupBuilder.build(context: context, appVersion: "test") }
        struct CopyFailed: Error {}

        // The copy can't be kept: nothing is checked or replaced.
        var warned = false
        #expect(throws: TrainingBackupRestorer.Stop.self) {
            try TrainingBackupRestorer.restoreKeepingCurrent(
                backup, into: context, current: current,
                keep: { _, _ in throw CopyFailed() }, willReplaceData: { warned = true }
            )
        }
        #expect(!warned)
        #expect(try context.fetch(FetchDescriptor<AthleteProfile>()).map(\.name) == ["Keep me"])

        // A damaged backup: the copy is kept, then the backup is refused before anything is replaced.
        var broken = backup
        broken.loggedSets[0].exerciseId = UUID()
        var kept: [TrainingBackup] = []
        do {
            try TrainingBackupRestorer.restoreKeepingCurrent(
                broken, into: context, current: current,
                keep: { copy, _ in kept.append(copy) }, willReplaceData: { warned = true }
            )
            Issue.record("A damaged backup was restored")
        } catch TrainingBackupRestorer.Stop.notRestored(let error) {
            #expect(error as? TrainingBackupRestorer.RestoreError == .brokenLink("set exercise"))
        }
        #expect(!warned)
        #expect(kept.count == 1)
        #expect(try context.fetch(FetchDescriptor<AthleteProfile>()).map(\.name) == ["Keep me"])

        // A good backup: the copy holds the data from before, then the store is replaced.
        var order: [String] = []
        try TrainingBackupRestorer.restoreKeepingCurrent(
            backup, into: context, current: current,
            keep: { copy, _ in
                order.append("keep")
                kept.append(copy)
            },
            willReplaceData: { order.append("replace") }
        )
        #expect(order == ["keep", "replace"])
        #expect(kept.last?.profiles.map(\.name) == ["Keep me"])
        #expect(try context.fetch(FetchDescriptor<AthleteProfile>()).map(\.name) != ["Keep me"])
    }
}
