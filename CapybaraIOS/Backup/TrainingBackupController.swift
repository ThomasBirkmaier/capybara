import Foundation
import SwiftData
import UIKit
import CapybaraTraining

/// Owns the automatic backup (issue #558): the folder the athlete picked for it (a bookmark in
/// `UserDefaults`, separate from the Claude exchange folder), writing a full `TrainingBackup`
/// into it, and putting one back.
///
/// Quiet by design: it writes after a finished session or ride (`sessionEnded()`) and when the
/// app goes to the background with unsaved-to-backup changes (`appDidEnterBackground()`), along
/// `TrainingBackupPolicy`. Nothing is shown unless something fails; Settings › Backup shows the
/// last backup and the error, if any. After a reinstall, a folder that already holds backups
/// holds the automatic backup (`isHeldForExistingBackups`) until the athlete either restores or
/// keeps this device's data, so an empty fresh install never adds itself as the newest backup
/// unasked. Off in the DEBUG `-seedDemoData` demo.
@Observable @MainActor final class TrainingBackupController {
    static let bookmarkKey = "trainingBackup.folderBookmark"
    static let lastBackupKey = "trainingBackup.lastBackupAt"
    /// Issue #593: the ids of imported activities whose series changed after their file was
    /// written (a second import added the left/right balance), until it is written again.
    nonisolated static let seriesRewriteKey = "trainingBackup.seriesToRewrite"
    static let heldKey = "trainingBackup.heldForExistingBackups"
    /// The backup files this install wrote — the only ones it ever deletes when pruning.
    static let ownFilesKey = "trainingBackup.ownFiles"
    /// A write the folder doesn't finish within this counts as failed (a hung iCloud provider).
    static let timeLimit: Duration = .seconds(60)

    enum FolderState: Equatable {
        case notConfigured
        case configured(name: String)
        /// A bookmark is stored but no longer resolves (folder deleted/moved, iCloud signed out).
        case unavailable
    }

    private(set) var folderState: FolderState = .notConfigured
    /// The resolved folder while `folderState` is `.configured`, so Settings can tell two folders
    /// that merely share a name apart (issue #567).
    private(set) var folderURL: URL?
    private(set) var lastBackupAt: Date?
    private(set) var isWriting = false
    /// Why the last backup or restore failed; cleared by the next success.
    private(set) var lastError: String?
    /// The backups in the folder, newest first (as of the last write or `refreshBackups()`).
    private(set) var backups: [TrainingBackupFiles.Entry] = []
    /// The copies of this device's data kept before a restore, newest first.
    private(set) var safetyCopies: [TrainingBackupFiles.Entry] = []
    /// The folder held backups when it was chosen on a device that never backed up: no automatic
    /// backup until `keepThisDevice()` or a restore.
    private(set) var isHeldForExistingBackups: Bool
    /// Bumped after every restore, so the app can drop navigation into data that was replaced.
    private(set) var restoreCount = 0
    /// Issue #637: imported activities still waiting for the series a restore couldn't read.
    private(set) var missingSeriesCount = 0
    let isEnabled: Bool

    let container: ModelContainer
    /// Called just before a restore replaces the data, so the app can leave every screen that
    /// shows a model about to be deleted.
    @ObservationIgnored var willReplaceData: (() -> Void)?
    /// Called once imported rides got their series anew: after a restore, and when series a
    /// restore couldn't read came back. The figures stored with a ride (`RideFingerprint`) are
    /// made from its series and aren't in the backup, so the app makes them again right away
    /// instead of when it next comes to the front; until then every list and the Progress tab
    /// decode each of those series.
    @ObservationIgnored var activitySeriesReplaced: (() -> Void)?
    /// A detached write is running. Stays true after a timeout until it really ends, so two
    /// writes (and prunes) never run at once; `isWriting` is what the screen shows.
    private var writeInFlight = false
    @ObservationIgnored private var rerunAfterWrite = false
    @ObservationIgnored private var writeToken = 0
    @ObservationIgnored private var writeTimeout: Task<Void, Never>?
    /// Builds in a row that a save interrupted (performance review H5) or that read data that
    /// didn't fit together (issue #895).
    @ObservationIgnored private var buildRetries = TrainingBackupBuildRetries()
    @ObservationIgnored private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    /// Issue #592: the imported activities' series files are being written.
    @ObservationIgnored private var seriesSyncInFlight = false
    /// A sync asked for while one ran (the newest backup's ids): it runs once that one ended, so
    /// a series marked changed meanwhile (issue #593) isn't left for some later backup.
    @ObservationIgnored private var queuedSeriesSync: (ids: Set<UUID>, folder: URL)?
    /// Issue #637: `recoverMissingSeries` is reading files.
    @ObservationIgnored private var seriesRecoveryInFlight = false
    @ObservationIgnored private var saveObserver: MainQueueObserver?

    /// `nil` means the app's shared container; resolved in the body because a default argument is
    /// evaluated outside the main actor.
    init(container: ModelContainer? = nil) {
        self.container = container ?? PersistenceController.shared.container
        #if DEBUG
        isEnabled = !CommandLine.arguments.contains("-seedDemoData")
        #else
        isEnabled = true
        #endif
        let defaults = UserDefaults.standard
        lastBackupAt = defaults.object(forKey: Self.lastBackupKey) as? Date
        isHeldForExistingBackups = defaults.bool(forKey: Self.heldKey)
        guard isEnabled else { return }
        _ = resolveFolder()
        saveObserver = MainQueueObserver(ModelContext.didSave) {
            // Survives a relaunch: a change made just before the app was killed is still backed up.
            BackupPendingChanges().markChanged()
        }
        recoverMissingSeries()
    }

    var hasFolder: Bool {
        if case .configured = folderState { return true }
        return false
    }

    /// Issue #894 (review D3): a folder is set up (reachable or not) but changes have waited
    /// longer than `BackupPendingChanges.overdueAfter` for a backup. Read from `UserDefaults`, so
    /// it holds across launches; the app checks it when it comes to the front (after trying a
    /// backup, `appDidBecomeActive`) and after a write.
    var isOverdue: Bool {
        // While a write runs its outcome decides (code review N-A).
        guard isEnabled, !writeInFlight else { return false }
        return BackupPendingChanges().isOverdue(
            hasFolder: UserDefaults.standard.data(forKey: Self.bookmarkKey) != nil,
            isHeld: isHeldForExistingBackups
        )
    }

    /// A backup is being built or written. Work that saves to the store and can wait holds back
    /// meanwhile (`RideFingerprintRefresher`), since a save interrupts the build.
    var isBackingUp: Bool { writeInFlight }

    /// A strength session or ride is open (running or minimized) — restoring is blocked then.
    var isSessionRunning: Bool {
        let defaults = UserDefaults.standard
        return !(defaults.string(forKey: ActiveWorkoutState.storageKey) ?? "").isEmpty
            || !(defaults.string(forKey: ActiveRideState.storageKey) ?? "").isEmpty
    }

    private var hasPendingChanges: Bool {
        BackupPendingChanges().hasPending
    }

    // MARK: - Folder

    /// Stores `url` (from the folder picker) as the backup folder. A folder that already holds
    /// backups, chosen on a device that never backed up, holds the automatic backup; otherwise
    /// the first backup is written right away.
    func selectFolder(_ url: URL) {
        guard isEnabled else { return }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            let bookmark = try url.bookmarkData(
                options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil
            )
            UserDefaults.standard.set(bookmark, forKey: Self.bookmarkKey)
            folderState = .configured(name: url.lastPathComponent)
            folderURL = url
            lastError = nil
        } catch {
            lastError = String(localized: "The folder couldn't be saved: \(error.localizedDescription)")
            return
        }
        do {
            let found = try TrainingBackupFiles.list(in: url)
            backups = found
            if !found.isEmpty, lastBackupAt == nil {
                setHeld(true)
            } else {
                setHeld(false)
                backUp(.manual)
            }
        } catch {
            // Can't tell whether backups are there: hold, so nothing is written over them unasked.
            setHeld(lastBackupAt == nil)
            lastError = String(localized: "The folder couldn't be read: \(error.localizedDescription)")
        }
    }

    /// The athlete keeps this device's data although the folder already holds backups.
    func keepThisDevice() {
        setHeld(false)
        backUp(.manual)
    }

    /// Lists the folder's backups and the safety copies again (when the screen appears).
    func refreshBackups() {
        guard isEnabled else { return }
        safetyCopies = (try? TrainingBackupFiles.safetyCopies()) ?? []
        recoverMissingSeries()
        guard let folder = resolveFolder() else { return }
        Task { [weak self] in
            let found = await Task.detached(priority: .utility) {
                try? TrainingBackupFiles.list(in: folder)
            }.value
            if let found { self?.backups = found }
        }
    }

    private func resolveFolder() -> URL? {
        switch FolderBookmark.resolve(key: Self.bookmarkKey) {
        case .notConfigured:
            folderState = .notConfigured
            folderURL = nil
            return nil
        case .unavailable:
            folderState = .unavailable
            folderURL = nil
            return nil
        case .folder(let url):
            folderState = .configured(name: url.lastPathComponent)
            folderURL = url
            return url
        }
    }

    private func setHeld(_ held: Bool) {
        isHeldForExistingBackups = held
        UserDefaults.standard.set(held, forKey: Self.heldKey)
    }

    // MARK: - Triggers

    /// A session or ride was just finished: back it up right away. Issue #962: the home-screen
    /// widget's week follows at the same moments, also without a backup folder.
    func sessionEnded() {
        WeekWidgetSnapshot.refresh(context: container.mainContext)
        backUp(.sessionEnded)
    }

    /// The app is going to the background.
    func appDidEnterBackground() {
        WeekWidgetSnapshot.refresh(context: container.mainContext)
        backUp(.background)
    }

    /// The app came to the front: series files iCloud downloaded meanwhile can be filled in, and
    /// changes that waited too long are backed up now (code review N-A), so the overdue band only
    /// shows once that try failed, not because the app simply wasn't opened for days.
    func appDidBecomeActive() {
        recoverMissingSeries()
        if isOverdue { backUp(.catchUp) }
    }

    // MARK: - Backup

    /// Builds the backup on the main actor (SwiftData), in steps so the screen keeps moving
    /// (performance review H5), and writes it off it. Writes never overlap: a call while one is
    /// in flight runs once more after it.
    func backUp(_ trigger: TrainingBackupPolicy.Trigger) {
        guard isEnabled, !isHeldForExistingBackups,
              UserDefaults.standard.data(forKey: Self.bookmarkKey) != nil,
              TrainingBackupPolicy.shouldBackUp(
                trigger, hasChanges: hasPendingChanges, sessionRunning: isSessionRunning,
                lastBackupAt: lastBackupAt, now: Date()
              )
        else { return }
        guard !writeInFlight else {
            rerunAfterWrite = true
            return
        }
        guard let folder = resolveFolder() else {
            lastError = String(localized: "The backup folder is no longer available. Choose it again.")
            return
        }
        // Before the build: on backgrounding, the app must not be suspended while reading the store.
        beginBackgroundTask()
        // Taken for the build as well: no restore and no second backup while the store is read.
        writeInFlight = true
        isWriting = true
        Task { [weak self] in
            guard let self else { return }
            let backup: TrainingBackup
            do {
                backup = try await buildBackupInSteps()
            } catch is TrainingBackupBuilder.Interrupted {
                // A save came in while reading; its own changes are pending, so back up again a
                // little later, from a consistent state.
                rerunAfterWrite = false
                buildEnded()
                retryBuild(trigger, after: nil)
                return
            } catch let error as TrainingBackupBuilder.Inconsistent {
                // Issue #895: a backup that wouldn't restore isn't written; read again shortly.
                rerunAfterWrite = false
                buildEnded()
                retryBuild(trigger, after: error)
                return
            } catch {
                lastError = String(localized: "Backup failed: \(error.localizedDescription)")
                buildEnded()
                return
            }
            buildRetries.succeeded()
            write(backup, into: folder)
        }
    }

    /// Releases the slot a build took when no write follows.
    private func buildEnded() {
        writeInFlight = false
        isWriting = false
        if rerunAfterWrite {
            rerunAfterWrite = false
            backUp(.manual)
        }
        if !writeInFlight { endBackgroundTask() }
    }

    /// A build interrupted by a save, or one whose data didn't fit together (`inconsistent`,
    /// issue #895), tries again after a short pause, a few times in a row; after that the next
    /// trigger backs up (the change stays pending), and data that still didn't fit is shown.
    private func retryBuild(
        _ trigger: TrainingBackupPolicy.Trigger, after inconsistent: TrainingBackupBuilder.Inconsistent?
    ) {
        switch buildRetries.next(inconsistent: inconsistent != nil) {
        case .retry:
            break
        case .wait:
            return
        case .report:
            if let inconsistent {
                lastError = String(localized: "Backup failed: \(inconsistent.localizedDescription)")
            }
            return
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.backUp(trigger == .background ? .manual : trigger)
        }
    }

    /// Writes the built `backup` off the main actor; the slot is already taken.
    private func write(_ backup: TrainingBackup, into folder: URL) {
        // Issue #894 (review D9): the changes stay pending until the write finished; a save during
        // it moves the count on, so they stay pending for the next one.
        let stamp = BackupPendingChanges().beginWrite()
        let writeStart = Date()
        writeToken += 1
        let token = writeToken
        var own = Set(UserDefaults.standard.stringArray(forKey: Self.ownFilesKey) ?? [])
        // Issue #894 (review F5): named as this install's own before it exists, so a file whose
        // write the app didn't live to see end is still pruned later. A name whose write failed
        // matches no file and is harmless.
        own.insert(TrainingBackupPolicy.fileName(for: backup.createdAt))
        UserDefaults.standard.set(own.sorted(), forKey: Self.ownFilesKey)
        let ownFiles = own
        let seriesIDs = backup.activityIDsWithSeries
        Task { [weak self] in
            let outcome = await Task.detached(priority: .utility) {
                Result { try TrainingBackupFiles.write(backup, into: folder, ownFiles: ownFiles) }
            }.value
            self?.writeEnded(createdAt: backup.createdAt, stamp: stamp, startedAt: writeStart, outcome)
            if case .success = outcome {
                await self?.syncActivitySeries(ids: seriesIDs, folder: folder)
                self?.recoverMissingSeries()
            }
        }
        writeTimeout?.cancel()
        writeTimeout = Task { [weak self] in
            try? await Task.sleep(for: Self.timeLimit)
            guard !Task.isCancelled else { return }
            self?.writeTimedOut(token)
        }
    }

    /// `buildBackup`, read in steps (`TrainingBackupBuilder.buildInSteps`).
    private func buildBackupInSteps() async throws -> TrainingBackup {
        try await TrainingBackupBuilder.buildInSteps(
            context: container.mainContext, appVersion: BuildInfo.fullVersion,
            settings: TrainingBackupSettings.current(), appliedDataFixes: OneTimeDataFixes.applied()
        )
    }

    /// The whole store plus (issue #637) the training settings and the one-time data fixes that
    /// ran on it.
    private func buildBackup() throws -> TrainingBackup {
        try TrainingBackupBuilder.build(
            context: container.mainContext, appVersion: BuildInfo.fullVersion,
            settings: TrainingBackupSettings.current(), appliedDataFixes: OneTimeDataFixes.applied()
        )
    }

    /// The detached write really ended. A late success after a timeout still counts.
    private func writeEnded(
        createdAt: Date, stamp: Int, startedAt: Date, _ outcome: Result<TrainingBackupFiles.WriteResult, any Error>
    ) {
        writeInFlight = false
        isWriting = false
        writeTimeout?.cancel()
        writeTimeout = nil
        switch outcome {
        case .success(let result):
            BackupPendingChanges().writeSucceeded(stamp: stamp, startedAt: startedAt)
            lastBackupAt = createdAt
            UserDefaults.standard.set(createdAt, forKey: Self.lastBackupKey)
            var own = Set(UserDefaults.standard.stringArray(forKey: Self.ownFilesKey) ?? [])
            own.insert(result.name)
            own.subtract(result.deleted)
            UserDefaults.standard.set(own.sorted(), forKey: Self.ownFilesKey)
            backups = result.entries
            lastError = nil
        case .failure(let error):
            BackupPendingChanges().writeFailed()
            // The name taken before the write names no file (the write is atomic).
            var own = Set(UserDefaults.standard.stringArray(forKey: Self.ownFilesKey) ?? [])
            own.remove(TrainingBackupPolicy.fileName(for: createdAt))
            UserDefaults.standard.set(own.sorted(), forKey: Self.ownFilesKey)
            lastError = String(localized: "Backup failed: \(error.localizedDescription)")
        }
        if rerunAfterWrite {
            rerunAfterWrite = false
            backUp(.manual)
        }
        if !writeInFlight { endBackgroundTask() }
    }

    /// Issue #593: the series of `ids` changed in the store; the next backup writes their files
    /// again (kept across launches until that succeeded).
    func markSeriesChanged(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        Self.setSeriesToRewrite(Self.seriesToRewrite.union(ids))
    }

    private static var seriesToRewrite: Set<UUID> {
        Set((UserDefaults.standard.stringArray(forKey: seriesRewriteKey) ?? []).compactMap(UUID.init(uuidString:)))
    }

    private static func setSeriesToRewrite(_ ids: Set<UUID>) {
        if ids.isEmpty {
            UserDefaults.standard.removeObject(forKey: seriesRewriteKey)
        } else {
            UserDefaults.standard.set(ids.map(\.uuidString).sorted(), forKey: seriesRewriteKey)
        }
    }

    /// Issue #592: writes the series files of the imported activities among `ids` that the
    /// folder doesn't have yet (normally only those imported since the last backup), and
    /// (issue #593) again those whose series changed (`markSeriesChanged`). A failure is shown
    /// and retried with the next backup, which looks for missing and changed files again.
    private func syncActivitySeries(ids: Set<UUID>, folder: URL) async {
        guard !ids.isEmpty else { return }
        guard !seriesSyncInFlight else {
            queuedSeriesSync = (ids, folder)
            return
        }
        seriesSyncInFlight = true
        await syncActivitySeriesOnce(ids: ids, folder: folder)
        seriesSyncInFlight = false
        if let queued = queuedSeriesSync {
            queuedSeriesSync = nil
            await syncActivitySeries(ids: queued.ids, folder: queued.folder)
        }
    }

    /// One pass of `syncActivitySeries`.
    private func syncActivitySeriesOnce(ids: Set<UUID>, folder: URL) async {
        do {
            let missing = try await Task.detached(priority: .utility) {
                Result { try TrainingBackupFiles.missingActivitySeries(in: folder, ids: ids) }
            }.value.get()
            // A deleted activity's pending rewrite is dropped with it.
            let changed = Self.seriesToRewrite.intersection(ids)
            Self.setSeriesToRewrite(changed)
            let toWrite = missing.union(changed)
            guard !toWrite.isEmpty else { return }
            let series = try TrainingBackupActivityFiles.series(ids: toWrite, in: container.mainContext)
            _ = try await Task.detached(priority: .utility) {
                Result { try TrainingBackupFiles.writeActivitySeries(series, into: folder) }
            }.value.get()
            // Ids another import marked meanwhile stay for the queued sync or the next backup.
            if !changed.isEmpty {
                let written = changed.filter { series[$0] != nil }
                let stillChanged = Self.seriesToRewrite.subtracting(written)
                Self.setSeriesToRewrite(stillChanged)
            }
        } catch {
            lastError = String(localized: "Imported rides couldn't be backed up: \(error.localizedDescription)")
        }
    }

    /// The write `token` took longer than `timeLimit`: report it. The write itself keeps the slot
    /// until it ends, and the next backup waits for it.
    private func writeTimedOut(_ token: Int) {
        guard token == writeToken, writeInFlight else { return }
        isWriting = false
        BackupPendingChanges().writeFailed()
        lastError = BackupError.timedOut.localizedDescription
    }

    // MARK: - Background task

    private func beginBackgroundTask() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Training backup") { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundTask() }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    enum BackupError: LocalizedError {
        case timedOut

        var errorDescription: String? {
            String(localized: "The folder didn't answer within a minute. iCloud may be busy.")
        }
    }
}

// MARK: - Restore

// In an extension of the same file so the class body stays within the linter's length; it
// still reaches the class's private state.
extension TrainingBackupController {

    /// A backup read for the confirmation, with the activity series found for it (issue #592)
    /// and how many of those it expects that weren't found (issue #637). Restored as one value,
    /// so the series always belong to the backup they were read for.
    struct LoadedBackup {
        let backup: TrainingBackup
        let series: [UUID: Data]
        /// Activities whose series is neither beside the backup nor on this iPhone.
        let missingSeriesCount: Int
        /// Activities the backup says have a series.
        let expectedSeriesCount: Int
    }

    /// Reads the backup `entry` for the confirmation, with the series of its imported
    /// activities; nil (with `lastError`) when it can't be read.
    func loadBackup(_ entry: TrainingBackupFiles.Entry) async -> LoadedBackup? {
        guard isEnabled else { return nil }
        let folder = entry.isSafetyCopy ? nil : resolveFolder()
        guard entry.isSafetyCopy || folder != nil else { return nil }
        let result = await Task.detached(priority: .userInitiated) {
            Result { try TrainingBackupFiles.read(entry, in: folder) }
        }.value
        switch result {
        case .success(let backup):
            do {
                try TrainingBackupRestorer.validate(backup)
                // Issue #592: the imported activities' series, from beside the backup files;
                // issue #637: else from beside the safety copies, which keep every series.
                let ids = backup.activityIDsWithSeries
                let seriesFolder = resolveFolder()
                let series = await Task.detached(priority: .userInitiated) {
                    TrainingBackupFiles.readAvailableSeries(ids: ids, folder: seriesFolder)
                }.value
                let missing = (try? TrainingBackupRestorer.activitiesMissingSeries(
                    for: backup, activitySeries: series, in: container.mainContext
                )) ?? ids.subtracting(series.keys)
                lastError = nil
                return LoadedBackup(
                    backup: backup, series: series,
                    missingSeriesCount: missing.count, expectedSeriesCount: ids.count
                )
            } catch {
                lastError = error.localizedDescription
                return nil
            }
        case .failure(let error):
            lastError = String(localized: "The backup couldn't be read: \(error.localizedDescription)")
            return nil
        }
    }

    /// Whether a restore may run now: not during an open session, nor while a backup is being
    /// written (it would land afterwards with the replaced data).
    var canRestore: Bool { isEnabled && !isSessionRunning && !writeInFlight }

    /// Replaces all data on this device with `loaded`, after keeping a copy of the current data
    /// (issue #637: with every activity series) in the app's own storage, then takes over the
    /// backup's settings, runs the one-time data fixes its data lacks, and writes the restored
    /// state as the newest backup. Returns whether it worked.
    @discardableResult
    func restore(_ loaded: LoadedBackup) -> Bool {
        guard canRestore else { return false }
        let backup = loaded.backup
        let context = container.mainContext
        let appliedBefore = OneTimeDataFixes.applied()
        // Issue #899: the order (keep the current data, then validate and replace) is the package's.
        do {
            try TrainingBackupRestorer.restoreKeepingCurrent(
                backup, series: loaded.series, into: context,
                current: { try buildBackup() },
                keep: { try TrainingBackupFiles.writeSafetyCopy($0, series: $1) },
                willReplaceData: {
                    willReplaceData?()
                    OneTimeDataFixes.adoptFlags(applied: backup.appliedDataFixes, clearingOnly: true)
                }
            )
        } catch TrainingBackupRestorer.Stop.currentNotKept(let error) {
            lastError = String(
                localized: "Restore stopped: the current data couldn't be kept first. \(error.localizedDescription)"
            )
            return false
        } catch {
            var cause: any Error = error
            if case .notRestored(let inner)? = error as? TrainingBackupRestorer.Stop { cause = inner }
            OneTimeDataFixes.adoptFlags(applied: appliedBefore)
            lastError = String(localized: "Restore failed, nothing was changed: \(cause.localizedDescription)")
            return false
        }
        // Issue #637: what lives beside the data. Settings only when the backup has them.
        if let settings = backup.settings {
            TrainingBackupSettings.apply(settings)
        }
        // An older backup may lack catalog exercises added since; `seedDefaults` is additive.
        ExerciseCatalog.seedDefaults(context: context)
        OneTimeDataFixes.adoptFlags(applied: backup.appliedDataFixes)
        OneTimeDataFixes.runPending(context: context)
        lastError = nil
        restoreCount += 1
        setHeld(false)
        // Issue #962: the widget shows the restored week.
        WeekWidgetSnapshot.refresh(context: context)
        safetyCopies = (try? TrainingBackupFiles.safetyCopies()) ?? []
        // The restored state becomes the newest backup, so a later reinstall finds it first.
        // Series still missing stay flagged in it (`ExternalActivity.seriesMissing`).
        backUp(.manual)
        recoverMissingSeries()
        activitySeriesReplaced?()
        return true
    }

    /// Issue #637: fills in the series a restore couldn't read, from the folder's `Activities` or
    /// from beside the safety copies, once the files are there (iCloud downloaded them, the folder is
    /// reachable again). Runs at launch, after every backup, when Settings › Backup appears and
    /// when the app comes to the front; cheap when nothing is missing.
    func recoverMissingSeries() {
        guard isEnabled, !seriesRecoveryInFlight else { return }
        guard let ids = try? TrainingBackupActivityFiles.idsMissingSeries(in: container.mainContext) else { return }
        missingSeriesCount = ids.count
        guard !ids.isEmpty else { return }
        seriesRecoveryInFlight = true
        let folder = folderURL
        Task { [weak self] in
            let series = await Task.detached(priority: .utility) {
                TrainingBackupFiles.readAvailableSeries(ids: ids, folder: folder)
            }.value
            self?.seriesRecovered(series)
        }
    }

    /// Issue #637: the athlete gives up on the series still missing (their files are gone for
    /// good); the rides keep their summary and later backups stop expecting a series for them.
    func stopWaitingForMissingSeries() {
        do {
            try TrainingBackupActivityFiles.stopWaitingForMissingSeries(in: container.mainContext)
            missingSeriesCount = 0
        } catch {
            lastError = String(localized: "The missing curves couldn't be given up: \(error.localizedDescription)")
        }
    }

    private func seriesRecovered(_ series: [UUID: Data]) {
        seriesRecoveryInFlight = false
        let context = container.mainContext
        if !series.isEmpty {
            do {
                let filled = try TrainingBackupActivityFiles.fillMissingSeries(series, in: context)
                if filled > 0 { activitySeriesReplaced?() }
            } catch {
                lastError = String(
                    localized: "Curves of imported rides couldn't be put back: \(error.localizedDescription)"
                )
            }
        }
        if let ids = try? TrainingBackupActivityFiles.idsMissingSeries(in: context) {
            missingSeriesCount = ids.count
        }
    }
}
