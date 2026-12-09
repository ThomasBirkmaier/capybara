import Foundation

/// Issue #896: the scan for paired devices the phone doesn't know (any more). A peripheral
/// identifier holds per phone, so after a move to a new iPhone, or after its network settings
/// were reset, the stored pairing names devices the system has never seen. The scan looks for
/// them for `timeout` seconds; the ones still missing then are reported as not found, so the
/// ride can say to pair them again instead of showing "connecting" for ever.
nonisolated public struct MissingSensorSearch: Equatable, Sendable {
    /// How long the scan looks for missing devices.
    public static let timeout: TimeInterval = 30

    /// The identifiers still looked for.
    public private(set) var missing: Set<UUID> = []
    /// When the running search began (monotonic seconds); nil without one.
    public private(set) var startedAt: TimeInterval?

    public init() {}

    public var isSearching: Bool { !missing.isEmpty }

    /// Looks for `ids` from `now` on. A search that is already running keeps its start, so asking
    /// again (a device paired meanwhile) doesn't put the end off; nothing to look for ends it.
    public mutating func look(for ids: Set<UUID>, at now: TimeInterval) {
        missing = ids
        if ids.isEmpty {
            startedAt = nil
        } else if startedAt == nil {
            startedAt = now
        }
    }

    /// `id` turned up.
    public mutating func found(_ id: UUID) {
        missing.remove(id)
        if missing.isEmpty { startedAt = nil }
    }

    /// When the running search ends, nil without one.
    public var endsAt: TimeInterval? { startedAt.map { $0 + Self.timeout } }

    /// Once the timeout passed, the search ends and hands back the identifiers it didn't find;
    /// before that, and without a search, nothing.
    public mutating func expired(at now: TimeInterval) -> Set<UUID> {
        guard let endsAt, now >= endsAt else { return [] }
        let notFound = missing
        stop()
        return notFound
    }

    /// Ends the search without reporting anything (Bluetooth went off, nothing is wanted).
    public mutating func stop() {
        missing = []
        startedAt = nil
    }
}

extension PairedSensors {
    /// Issue #896: the role a device a scan found is recognised as when the phone gave it a new
    /// identifier: a paired device of `roles` that isn't connected, has the same name, and whose
    /// role's service the found device offers. A device without a name, or one paired already
    /// under its own identifier, is never taken for another.
    public func recognized(id: UUID, name: String?, offering roles: Set<Role>, notConnected: Set<Role>) -> Role? {
        guard role(of: id) == nil,
              let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty
        else { return nil }
        return Role.allCases.first { role in
            guard notConnected.contains(role), roles.contains(role), let paired = devices[role] else { return false }
            return paired.id != id && paired.name.trimmingCharacters(in: .whitespacesAndNewlines) == name
        }
    }
}
