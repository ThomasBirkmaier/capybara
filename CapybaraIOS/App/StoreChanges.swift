import Foundation
import SwiftData
import Observation

/// Counts saves of any model context (performance review H4). A screen that derives expensive
/// figures from the whole history keeps its result and recomputes only once this moved on, instead
/// of on every appearance.
@Observable @MainActor final class StoreChanges {
    static let shared = StoreChanges()

    /// Bumped after every `ModelContext.didSave`.
    private(set) var generation = 0
    @ObservationIgnored private var saveObserver: MainQueueObserver?

    private init() {
        saveObserver = MainQueueObserver(ModelContext.didSave) { [weak self] in self?.generation += 1 }
    }
}
