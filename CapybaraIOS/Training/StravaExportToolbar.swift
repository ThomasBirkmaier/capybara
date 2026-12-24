import SwiftData
import SwiftUI
import UIKit
import CapybaraTraining

extension View {
    /// Adds the training session's **Send to Strava** toolbar entry (issue #445), next to Add to
    /// Calendar: it writes the finished day as a FIT file and opens the share sheet with it, where
    /// an upload app (e.g. StraUpload) takes it to Strava. Visible only for a completed day whose
    /// start resolves — so, like the calendar entry, it works on a just-finished live session and
    /// on one opened read-only from History alike. A ridden cycling day (issue #451) exports as an
    /// indoor ride (`FitExportSource`).
    func trainingStravaExportToolbar(day: TrainingDay?) -> some View {
        modifier(StravaExportToolbar(day: day))
    }
}

/// The FIT file one share sheet hands out, plus the day to mark once the share completes.
private struct ExportedFitFile: Identifiable {
    let url: URL
    let day: TrainingDay
    var id: URL { url }
}

/// The mechanics behind `trainingStravaExportToolbar`. Nothing goes to another app until the
/// athlete picks a target in the share sheet (the copy into a Claude exchange folder, below, is
/// written at the tap, also when the sheet is cancelled); a completed hand-off to an upload app stamps
/// `fitSharedAt` (the "sent" mark the toolbar icon and the History day list show), while a
/// cancel or one of Apple's own activities (Save to Files, AirDrop, …) changes nothing.
/// Sending again is always possible — Strava itself drops an activity with the same start time.
/// With a Claude exchange folder configured (#441), each file is also copied into its `FIT/`.
struct StravaExportToolbar: ViewModifier {
    let day: TrainingDay?
    /// Issue #513: nil draws the modifier's own toolbar item; a number hands the trigger to the
    /// session's share menu (`trainingShareMenu`), which bumps it to start the export.
    var request: Int?

    init(day: TrainingDay?, request: Int? = nil) {
        self.day = day
        self.request = request
    }

    @Environment(\.modelContext) private var modelContext
    /// Optional so a screen shown outside `RootTabView` (previews) can't trap on a missing value.
    @Environment(ClaudeExchangeController.self) private var exchange: ClaudeExchangeController?
    @State private var exportedFile: ExportedFitFile?
    @State private var showExportFailedAlert = false

    /// Exactly when the export can be built (`FitExportSource.isAvailable`): for a strength day
    /// a pass over its sets, for a ride the same window check the builder uses — cheap enough for
    /// the per-second re-render the stopwatch drives, and it never disagrees with a tap.
    private var isAvailable: Bool {
        guard let day else { return false }
        return FitExportSource.isAvailable(for: day)
    }

    /// Whether a completed share counts as "sent": only a hand-off to another app's share
    /// extension (such as StraUpload). Apple's own activities — Save to Files, AirDrop, Mail,
    /// Messages, Copy — report `com.apple.…` identifiers and leave the mark alone.
    private static func countsAsSent(_ activity: UIActivity.ActivityType?) -> Bool {
        guard let activity else { return false }
        return !activity.rawValue.hasPrefix("com.apple.")
    }

    func body(content: Content) -> some View {
        content
            .toolbar {
                if request == nil, isAvailable, let day {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            share(day)
                        } label: {
                            Image(systemName: day.fitSharedAt == nil ? "paperplane" : "paperplane.fill")
                        }
                        .accessibilityLabel(day.fitSharedAt == nil
                            ? String(localized: "Send to Strava")
                            : String(localized: "Sent to Strava. Send again"))
                    }
                }
            }
            .onChange(of: request) {
                if isAvailable, let day { share(day) }
            }
            .sheet(item: $exportedFile) { file in
                ShareSheet(activityItems: [file.url]) { activity, completed in
                    guard completed, Self.countsAsSent(activity) else { return }
                    file.day.fitSharedAt = Date()
                    modelContext.saveChanges()
                }
            }
            .alert(
                String(localized: "Couldn't create the file"),
                isPresented: $showExportFailedAlert
            ) {
                Button(String(localized: "Close"), role: .cancel) {}
            } message: {
                Text(String(localized: "The session could not be exported for Strava."))
            }
    }

    private func share(_ day: TrainingDay) {
        guard let workout = FitExportSource.workout(for: day) else {
            showExportFailedAlert = true
            return
        }
        BlockPDFRenderer.sweepStaleExports()
        do {
            let fileName = FitExportSource.fileName(for: day)
            let data = FitEncoder.encode(workout)
            let url = try BlockPDFRenderer.makeExportDirectory().appendingPathComponent(fileName)
            try data.write(to: url, options: .atomic)
            exportedFile = ExportedFitFile(url: url, day: day)
            exchange?.saveFitCopy(data, fileName: FitExportSource.archiveFileName(for: day))
        } catch {
            showExportFailedAlert = true
        }
    }
}
