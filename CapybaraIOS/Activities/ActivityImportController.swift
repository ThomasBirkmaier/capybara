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
    /// Issue #1116 (review F7): files handed over while an Edge import or another preview is
    /// under way, read once it is confirmed or closed, so none is dropped.
    @ObservationIgnored private var handedOver: [URL] = []
    /// What the handed-over files read so far held, while their preview is shown: a file handed
    /// over next (another of several AirDropped at once) joins that preview.
    @ObservationIgnored private var heldOver: (parsed: [ParsedActivity], failures: [ActivityImportFailure])?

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
        heldOver = nil
        start { try ActivityImportFiles.list(folder: folder) }
    }

    /// Reads single files.
    func read(files: [URL]) {
        heldOver = nil
        start { ActivityImportFiles.list(files: files) }
    }

    /// A file another app handed over: read it and show the sheet. Issue #1116 (review F7): it
    /// joins the preview of files handed over just before; while an Edge import, a read or
    /// another preview is under way it waits for that to end.
    func open(_ url: URL) {
        isSheetPresented = true
        handedOver.append(url)
        readHandedOver()
    }

    /// Reads the files handed over and not yet read, when nothing else holds the sheet.
    private func readHandedOver() {
        guard !handedOver.isEmpty, !isBusy else { return }
        switch phase {
        case .preview where heldOver == nil: return
        case .preview: break
        default: heldOver = nil
        }
        let urls = handedOver
        handedOver = []
        isSheetPresented = true
        start(holding: true) { ActivityImportFiles.list(files: urls) }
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
            heldOver = nil
            onImported?(newSeries)
            readHandedOver()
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
        heldOver = nil
        readHandedOver()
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
        heldOver = nil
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
                    GarminEdgeSession(link: link), known: known, memory: .stored()
                ) { [weak self] step in
                    guard let self, edgeRun == run else { return }
                    phase = .edge(step)
                }
                guard edgeRun == run else { return }
                var failures = outcome.failures
                if let stopped = outcome.stopped {
                    failures.append(ActivityImportFailure(
                        fileName: edge.name, reason: stopped.errorDescription ?? stopped.localizedDescription
                    ))
                }
                var preview = ActivityImport.preview(outcome.parsed, failures: failures, known: known)
                // Issue #1116 (review F4): a file found in the app already isn't loaded again.
                var memory = outcome.memory
                memory.settle(GarminEdgeSelection.settledFiles(
                    outcome.loaded, parsedNames: Set(outcome.parsed.map(\.sourceFileName)),
                    imported: Set(preview.toImport.map(\.sourceFileName))
                ).map(\.start))
                memory.store()
                preview.duplicateCount += outcome.knownCount
                preview.toRefresh = try ActivityImport.neededRefreshes(preview.toRefresh, in: container.mainContext)
                phase = .preview(preview)
            } catch {
                guard edgeRun == run else { return }
                phase = .failed((error as? GarminEdgeError)?.errorDescription ?? error.localizedDescription)
                readHandedOver()
            }
        }
    }

    /// Issue #1116 (review F6): an imported activity deleted in the app isn't loaded from the
    /// Edge again; a file picked by hand still brings it back.
    static func forgetOnEdge(_ activity: ExternalActivity) {
        var memory = GarminEdgeSearchMemory.stored()
        memory.settle([activity.startDate])
        memory.store()
    }

    /// `holding`: the files were handed over; what they hold joins `heldOver`.
    private func start(
        holding: Bool = false, _ listing: @escaping @Sendable () throws -> ActivityImportFiles.Listing
    ) {
        task?.cancel()
        phase = .reading(done: 0, total: 0)
        task = Task { [weak self] in
            let listed = await Task.detached(priority: .userInitiated) { Result { try listing() } }.value
            guard let self, !Task.isCancelled else { return }
            let found: ActivityImportFiles.Listing
            switch listed {
            case .success(let value): found = value
            case .failure(let error):
                fail(String(localized: "The folder couldn't be read: \(error.localizedDescription)"))
                return
            }
            guard !found.files.isEmpty || (holding && heldOver != nil) else {
                fail(String(localized: "No FIT, GPX or TCX files found."))
                return
            }
            var parsed: [ParsedActivity] = holding ? heldOver?.parsed ?? [] : []
            var failures: [ActivityImportFailure] = holding ? heldOver?.failures ?? [] : []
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
                heldOver = holding ? (parsed, failures) : nil
                phase = .preview(preview)
                readHandedOver()
            } catch {
                fail(error.localizedDescription)
            }
        }
    }

    /// A read that failed: it says why, and files handed over meanwhile are read next.
    private func fail(_ message: String) {
        phase = .failed(message)
        heldOver = nil
        readHandedOver()
    }
}
