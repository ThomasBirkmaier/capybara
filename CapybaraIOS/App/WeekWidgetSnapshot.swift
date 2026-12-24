import CapybaraDesignTokens
import CapybaraTraining
import Foundation
import OSLog
import SwiftData
import WidgetKit

/// Keeps the "This week" widget's snapshot current (issue #962), which the "Next session" Lock
/// Screen widget reads too (issue #1093): builds it from the running block
/// (`WeekSnapshotBuilder`) and writes it into the App Group container the widget extension reads
/// (`WeekSnapshotFile`), then asks WidgetKit to draw the widget again — only when the week
/// changed. Runs where the backup is triggered (a finished or skipped session, the app going to
/// the background, a restore) and after a plan import and at launch. All on the device: a file
/// in a container only this app and its extension open.
@MainActor
enum WeekWidgetSnapshot {
    private static let log = Logger(subsystem: "com.thomasbirkmaier.capybara-ios", category: "widget")

    /// Writes the snapshot of `context`'s blocks as of `now`.
    static func refresh(context: ModelContext, now: Date = Date()) {
        guard let directory = WeekSnapshotFile.sharedDirectory() else { return }
        let blocks = (try? context.fetch(FetchDescriptor<TrainingBlock>())) ?? []
        let profiles = (try? context.fetch(FetchDescriptor<AthleteProfile>())) ?? []
        let snapshot = WeekSnapshotBuilder.snapshot(
            blocks: blocks, profileID: profiles.ownProfile?.id, themeRawValue: ThemeRuntime.theme.rawValue,
            strengthTitle: String(localized: "Strength"), rideTitle: String(localized: "Ride"), now: now
        )
        do {
            guard try WeekSnapshotFile.write(snapshot, to: directory) else { return }
            WidgetCenter.shared.reloadTimelines(ofKind: WeekSnapshot.widgetKind)
            // Issue #1093: the Lock Screen widget reads the same snapshot.
            WidgetCenter.shared.reloadTimelines(ofKind: WeekSnapshot.lockScreenWidgetKind)
        } catch {
            log.error("Week snapshot could not be written: \(error.localizedDescription, privacy: .public)")
        }
    }
}
