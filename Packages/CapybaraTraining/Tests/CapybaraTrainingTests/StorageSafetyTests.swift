import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #894: failed saves and backups are shown, the store gets a way out when it can't be
/// opened, and the review's small data-safety findings (D4, D9, F2, F3) stay fixed.
@MainActor
struct StorageSafetyTests {

    private struct StubError: Error {}

    private func defaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "StorageSafetyTests-\(UUID().uuidString)"))
    }

    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "StorageSafetyTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: SR-e4a438 Tell the athlete when saving or backing up fails

    @Test("A failed save shows until the same context saves, not when another one does")
    func sr_37e4a438_ak_szdc_failedSaveShowsUntilSaved() throws {
        let container = try TestSchema.makeContainer()
        let main = container.mainContext
        let other = ModelContext(container)
        SaveHealth.record(main, succeeded: false)
        #expect(SaveHealth.isFailing(main))
        #expect(SaveHealth.hasUnsavedChanges)

        other.insert(AthleteProfile())
        other.saveChanges()
        #expect(SaveHealth.isFailing(main))
        #expect(!SaveHealth.isFailing(other))

        main.insert(AthleteProfile())
        main.saveChanges()
        #expect(!SaveHealth.isFailing(main))

        // A save the app didn't make through `saveChanges()` (autosave) clears it as well.
        SaveHealth.record(main, succeeded: false)
        SaveHealth.contextDidSave(main)
        #expect(!SaveHealth.isFailing(main))
    }

    @Test("Changes that waited too long are backed up when the app comes to the front, before it warns")
    func sr_37e4a438_ak_kxf3_catchUpFirst() {
        #expect(TrainingBackupPolicy.shouldBackUp(
            .catchUp, hasChanges: true, sessionRunning: true, lastBackupAt: Date(), now: Date()
        ))
        #expect(!TrainingBackupPolicy.shouldBackUp(
            .catchUp, hasChanges: false, sessionRunning: false, lastBackupAt: nil, now: Date()
        ))
    }

    @Test("Changes waiting more than three days with a folder set up make the backup overdue")
    func sr_37e4a438_ak_j0ky_backupOverdue() throws {
        let start = Date(timeIntervalSince1970: 1_796_000_000)
        let later = start.addingTimeInterval(BackupPendingChanges.overdueAfter + 60)
        let pending = BackupPendingChanges(defaults: try defaults())
        #expect(!pending.isOverdue(hasFolder: true, isHeld: false, now: later))   // nothing waits

        pending.markChanged(now: start)
        pending.markChanged(now: start.addingTimeInterval(86_400))                // keeps the oldest
        #expect(pending.since == start)
        #expect(pending.isOverdue(hasFolder: true, isHeld: false, now: later))
        #expect(!pending.isOverdue(hasFolder: true, isHeld: false, now: start.addingTimeInterval(86_400)))
        #expect(!pending.isOverdue(hasFolder: false, isHeld: false, now: later))
        #expect(!pending.isOverdue(hasFolder: true, isHeld: true, now: later))

        pending.writeSucceeded(stamp: pending.beginWrite(), startedAt: later)
        #expect(pending.since == nil)
        #expect(!pending.isOverdue(hasFolder: true, isHeld: false, now: later))

        // A failed write keeps the changes waiting from its own moment on.
        pending.writeFailed(now: start)
        #expect(pending.isOverdue(hasFolder: true, isHeld: false, now: later))
    }

    @Test("Only a write that finished with no newer change clears the pending changes")
    func sr_37e4a438_ak_kp88_pendingUntilWriteFinished() throws {
        let store = try defaults()
        let pending = BackupPendingChanges(defaults: store)
        pending.markChanged()

        // The write starts; the app ends before it finishes: still pending at the next launch.
        let stamp = pending.beginWrite()
        #expect(BackupPendingChanges(defaults: store).hasPending)

        // A save during the write: its change waits for the next backup, counted from the write.
        let writeStart = Date(timeIntervalSince1970: 1_796_000_000)
        pending.markChanged()
        pending.writeSucceeded(stamp: stamp, startedAt: writeStart)
        #expect(pending.hasPending)
        #expect(pending.since == writeStart)

        // A write with nothing newer clears it.
        pending.writeSucceeded(stamp: pending.beginWrite(), startedAt: writeStart)
        #expect(!pending.hasPending)

        // A store from before #894 keeps a waiting change under the same key.
        store.set(true, forKey: "trainingBackup.pendingChanges")
        #expect(pending.hasPending)
    }

    // MARK: SR-489c45 Offer a way out when the store cannot be opened

    @Test("A new build copies the store aside first, once, keeping the two newest copies")
    func sr_f2489c45_ak_mjtc_safetyCopy() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = folder.appending(path: "default.store")
        let settings = try defaults()
        let now = Date(timeIntervalSince1970: 1_796_000_000)

        // A first install has no store yet: nothing to copy.
        #expect(!StoreSafetyCopy.makeIfNewBuild(storeURL: store, build: "2.6 (1)", defaults: settings, now: now))
        #expect(StoreSafetyCopy.copies(besides: store).isEmpty)

        try Data("store".utf8).write(to: store)
        try Data("wal".utf8).write(to: folder.appending(path: "default.store-wal"))
        let support = folder.appending(path: ".default_SUPPORT/_EXTERNAL_DATA")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try Data("samples".utf8).write(to: support.appending(path: "ride"))
        // A copy a killed launch left half done is neither counted nor kept.
        let half = StoreSafetyCopy.folder(besides: store).appending(path: "2026-01-01 00-00-00Z.partial")
        try FileManager.default.createDirectory(at: half, withIntermediateDirectories: true)
        let files = StoreSafetyCopy.storeFiles(at: store).map(\.lastPathComponent)
        #expect(files == ["default.store", "default.store-wal", ".default_SUPPORT"])
        #expect(!StoreSafetyCopy.makeIfNewBuild(storeURL: store, build: "2.6 (1)", defaults: settings, now: now))

        for (index, build) in ["2.7 (1)", "2.7 (2)", "2.8 (1)"].enumerated() {
            let moment = now.addingTimeInterval(Double(index + 1) * 60)
            #expect(StoreSafetyCopy.makeIfNewBuild(storeURL: store, build: build, defaults: settings, now: moment))
            #expect(!StoreSafetyCopy.makeIfNewBuild(storeURL: store, build: build, defaults: settings, now: moment))
        }
        let copies = StoreSafetyCopy.copies(besides: store)
        #expect(copies.count == StoreSafetyCopy.keep)
        let newest = try #require(copies.last)
        #expect(try Data(contentsOf: newest.appending(path: "default.store")) == Data("store".utf8))
        #expect(try Data(contentsOf: newest.appending(path: "default.store-wal")) == Data("wal".utf8))
        let samples = newest.appending(path: ".default_SUPPORT/_EXTERNAL_DATA/ride")
        #expect(try Data(contentsOf: samples) == Data("samples".utf8))
        #expect(!FileManager.default.fileExists(atPath: half.path(percentEncoded: false)))
        let excluded = try StoreSafetyCopy.folder(besides: store)
            .resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        #expect(excluded == true)
    }

    @Test("Trying again uses the store once it opens; a second failure keeps the error")
    func sr_f2489c45_ak_t48w_retry() throws {
        // Fails again on disk; the in-memory fallback inside still works, as on the phone.
        let failsAgain = PersistenceController.reopened { schema, config in
            guard config.isStoredInMemoryOnly else { throw StubError() }
            return try ModelContainer(for: schema, configurations: [config])
        }
        #expect(failsAgain == nil)
        let reopened = try #require(PersistenceController.reopened { schema, _ in
            let inMemory = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            return try ModelContainer(for: schema, configurations: [inMemory])
        })
        #expect(reopened.storageError == nil)
    }

    @Test("The store stays where SwiftData puts it by default, and its own files are shared")
    func sr_f2489c45_ak_hmhb_storeLocation() throws {
        let byDefault = ModelConfiguration(schema: PersistenceController.schema, isStoredInMemoryOnly: false)
        #expect(byDefault.url == PersistenceController.storeURL)
        #expect(PersistenceController.storeURL.lastPathComponent == "default.store")

        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = folder.appending(path: "default.store")
        for name in ["default.store", "default.store-shm", "other.store"] {
            try Data().write(to: folder.appending(path: name))
        }
        try FileManager.default.createDirectory(
            at: folder.appending(path: ".default_SUPPORT/_EXTERNAL_DATA"), withIntermediateDirectories: true
        )
        let shared = StoreSafetyCopy.storeFiles(at: store).map(\.lastPathComponent)
        #expect(shared == ["default.store", "default.store-shm", ".default_SUPPORT"])
    }

    @Test("The error code names domain and number only")
    func sr_f2489c45_ak_w8kt_errorCode() {
        let error = NSError(domain: NSCocoaErrorDomain, code: 134_110, userInfo: [
            NSLocalizedDescriptionKey: "Alex's bench press of 100 kg"
        ])
        #expect(PersistenceController.errorCode(error) == "NSCocoaErrorDomain 134110")
    }

    // MARK: SR-51ece1 Keep the store readable and its links safe

    @Test("A power-profile history JSON can't hold keeps the stored history")
    func sr_6851ece1_ak_v301_powerHistoryKept() throws {
        let profile = AthleteProfile()
        let kept = PowerProfileHistory(entries: [
            .init(validFrom: Date(timeIntervalSince1970: 1_790_000_000), values: PowerProfile(thresholdWatts: 250))
        ])
        profile.powerProfileHistory = kept
        let stored = try #require(profile.powerProfileHistoryData)

        profile.powerProfileHistory = PowerProfileHistory(entries: [
            .init(validFrom: Date(timeIntervalSinceReferenceDate: .nan), values: PowerProfile(thresholdWatts: 260))
        ])
        #expect(profile.powerProfileHistoryData == stored)
        #expect(profile.powerProfileHistory == kept)
    }

    @Test("Two categories or day exercises with the same id don't stop the app")
    func sr_6851ece1_ak_p2th_duplicateIds() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        context.insert(profile)
        let id = UUID()
        for name in ["Lifts", "Lifts copy"] {
            let category = ExerciseCategory()
            category.id = id
            category.name = name
            category.profile = profile
            context.insert(category)
        }
        ExerciseCatalog.seedDefaults(profile: profile, context: context)
        #expect(try context.fetchCount(FetchDescriptor<Exercise>()) > 0)

        let first = PlannedExercise()
        let twin = PlannedExercise()
        twin.id = first.id
        let other = PlannedExercise()
        for (index, slot) in [first, twin, other].enumerated() { slot.sortOrder = index }
        ExerciseReorder.apply(order: [other.id, first.id], to: [first, twin, other])
        #expect(other.sortOrder == 0)
        #expect(first.sortOrder == 1)
    }

    @Test("A one-time fix whose save fails reports not done and leaves nothing pending")
    func sr_6851ece1_ak_j7yx_fixSaveFails() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        context.insert(profile)
        ExerciseCatalog.seedDefaults(profile: profile, context: context)
        let squat = try #require(try context.fetch(FetchDescriptor<Exercise>()).first {
            $0.catalogKey == ExerciseCatalog.importKey(for: "squat")
        })
        let old = try #require(ExerciseCatalog.systemicLoadUpgrade["squat"]?.old)
        squat.strainFactor = old
        try context.save()

        // The save fails: not done, so the flag stays unstamped and the fix runs again.
        #expect(!ExerciseCatalog.upgradeSystemicLoad(context: context) { _ in throw StubError() })
        #expect(SaveHealth.isFailing(context))
        #expect(ExerciseCatalog.upgradeSystemicLoad(context: context))
        #expect(squat.strainFactor != old)
        #expect(!context.hasChanges)
        #expect(!SaveHealth.isFailing(context))

        // Nothing to do counts as done without a save.
        #expect(ExerciseCatalog.upgradeSystemicLoad(context: context) { _ in throw StubError() })
    }
}
