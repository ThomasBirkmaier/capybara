import Foundation
import SwiftData
import CapybaraTraining

/// The one-time data fixes. Each runs at launch behind a write-once `UserDefaults` flag that is
/// stamped only once its pass succeeded. Issue #637: a backup records which flags were stamped
/// (`TrainingBackup.appliedDataFixes`), and a restore sets the flags to the restored data's
/// state and runs the fixes it lacks, so an older backup gets them although this install
/// already ran them on its own (then replaced) data.
///
/// A new fix goes at the end of `all` under a new key; never rename a key.
enum OneTimeDataFixes {

    struct Fix {
        let key: String
        /// Returns whether the pass ran to completion (including "nothing to fix").
        let run: @MainActor (ModelContext) -> Bool
    }

    static let all: [Fix] = [
        // Issue #430: Pull-Up/Chin-Up/Dips from plain bodyweight to bodyweight plus added weight.
        Fix(key: "catalogLoadUpgrade.bodyweightPlus.v1") { ExerciseCatalog.upgradeLoadDefaults(context: $0) },
        // Issue #502: a "Free rides" container reopened from History goes back to closed.
        Fix(key: "freeRideContainer.closeReopened.v1") { RideTabStart.closeReopenedContainers(context: $0) },
        // Data review M2 (#652): past blocks imported from old records get the 1RMs of their own
        // time instead of the earliest one entered in Settings.
        Fix(key: "historyImport.oneRepMaxFromFuture.v1") {
            InterchangeHistoryOneRepMaxes.repairImportedBlocks(context: $0)
        },
        // Issue #847: recorded rides get their time in target judged like the ride screen.
        Fix(key: "rideTimeInTarget.likeRideScreen.v1") { RideTimeInTargetRework.run(context: $0) },
        // Issue #862: built-in exercises get the systemic load from the catalog rubric.
        Fix(key: "catalogSystemicLoad.v1") { ExerciseCatalog.upgradeSystemicLoad(context: $0) },
        // Issue #1059: recorded rides get their power time in target judged with partial credit.
        Fix(key: "rideTimeInTarget.partialCredit.v1") { RideTimeInTargetRework.run(context: $0) },
        // Issue #1062: a week's ride percentage moves into its rides, so no week scales them all.
        Fix(key: "rideWeekScale.foldIntoRides.v1") { RideWeekScaleFold.run(context: $0) },
        // Issue #1111: a ridden ride's percentage follows its watts where the fix above lost it or
        // the week was changed after the ride. Runs after it.
        Fix(key: "rideWeekScale.recoverRidden.v1") { RidePlanPercentRecovery.run(context: $0) }
    ]

    /// The fixes every backup without `appliedDataFixes` already had: backups (#558) came after
    /// both, so the device that wrote one had run them. A fix added later isn't in here, so a
    /// restore of such a backup runs it.
    static let precedingBackups: Set<String> = [
        "catalogLoadUpgrade.bodyweightPlus.v1",
        "freeRideContainer.closeReopened.v1"
    ]

    /// Runs every fix whose flag isn't stamped yet; stamps the ones that completed.
    static func runPending(context: ModelContext, defaults: UserDefaults = .standard) {
        for fix in all where !defaults.bool(forKey: fix.key) {
            if fix.run(context) { defaults.set(true, forKey: fix.key) }
        }
    }

    /// The keys of the fixes that have run on the data in the store, for the backup.
    static func applied(defaults: UserDefaults = .standard) -> [String] {
        all.map(\.key).filter { defaults.bool(forKey: $0) }
    }

    /// Around a restore the flags take the backup's state (`applied`, nil for a backup from before
    /// issue #637). Right before the data is replaced, `clearingOnly`: what the backup lacks counts
    /// as not run, and nothing yet as run, so should the app end in between, the next launch runs
    /// every fix either data needs (issue #1114; all are safe to repeat). Once the data is in, all
    /// of it, and `runPending` follows.
    static func adoptFlags(applied: [String]?, clearingOnly: Bool = false, defaults: UserDefaults = .standard) {
        let flags = TrainingBackupAppState.dataFixFlags(
            afterRestoring: applied, known: all.map(\.key), precedingBackups: precedingBackups
        )
        for (key, stamped) in flags where !(clearingOnly && stamped) {
            defaults.set(stamped, forKey: key)
        }
    }
}
