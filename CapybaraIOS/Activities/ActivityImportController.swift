import Foundation
import SwiftData
import CapybaraTraining

/// Runs an activity import (issue #592): reads the chosen folder or files off the main actor,
/// shows the preview (`ActivityImport.preview`) and, once confirmed, inserts the new activities
/// in one save. Nothing is stored before the confirmation; a cancel or an app kill before it
/// leaves no trace. Issue #593: rides already imported whose file now yields a left/right
/// balance get their series replaced in the same save. Issue #622: activities imported without
/// Strava's `activities.csv` get their empty name and description filled in the same way.
@Observable @MainActor final class ActivityImportController {
    enum Phase: Equatable {
        case idle
        case reading(done: Int, total: Int)
        /// Issue #799: an import from the paired Garmin Edge, before its preview.
        case edge(GarminEdgeImporter.Progress)
        case preview(ActivityImportPreview)
        /// `balanced`: rides already imported that got their left/right balance (issue #593);
        /// `named`: activities already imported that got their name or description (issue #622).
        case finished(count: Int, balanced: Int, named: Int)
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    /// A file handed over by another app (share sheet, "Open in"): the import sheet is shown.
    var isSheetPresented = false
    /// Called after activities were saved, with the ids of the activities whose series changed
    /// (issue #593), so the backup writes them.
    @ObservationIgnored var onImported: ((Set<UUID>) -> Void)?

    let container: ModelContainer
    @ObservationIgnored private var task: Task<Void, Never>?

    /// `nil` means the app's shared container, resolved in the body (see `TrainingBackupController`).
    init(container: ModelContainer? = nil) {
        self.container = container ?? PersistenceController.shared.container
    }

    var isBusy: Bool {
        switch phase {
        case .reading, .edge: true
        default: false
        }
    }

    /// Whether `url` is an activity file this import reads.
    static func isActivityFile(_ url: URL) -> Bool {
        ActivityFileReader.format(ofFileNamed: url.lastPathComponent) != nil
    }

    /// Reads every activity file in `folder` (an unpacked Strava archive or any folder of files).
    func read(folder: URL) {
        start { try ActivityImportFiles.list(folder: folder) }
    }

    /// Reads single files.
    func read(files: [URL]) {
        start { ActivityImportFiles.list(files: files) }
    }

    /// A file another app handed over: read it and show the sheet.
    func open(_ url: URL) {
        isSheetPresented = true
        read(files: [url])
    }

    /// Saves the previewed activities and what the refreshed ones gain.
    func confirm() {
        guard case .preview(let preview) = phase, preview.hasChanges else { return }
        do {
            let saved = try ActivityImport.insert(
                preview.toImport, refreshing: preview.toRefresh, into: container.mainContext
            )
            let newSeries = Set(preview.toRefresh.filter { $0.seriesData != nil }.map(\.activityID))
            for id in newSeries { ActivityRideCache.rides[id] = nil }
            phase = .finished(
                count: saved.count, balanced: preview.balanceRefreshCount, named: preview.nameRefreshCount
            )
            onImported?(newSeries)
        } catch {
            phase = .failed(String(localized: "Nothing was imported: \(error.localizedDescription)"))
        }
    }

    /// Back to the start; a running read stops, and so does an import from the Edge.
    func reset() {
        task?.cancel()
        task = nil
        if case .edge = phase {
            edgeRun = UUID()
            GarminEdgeBluetooth.shared.disconnect()
        }
        phase = .idle
    }

    // MARK: Garmin Edge (issue #799)

    @ObservationIgnored private let edgeImporter = GarminEdgeImporter()
    /// The current Edge import; a cancelled or replaced one neither changes the phase nor
    /// ends the connection of the one after it.
    @ObservationIgnored private var edgeRun = UUID()

    /// Loads the activities the app doesn't have from the paired Edge and shows them in the
    /// usual preview; files skipped before loading count as already in Capybara. A second tap
    /// while one runs does nothing (SR-647bed).
    func loadFromEdge(_ edge: PairedBikeComputer) {
        let bluetooth = GarminEdgeBluetooth.shared
        guard !isBusy, !edgeImporter.isRunning else { return }
        phase = .edge(.connecting)
        let run = UUID()
        edgeRun = run
        task = Task { [weak self] in
            guard let self else { return }
            defer { if edgeRun == run { bluetooth.disconnect() } }
            do {
                let link = try await bluetooth.connect(edge.id)
                guard edgeRun == run else { return }
                let known = try ActivityImport.knownActivities(in: container.mainContext)
                let outcome = try await edgeImporter.run(
                    GarminEdgeSession(link: link), known: known, memory: Self.edgeMemory
                ) { [weak self] step in
                    guard let self, edgeRun == run else { return }
                    phase = .edge(step)
                }
                guard edgeRun == run else { return }
                Self.edgeMemory = outcome.memory
                var failures = outcome.failures
                if let stopped = outcome.stopped {
                    failures.append(ActivityImportFailure(
                        fileName: edge.name, reason: stopped.errorDescription ?? stopped.localizedDescription
                    ))
                }
                var preview = ActivityImport.preview(outcome.parsed, failures: failures, known: known)
                preview.duplicateCount += outcome.knownCount
                preview.toRefresh = try ActivityImport.neededRefreshes(preview.toRefresh, in: container.mainContext)
                phase = .preview(preview)
            } catch {
                guard edgeRun == run else { return }
                phase = .failed((error as? GarminEdgeError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    /// The slots found empty at the last search (SR-a0349d), kept between imports.
    private static var edgeMemory: GarminEdgeSearchMemory {
        get {
            UserDefaults.standard.data(forKey: GarminEdgeSearchMemory.storageKey)
                .flatMap { try? JSONDecoder().decode(GarminEdgeSearchMemory.self, from: $0) } ?? .init()
        }
        set {
            UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: GarminEdgeSearchMemory.storageKey)
        }
    }

    private func start(_ listing: @escaping @Sendable () throws -> ActivityImportFiles.Listing) {
        task?.cancel()
        phase = .reading(done: 0, total: 0)
        task = Task { [weak self] in
            let listed = await Task.detached(priority: .userInitiated) { Result { try listing() } }.value
            guard let self, !Task.isCancelled else { return }
            let found: ActivityImportFiles.Listing
            switch listed {
            case .success(let value): found = value
            case .failure(let error):
                phase = .failed(String(localized: "The folder couldn't be read: \(error.localizedDescription)"))
                return
            }
            guard !found.files.isEmpty else {
                phase = .failed(String(localized: "No FIT, GPX or TCX files found."))
                return
            }
            var parsed: [ParsedActivity] = []
            var failures: [ActivityImportFailure] = []
            let archive = found.archive
            phase = .reading(done: 0, total: found.files.count)
            for (index, file) in found.files.enumerated() {
                let outcome = await Task.detached(priority: .userInitiated) {
                    ActivityImportFiles.read(file, archive: archive)
                }.value
                guard !Task.isCancelled else { return }
                switch outcome {
                case .parsed(let activity): parsed.append(activity)
                case .failed(let failure): failures.append(failure)
                }
                phase = .reading(done: index + 1, total: found.files.count)
            }
            do {
                let known = try ActivityImport.knownActivities(in: container.mainContext)
                var preview = ActivityImport.preview(
                    parsed, failures: failures, withoutFileCount: archive?.withoutFile.count ?? 0, known: known
                )
                preview.toRefresh = try ActivityImport.neededRefreshes(preview.toRefresh, in: container.mainContext)
                preview.lacksArchiveIndex = found.isFolder && found.archive == nil
                phase = .preview(preview)
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }
}
