#if DEBUG
import Foundation
import SwiftData
import CapybaraTraining

// MARK: - Missed sessions (issue #1099)

extension DemoSeed {
    /// `-missLastSession`: the running demo block's last trained day goes back to planned, without
    /// what was logged on it, so Today shows it as missed. Each launch with it takes one more day
    /// back. For the design shots; the seed itself has no missed day.
    static func missLastSessionIfRequested(context: ModelContext) {
        guard CommandLine.arguments.contains("-missLastSession") else { return }
        let blocks = (try? context.fetch(FetchDescriptor<TrainingBlock>())) ?? []
        let days = blocks.first { $0.name == blockName }?.allDays ?? []
        guard let last = days.filter({ $0.status == .completed }).max(by: { $0.date < $1.date }) else { return }
        for set in last.exercises.flatMap(\.sortedLoggedSets) {
            context.delete(set)
        }
        last.status = .planned
        last.startedAt = nil
        last.durationSeconds = nil
        last.rideResult = nil
        last.rideSamples = nil
        context.saveChanges()
    }
}
#endif
