import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #895 (review D2): a backup is how an athlete gets years of training back on a new
/// iPhone, so a backup any released version wrote must keep restoring. `Fixtures/Backups` holds one
/// per release, as that version wrote it (made-up demo data, every field set once); each release
/// that changes the stored data adds its own, and none is ever edited.
@MainActor
@Suite("Frozen backups")
struct FrozenBackupTests {
    private static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appending(path: "Fixtures/Backups")

    private func read(_ name: String) throws -> TrainingBackup {
        try TrainingBackup.decode(Data(contentsOf: Self.folder.appending(path: name)))
    }

    @Test("A backup written by app 2.6 decodes, compressed and plain, and restores its data")
    func sr_89a26c07_ak_xg2r_backupFromApp26() throws {
        let backup = try read("backup-app-2.6.capybackup")
        #expect(try read("backup-app-2.6.json") == backup)
        #expect(backup.appVersion == "2.6 (2)")
        #expect(backup.schemaVersion == nil)

        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let missingSeries = try TrainingBackupRestorer.restore(backup, into: context)
        // The ride's series lies in a file beside the backup, which this test doesn't hand over.
        #expect(missingSeries == [Self.id(90)])

        let profiles = try context.fetch(FetchDescriptor<AthleteProfile>())
        let own = try #require(profiles.first { !$0.isCoachedAthlete })
        #expect(own.name == "Alex")
        #expect(own.exportAccentRaw == "teal")
        #expect(own.exercises.count == 2)
        #expect(profiles.first { $0.isCoachedAthlete }?.name == "Anna")

        let squat = try #require(try context.fetch(FetchDescriptor<Exercise>()).first { $0.name == "Squat" })
        #expect(squat.kind == .mainLift)
        #expect(squat.weightStepKg == 2.5)
        #expect(squat.category?.parent?.name == "Main lifts")

        let block = try #require(try context.fetch(FetchDescriptor<TrainingBlock>()).first)
        #expect(block.name == "Block A")
        #expect(block.profile?.id == own.id)
        let days = block.cycles.flatMap(\.days)
        #expect(days.count == 3)
        #expect(days.filter { $0.status == .completed }.count == 2)
        #expect(days.contains { $0.sessionType == .cycling && $0.rideTemplateId == "threshold-3x8" })

        let slot = try #require(try context.fetch(FetchDescriptor<PlannedExercise>()).first { $0.note == "Belt" })
        #expect(slot.exercise?.id == squat.id)
        #expect(slot.loggedExercise?.name == "Front squat")
        #expect(slot.loggedSets.map(\.weight).sorted() == [100, 102.5, 105])
        #expect(slot.day?.note == "Felt good")

        let ride = try #require(try context.fetch(FetchDescriptor<ExternalActivity>()).first)
        #expect(ride.distanceMeters == 61_234.5)
        #expect(ride.seriesMissing)

        #expect(backup.settings?.calendarStrengthStartMinute == 1_080)
        #expect(backup.appliedDataFixes?.count == 2)
    }

    private static func id(_ number: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-4000-8000-%012ld", number)) ?? UUID()
    }
}
