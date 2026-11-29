import Foundation
import SwiftData
import CapybaraTraining

/// Makes the stored figures of imported rides that have none yet (performance review H3), in
/// batches: the series are read on the main actor, decoded and worked out in a detached task, and
/// written back with one save per batch. Runs at launch, on returning to the foreground, after an
/// import, after a restore and once a training session closes; never while one is open, so a
/// live ride or workout isn't slowed down. Until a ride has its figures, every reader falls back
/// to its series.
///
/// A batch isn't saved while a backup reads the store: a save in that time interrupts the backup
/// (`TrainingBackupBuilder.Interrupted`), and after an import or a restore both start together,
/// so the backup of exactly that state would be put off until the app goes to the background.
@MainActor final class RideFingerprintRefresher {
    static let shared = RideFingerprintRefresher()

    /// Rides per batch: enough that a first pass over a whole Strava archive saves only a few
    /// times, few enough that the copied series stay small in memory.
    private static let batchSize = 40

    private var running: Task<Void, Never>?
    /// Asked again while a pass ran: one more pass follows, for rides imported meanwhile.
    private var again = false

    /// Whether a backup is being built or written right now; set by `RootTabView`.
    var isBackupRunning: @MainActor () -> Bool = { false }
    /// The longest a batch waits for a backup. A write the folder doesn't finish is reported
    /// after `TrainingBackupController.timeLimit` and may hang for good.
    private static let longestWaitSeconds = 90

    private init() {}

    func refresh(_ context: ModelContext) {
        guard !OpenSessionSlots.isAnyOpen(in: .standard) else { return }
        guard running == nil else {
            again = true
            return
        }
        let isBackupRunning = isBackupRunning
        running = Task { [weak self] in
            await Self.run(context, isBackupRunning: isBackupRunning)
            guard let self else { return }
            running = nil
            if again {
                again = false
                refresh(context)
            }
        }
    }

    private static func run(_ context: ModelContext, isBackupRunning: @MainActor () -> Bool) async {
        while !Task.isCancelled, !OpenSessionSlots.isAnyOpen(in: .standard) {
            let jobs: [RideFingerprints.Job]
            do {
                jobs = try RideFingerprints.pending(in: context, limit: batchSize)
            } catch {
                return
            }
            guard !jobs.isEmpty else { return }
            let results = await Task.detached(priority: .utility) { RideFingerprints.make(jobs) }.value
            var waited = 0
            while isBackupRunning(), waited < longestWaitSeconds, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                waited += 1
            }
            let stored: Int
            do {
                stored = try RideFingerprints.store(results, from: jobs, in: context)
            } catch {
                return
            }
            // Nothing stored means nothing would change on the next pass either.
            guard stored > 0 else { return }
            context.saveChanges()
        }
    }
}
