import SwiftUI
import CapybaraTraining

/// Type sizes of the ride view: the one scoped exception to "one hero number per screen". Base
/// sizes at the default text size; views scale them with `@ScaledMetric` relative to
/// `.largeTitle` and draw them with `Font.capyHero(size:)` (SF Pro Expanded, §3 "Type").
enum RideTypography {
    /// Remaining interval time and ride time.
    static let heroSize: CGFloat = CapyType.heroSize
    /// The live value on a metric card (power, heart rate, cadence) beside its graph.
    static let metricSize: CGFloat = 40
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
