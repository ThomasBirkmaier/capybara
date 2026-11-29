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
    /// `nonisolated(unsafe)` only so `deinit` can unregister it; written once, in `init`.
    @ObservationIgnored nonisolated(unsafe) private var saveObserver: (any NSObjectProtocol)?

    private init() {
        saveObserver = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.generation += 1 }
        }
    }

    deinit {
        if let saveObserver { NotificationCenter.default.removeObserver(saveObserver) }
    }
}
