import Foundation

/// The order of the interval library list (issue #572): alphabetical by default, then by total
/// duration ascending and descending. The sort button next to the category chips steps through
/// them in that order and wraps around.
nonisolated public enum RideLibrarySort: String, CaseIterable, Sendable {
    case alphabetical
    case durationAscending
    case durationDescending

    /// The order the next tap on the sort button switches to.
    public var next: RideLibrarySort {
        switch self {
        case .alphabetical: .durationAscending
        case .durationAscending: .durationDescending
        case .durationDescending: .alphabetical
        }
    }

    /// `templates` in this order. Equal durations fall back to the name, equal names to the id,
    /// so the list never jumps between renders.
    public func sorted(_ templates: [RideTemplate]) -> [RideTemplate] {
        templates.sorted { lhs, rhs in
            if self != .alphabetical, lhs.totalSeconds != rhs.totalSeconds {
                return self == .durationAscending
                    ? lhs.totalSeconds < rhs.totalSeconds
                    : lhs.totalSeconds > rhs.totalSeconds
            }
            switch lhs.name.localizedStandardCompare(rhs.name) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: return lhs.id < rhs.id
            }
        }
    }
}
