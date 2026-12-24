import Foundation

/// What of the athlete's training a delete takes with it, for the question before it (issue
/// #1114): the sets logged and the rides begun, ridden or entered. Planned days and empty rows
/// are no loss.
nonisolated public struct TrainingLoss: Equatable, Sendable {
    public var sets: Int
    public var rides: Int

    public init(sets: Int = 0, rides: Int = 0) {
        self.sets = sets
        self.rides = rides
    }

    public var isEmpty: Bool { sets == 0 && rides == 0 }

    /// What goes with `days`.
    @MainActor
    public init(of days: [TrainingDay]) {
        self.init()
        for day in days {
            switch TrainingDayRemoval.loss(of: day) {
            case .nothing: break
            case .sets(let count): sets += count
            case .ride: rides += 1
            }
        }
    }
}
