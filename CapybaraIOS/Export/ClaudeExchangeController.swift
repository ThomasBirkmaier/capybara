import Foundation
import SwiftData
import UIKit
import CapybaraTraining

/// Owns the Claude exchange (issue #441): the user-picked folder (a bookmark in `UserDefaults`),
/// and writing the export into it — since issue #507 format `capybara.export` v2, the files
/// `capybara-context.json` and `capybara-history.json` (`InterchangeCompactExport`).
/// Issue #442 adds the way back — plans Claude writes (`capybara.plan`), picked up from the folder,
/// a file opened in Capybara or the clipboard; see `ClaudeExchangeController+PlanImport.swift`.
///
/// One central trigger instead of per-call-site hooks: every `ModelContext` save schedules a
/// debounced export (`debounce` of quiet), and the app going to the background flushes a pending
/// one immediately (`flushIfPending`, driven from `RootTabView`'s `scenePhase`). Nothing happens
/// until a folder is configured. Failures never block or crash anything — they only surface as
/// `exportRun` (and `lastError`) on `ClaudeExchangeScreen`. Disabled for the DEBUG
/// `-seedDemoData` demo; the storage-error mode never builds `RootTabView`, so it never creates a
/// controller at all.
///
/// Lives in the environment (created by `RootTabView`) for the app's
/// whole lifetime.
@Observable @MainActor final class ClaudeExchangeController {
    static let bookmarkKey = "claudeExchange.folderBookmark"
    static let lastExportKey = "claudeExchange.lastExportAt"
    /// Issue #507: the last export run's `generation`, and hash + generation of the history file
    /// it left in the folder (so an unchanged history isn't rewritten).
    static let generationKey = "claudeExchange.generation"
    static let historyHashKey = "claudeExchange.historyHash"
    static let historyGenerationKey = "claudeExchange.historyGeneration"
    static let historyBytesKey = "claudeExchange.historyBytes"
    /// The history in the folder lags behind — survives a relaunch, so it is caught up on the
    /// next backgrounding even without a new change.
    static let historyPendingKey = "claudeExchange.historyPending"
    /// Issue #579: the coached athletes' folders below `Athletes/` and the history each one's
    /// folder holds, by profile id (JSON), as the last successful run left them.
    static let athleteFoldersKey = "claudeExchange.athleteFolders"
    static let athleteHistoriesKey = "claudeExchange.athleteHistories"
    /// Review M4: content hash → import date of every plan file imported, so a file offered again
    /// (its move to `Imported/` failed, or it comes in a second way) says it was imported already.
    static let importedPlansKey = "claudeExchange.importedPlans"
    static let debounce: Duration = .seconds(3)

    /// What the Settings screen shows about the configured folder.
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
    private(set) var lastExportAt: Date?
    /// Issue #497: whether an export is being written and how the last one in this run ended —
    /// the status line under "Export now".
    private(set) var exportRun = InterchangeExportRun()
    /// Errors outside the export write itself (folder choice, share file, plan import).
    var lastError: String?
    /// The one plan currently offered for import (issue #442) — drives `ClaudePlanImportSheet`.
    var pendingPlan: PendingClaudePlan?
    /// Why the last "Create block" failed; shown inside the import sheet.
    var importError: String?
    /// False in the DEBUG demo mode — the screen explains it and every action is a no-op.
    let isEnabled: Bool

    let container: ModelContainer
    /// Folder plan files already offered and discarded — skipped until the app next returns to the
    /// foreground, so navigating around doesn't re-offer one the athlete just set aside.
    @ObservationIgnored var discardedPlanFiles: Set<String> = []
    /// Folder plan files imported or rejected in this run — never offered again in this run, even
    /// while (or if) their move out of the folder is still pending or failed, so a plan can't be
    /// imported twice.
    @ObservationIgnored var settledPlanFiles: Set<String> = []
    /// Folder plan files that couldn't be read or parsed (e.g. still syncing) — skipped until the
    /// app next returns from the background, never moved to `Plans/Rejected/`.
    @ObservationIgnored var unreadablePlanFiles: Set<String> = []
    /// A folder scan is running off the main actor.
    @ObservationIgnored var isScanningForPlans = false
    /// The folder scan in flight while `isScanningForPlans`, for `refreshPlans` to wait on.
    @ObservationIgnored var planScan: Task<Void, Never>?
    /// The last offer ended with an import or with a rejected plan, so once its sheet is gone the
    /// next waiting folder file is offered right away (`offerNextPlanIfWaiting`) — a batch of files
    /// (e.g. one history file per old block) comes in one after another, not one per foreground.
    /// Stays false after the athlete discarded a plan they could have imported.
    @ObservationIgnored var offersNextPlan = false
    /// Issue #720: calendar events of days a replaced block no longer has, for the calendar sync
    /// to remove once the import sheet reports the block (`takeCalendarEventsToRemove`).
    @ObservationIgnored var calendarEventsToRemove: [String] = []
    @ObservationIgnored private var pendingExport: Task<Void, Never>?
    @ObservationIgnored private var hasPendingChanges = false
    /// An export was asked for while a write was in flight; it starts once that one ended.
    @ObservationIgnored private var rerunAfterWrite = false
    /// The strongest mode asked for while a write was in flight.
    @ObservationIgnored private var rerunMode: InterchangeCompactExport.ExportMode = .contextOnly
    /// The history file in the folder lags behind the context (issue #507), or no v2 export was
    /// written yet (first launch after the update) — written on the next background flush.
    private var historyPending: Bool {
        get {
            let defaults = UserDefaults.standard
            return defaults.bool(forKey: Self.historyPendingKey) || defaults.object(forKey: Self.generationKey) == nil
        }
        set { UserDefaults.standard.set(newValue, forKey: Self.historyPendingKey) }
    }
    /// The highest `generation` handed to a run in this app run — a run that timed out may still
    /// be writing, so the next one never reuses its number.
    @ObservationIgnored private var lastIssuedGeneration = 0
    /// Ends the current write after `InterchangeExportRun.timeLimit` (issue #497).
    @ObservationIgnored private var writeTimeout: Task<Void, Never>?
    @ObservationIgnored private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    /// `nonisolated(unsafe)` only so `deinit` can unregister it; written once, in `init`.
    @ObservationIgnored nonisolated(unsafe) private var saveObserver: (any NSObjectProtocol)?

    /// `nil` means the app's shared container; resolved in the body because a default argument is
    /// evaluated outside the main actor.
    init(container: ModelContainer? = nil) {
        self.container = container ?? PersistenceController.shared.container
        #if DEBUG
        isEnabled = !CommandLine.arguments.contains("-seedDemoData")
        #else
        isEnabled = true
        #endif
        lastExportAt = UserDefaults.standard.object(forKey: Self.lastExportKey) as? Date
        guard isEnabled else { return }
        refreshFolderState()
        saveObserver = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleExport() }
        }
    }

    deinit {
        if let saveObserver { NotificationCenter.default.removeObserver(saveObserver) }
    }

    /// A folder write is in flight (off the main actor); a further export waits for it.
    var isWriting: Bool { exportRun.isWriting }

    /// A tap's export or share file that is still waiting to be built (`+OnRequest`); written
    /// only there.
    var preparing: Preparation?

    var hasFolder: Bool {
        if case .configured = folderState { return true }
        return false
    }

    // MARK: - Folder

    /// Issue #620: drops the Claude Desktop extension this build carries into the folder when it
    /// isn't there yet, off the main actor. Called at launch and on returning to the foreground.
    func deliverClaudeExtension() {
        guard isEnabled, let folder = resolveFolder() else { return }
        Task.detached(priority: .utility) {
            ClaudeExchangeFiles.deliverClaudeExtension(into: folder)
        }
    }

    /// Stores `url` (from the folder picker) as the exchange folder and exports right away.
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
        exportNow()
    }

    /// Resolves the stored bookmark, re-saving it when the system reports it stale. `nil` (and
    /// `.unavailable`) when it no longer resolves.
    func resolveFolder() -> URL? {
        guard let bookmark = UserDefaults.standard.data(forKey: Self.bookmarkKey) else {
            folderState = .notConfigured
            folderURL = nil
            return nil
        }
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale
        ) else {
            folderState = .unavailable
            folderURL = nil
            return nil
        }
        if isStale {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            if let fresh = try? url.bookmarkData(
                options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil
            ) {
                UserDefaults.standard.set(fresh, forKey: Self.bookmarkKey)
            }
        }
        folderState = .configured(name: url.lastPathComponent)
        folderURL = url
        return url
    }

    private func refreshFolderState() {
        _ = resolveFolder()
    }

    // MARK: - Triggers

    /// Debounced export after a save: each save restarts the quiet period. While a strength
    /// session or a ride is open the export only stays pending (performance review H2: Claude
    /// doesn't plan mid-set, and rebuilding the snapshot after every logged set stalls the main
    /// thread); `sessionsClosed()` or the background flush writes it.
    private func scheduleExport() {
        guard isEnabled, UserDefaults.standard.data(forKey: Self.bookmarkKey) != nil else { return }
        hasPendingChanges = true
        pendingExport?.cancel()
        pendingExport = nil
        guard !OpenSessionSlots.isAnyOpen(in: .standard) else { return }
        pendingExport = Task { [weak self] in
            try? await Task.sleep(for: Self.debounce)
            guard !Task.isCancelled else { return }
            // Issue #507: saves only refresh the context; the history waits for the background.
            self?.exportNow(mode: .contextOnly)
        }
    }

    /// The session or ride slot was cleared: export what was saved while it was open.
    func sessionsClosed() {
        guard hasPendingChanges else { return }
        scheduleExport()
    }

    /// The app is going to the background: write a pending export now instead of after the
    /// debounce, which might never fire once the app is suspended.
    func flushIfPending() {
        guard isEnabled, UserDefaults.standard.data(forKey: Self.bookmarkKey) != nil,
              hasPendingChanges || historyPending || isWriting else { return }
        beginBackgroundTaskIfNeeded()
        // A save-triggered write may be in flight: queue the history behind it.
        if isWriting || hasPendingChanges || historyPending { exportNow(mode: .flush) }
        endBackgroundTaskIfIdle()
    }

    // MARK: - Export

    /// Builds the export (SwiftData, on the main actor) and writes it into the folder off the main
    /// actor (`ClaudeExchangeFiles.writeExport`: encoding + coordinated write + size check). Writes
    /// never overlap: a call while one is in flight marks a rerun, which starts once it ended, with
    /// the then-current data. Issue #497: every outcome lands in `exportRun` for the screen, and a
    /// write the folder doesn't answer within `InterchangeExportRun.timeLimit` (a hung iCloud file
    /// provider) is reported as timed out and no longer blocks the next export.
    ///
    /// Issue #507: writes format v2 — the context file every time, the history file only when
    /// `mode` allows it (`InterchangeCompactExport.historyAction`). The default `.full` is
    /// "Export now" and a newly chosen folder.
    func exportNow(mode: InterchangeCompactExport.ExportMode = .full) {
        guard isEnabled else { return }
        pendingExport?.cancel()
        pendingExport = nil
        guard !isWriting else {
            rerunAfterWrite = true
            rerunMode = Self.stronger(rerunMode, mode)
            return
        }
        guard let folder = resolveFolder() else {
            if folderState == .unavailable {
                exportRun.failWithoutWrite(
                    message: String(localized: "The folder is no longer available. Choose it again.")
                )
            }
            return
        }
        let exports: Exports
        do {
            exports = try makeExports()
        } catch {
            exportRun.failWithoutWrite(message: error.localizedDescription)
            return
        }
        let defaults = UserDefaults.standard
        let generation = max(defaults.integer(forKey: Self.generationKey), lastIssuedGeneration) + 1
        lastIssuedGeneration = generation
        let request = exportRequest(exports, generation: generation, mode: mode)
        let token = exportRun.begin()
        hasPendingChanges = false
        Task { [weak self] in
            let outcome = await Task.detached(priority: .utility) {
                Result { try ClaudeExchangeFiles.writeExport(request, into: folder) }
            }.value
            self?.finishWrite(token, generation: generation, outcome)
        }
        writeTimeout?.cancel()
        writeTimeout = Task { [weak self] in
            try? await Task.sleep(for: InterchangeExportRun.timeLimit)
            guard !Task.isCancelled else { return }
            self?.timeOutWrite(token)
        }
    }

    /// The write `exportNow` hands to the background: the own export plus one per coached athlete
    /// (issue #579), with the history each last wrote and the folders they were written to.
    private func exportRequest(
        _ exports: Exports, generation: Int, mode: InterchangeCompactExport.ExportMode
    ) -> ClaudeExchangeFiles.ExportRequest {
        let histories = athleteHistories
        return ClaudeExchangeFiles.ExportRequest(
            snapshot: exports.own,
            generation: generation,
            mode: mode,
            lastHistory: lastWrittenHistory,
            athletes: exports.coached.map { athlete in
                .init(
                    id: athlete.snapshot.profile.id, name: athlete.snapshot.profile.name, folder: athlete.folder,
                    snapshot: athlete.snapshot, lastHistory: histories[athlete.snapshot.profile.id]
                )
            },
            previousFolders: athleteFolders
        )
    }

    /// Back on the main actor after a write: record the outcome (unless a newer write took over
    /// after this one timed out), then run a queued rerun.
    private func finishWrite(
        _ token: InterchangeExportRun.Token, generation: Int,
        _ outcome: Result<ClaudeExchangeFiles.ExportResult, any Error>
    ) {
        let wasCurrent = isWriting
        switch outcome {
        case .success(let result):
            let now = Date()
            let summary = InterchangeExportRun.Summary(
                contextBytes: result.contextBytes, historyBytes: result.writtenHistory?.bytes,
                historyCurrent: result.historyCurrent
            )
            guard exportRun.finish(token, succeededAt: now, summary: summary) else { return }
            lastExportAt = now
            recordWritten(result, generation: generation, at: now)
        case .failure(let error):
            guard exportRun.fail(token, message: error.localizedDescription) else { return }
            hasPendingChanges = true
        }
        // A write that timed out and ended late has already handed over (rerun, background task).
        guard wasCurrent else { return }
        writeTimeout?.cancel()
        writeTimeout = nil
        writeEnded()
    }

    /// The write `token` exceeded the time limit: report it and free the slot.
    private func timeOutWrite(_ token: InterchangeExportRun.Token) {
        guard exportRun.timeOut(token) else { return }
        writeTimeout = nil
        hasPendingChanges = true
        writeEnded()
    }

    private func writeEnded() {
        if rerunAfterWrite {
            let mode = rerunMode
            rerunAfterWrite = false
            rerunMode = .contextOnly
            exportNow(mode: mode)
        }
        endBackgroundTaskIfIdle()
    }

    /// Remembers what a successful run left in the folder (issue #507).
    private func recordWritten(_ result: ClaudeExchangeFiles.ExportResult, generation: Int, at date: Date) {
        let defaults = UserDefaults.standard
        defaults.set(date, forKey: Self.lastExportKey)
        // Never count down: a late run that timed out may end after a newer one.
        defaults.set(max(generation, defaults.integer(forKey: Self.generationKey)), forKey: Self.generationKey)
        if let written = result.writtenHistory {
            defaults.set(written.hash, forKey: Self.historyHashKey)
            defaults.set(written.generation, forKey: Self.historyGenerationKey)
            defaults.set(written.bytes, forKey: Self.historyBytesKey)
        }
        historyPending = !result.allHistoriesCurrent
        var histories = athleteHistories.filter { result.folders[$0.key] != nil }
        for (id, files) in result.athletes {
            if let written = files.writtenHistory { histories[id] = written }
        }
        athleteHistories = histories
        athleteFolders = result.folders
    }

    /// Issue #579: the athlete folders the last successful run left, by profile id.
    var athleteFolders: [UUID: String] {
        get { Self.readJSON([UUID: String].self, forKey: Self.athleteFoldersKey) ?? [:] }
        set { Self.writeJSON(newValue, forKey: Self.athleteFoldersKey) }
    }

    /// Issue #579: the history file the last successful run left in each athlete's folder.
    private var athleteHistories: [UUID: InterchangeCompactExport.WrittenHistory] {
        get {
            Self.readJSON([UUID: InterchangeCompactExport.WrittenHistory].self, forKey: Self.athleteHistoriesKey)
                ?? [:]
        }
        set { Self.writeJSON(newValue, forKey: Self.athleteHistoriesKey) }
    }

    private static func readJSON<Value: Decodable>(_ type: Value.Type, forKey key: String) -> Value? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    private static func writeJSON(_ value: some Encodable, forKey key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    /// The history file the last successful run left in the folder, if any.
    private var lastWrittenHistory: InterchangeCompactExport.WrittenHistory? {
        let defaults = UserDefaults.standard
        guard let hash = defaults.string(forKey: Self.historyHashKey),
              let generation = defaults.object(forKey: Self.historyGenerationKey) as? Int,
              let bytes = defaults.object(forKey: Self.historyBytesKey) as? Int
        else { return nil }
        return .init(hash: hash, generation: generation, bytes: bytes)
    }

    private static func stronger(
        _ first: InterchangeCompactExport.ExportMode, _ second: InterchangeCompactExport.ExportMode
    ) -> InterchangeCompactExport.ExportMode {
        func rank(_ mode: InterchangeCompactExport.ExportMode) -> Int {
            switch mode {
            case .contextOnly: 0
            case .flush: 1
            case .full: 2
            }
        }
        return rank(first) >= rank(second) ? first : second
    }

    /// Issue #445: drops a copy of a shared FIT file into the folder's `FIT/` subfolder, so the
    /// athlete can also upload it from the Mac (strava.com). Best effort and silent: no folder,
    /// demo mode or a failed write just means no copy — the share itself never depends on it.
    /// Copies older than four weeks go at the same time (issue #592, `FitCopyPolicy`).
    func saveFitCopy(_ data: Data, fileName: String) {
        guard isEnabled, let folder = resolveFolder() else { return }
        Task.detached {
            let path = "\(InterchangeFolderLayout.fitDirectory)/\(fileName)"
            try? ClaudeExchangeFiles.writeFile(data, path: path, into: folder)
            try? ClaudeExchangeFiles.pruneFitCopies(in: folder, now: Date())
        }
    }

    /// Writes the export into the temporary directory for the share sheet (no folder needed):
    /// the own profile's, or (issue #579) the coached athlete `profileID`'s.
    func makeShareFile(profileID: UUID? = nil) -> URL? {
        guard isEnabled else { return nil }
        do {
            // Its own generation, so no two different states ever share a number.
            let generation = max(UserDefaults.standard.integer(forKey: Self.generationKey), lastIssuedGeneration) + 1
            lastIssuedGeneration = generation
            let exports = try makeExports()
            let snapshot: InterchangeExport
            let historyGeneration: Int?
            if let profileID, let athlete = exports.coached.first(where: { $0.snapshot.profile.id == profileID }) {
                snapshot = athlete.snapshot
                historyGeneration = athleteHistories[profileID]?.generation
            } else if profileID == nil || profileID == exports.own.profile.id {
                snapshot = exports.own
                historyGeneration = lastWrittenHistory?.generation
            } else {
                throw ExchangeError.noProfile
            }
            let url = try ClaudeExchangeFiles.writeShareFile(
                snapshot, generation: generation, historyGeneration: historyGeneration
            )
            lastError = nil
            return url
        } catch {
            lastError = String(localized: "Export failed: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - Background flush

    /// Keeps the app alive while the flush started on backgrounding finishes (#441 review): ended
    /// once no write is in flight or queued, and in the expiration handler.
    private func beginBackgroundTaskIfNeeded() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Claude exchange export") { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundTask() }
        }
    }

    private func endBackgroundTaskIfIdle() {
        guard !isWriting, !rerunAfterWrite else { return }
        endBackgroundTask()
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    enum ExchangeError: LocalizedError {
        case noProfile
        case emptyClipboard
        /// Issue #579: the athlete a plan was checked for was deleted meanwhile.
        case athleteGone

        var errorDescription: String? {
            switch self {
            case .noProfile: String(localized: "No athlete profile exists yet.")
            case .athleteGone: String(localized: "The athlete this plan is for no longer exists.")
            case .emptyClipboard: String(localized: "The clipboard holds no text.")
            }
        }
    }

    /// The own export and (issue #579) every coached athlete's, with the folder below `Athletes/`.
    struct Exports {
        var own: InterchangeExport
        var coached: [(folder: String, snapshot: InterchangeExport)]
    }

    /// The export values, read from SwiftData on the main actor — `Sendable` values from here on.
    private func makeExports() throws -> Exports {
        let context = container.mainContext
        let profiles = try context.fetch(FetchDescriptor<AthleteProfile>())
        guard let own = profiles.ownProfile else { throw ExchangeError.noProfile }
        let exercises = try context.fetch(FetchDescriptor<Exercise>())
        let snapshots = try context.fetch(FetchDescriptor<StrengthSnapshot>())
        let blocks = try context.fetch(FetchDescriptor<TrainingBlock>())
        // Issue #592: the imported activities' summaries (the builder leaves coached athletes out).
        let activities = try context.fetch(FetchDescriptor<ExternalActivity>())
        let metadata = InterchangeExportBuilder.Metadata(
            exportedAt: Date(), appVersion: BuildInfo.version, unitPreference: unitPreference
        )
        func build(_ profile: AthleteProfile) -> InterchangeExport {
            InterchangeExportBuilder.build(
                profile: profile, exercises: exercises, snapshots: snapshots, blocks: blocks,
                activities: activities, metadata: metadata
            )
        }
        let coached = profiles.coachedAthletes
        let folders = InterchangeAthlete.folderNames(for: coached.map { InterchangeAthlete($0) })
        return Exports(
            own: build(own),
            coached: coached.compactMap { profile in
                folders[profile.id].map { (folder: $0, snapshot: build(profile)) }
            }
        )
    }

    /// The athlete's display unit, read from the same `UserDefaults` slot `WeightUnitPreference`
    /// stores it in (`@AppStorage` keeps a `RawRepresentable` as its raw value).
    private var unitPreference: UnitSystem {
        UserDefaults.standard.string(forKey: WeightUnitPreference.unitStorageKey)
            .flatMap(UnitSystem.init(rawValue:)) ?? .kg
    }
}
