import SwiftUI
import CapybaraTraining

/// Type sizes of the ride view (spec §3, `numRide`): the one scoped exception to "one hero number
/// per screen". Base sizes at the default text size; views scale them with `@ScaledMetric`
/// relative to `.largeTitle`.
enum RideTypography {
    /// Remaining interval time — `.largeTitle` × 1.8.
    static let heroSize: CGFloat = 61
}

extension TargetCorridor.Metric {
    var title: String {
        switch self {
        case .power: return String(localized: "Power")
        case .heartRate: return String(localized: "Heart rate")
        case .cadence: return String(localized: "Cadence")
        }
    }

    var unit: String {
        switch self {
        case .power: return String(localized: "W", comment: "Unit: watts")
        case .heartRate: return String(localized: "bpm", comment: "Unit: beats per minute")
        case .cadence: return String(localized: "rpm", comment: "Unit: pedal revolutions per minute")
        }
    }

    var belowHint: String {
        switch self {
        case .power: return String(localized: "↑ Push harder")
        case .heartRate: return String(localized: "↑ More")
        case .cadence: return String(localized: "↑ Spin faster")
        }
    }

    var aboveHint: String {
        switch self {
        case .power: return String(localized: "↓ Ease off")
        case .heartRate: return String(localized: "↓ Calm down")
        case .cadence: return String(localized: "↓ Spin slower")
        }
    }
}
