import Foundation

/// Review L15: an observer of a notification, run on the main queue and removed when this is let
/// go, so an owner keeps it as a plain property and needs no `deinit` of its own. The token is
/// written once, in `init`, and read again only in `deinit`, so the class is `Sendable` without a
/// lock.
nonisolated final class MainQueueObserver: @unchecked Sendable {
    private let token: any NSObjectProtocol

    init(_ name: Notification.Name, perform: @escaping @MainActor @Sendable () -> Void) {
        token = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { perform() }
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(token)
    }
}
