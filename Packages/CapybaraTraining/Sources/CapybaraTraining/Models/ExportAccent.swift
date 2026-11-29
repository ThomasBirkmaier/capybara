import Foundation

/// Issue #751: the accent color an athlete's printed week sheets use (the blank form and the
/// filled overview): the plan cells, the day rules, "Deload" and "Report". A short list of calm
/// colors that stay readable as text on white paper and as the faint plan tint, rather than a
/// free color picker. Stored per athlete in `AthleteProfile.exportAccentRaw`; `purple` is the
/// brand color every sheet used before.
nonisolated public enum ExportAccent: String, CaseIterable, Identifiable, Sendable {
    case purple
    case blue
    case teal
    case green
    case orange
    case raspberry
    case graphite

    public var id: String { rawValue }

    /// The color on paper as 0xRRGGBB. Each is dark enough for 8 pt bold text on white.
    public var rgb: UInt32 {
        switch self {
        case .purple: 0x7B6CF6
        case .blue: 0x3A78D4
        case .teal: 0x16897F
        case .green: 0x3F8A3A
        case .orange: 0xD2691E
        case .raspberry: 0xC93D72
        case .graphite: 0x55606E
        }
    }

    /// The red, green and blue parts of a color, each in 0…1.
    public struct Components: Equatable, Sendable {
        public let red: Double
        public let green: Double
        public let blue: Double
    }

    /// The red, green and blue parts in 0…1.
    public var components: Components {
        Components(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }

    /// The stored value read back: empty (a store from before #751) or unknown is purple.
    public init(storedValue: String) {
        self = ExportAccent(rawValue: storedValue) ?? .purple
    }
}

extension AthleteProfile {
    /// Issue #751: the accent of this athlete's printed week sheets.
    public var exportAccent: ExportAccent {
        get { ExportAccent(storedValue: exportAccentRaw) }
        set { exportAccentRaw = newValue.rawValue }
    }
}
