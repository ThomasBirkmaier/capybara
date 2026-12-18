import SwiftUI
import CapybaraTraining

/// Colours and names of the training zones on the ride screens (issue #466). Power uses Z1–Z6 (Z7
/// where shown), heart rate Z1–Z5, in the zone colors every scheme shares (issue #954,
/// `CapyTheme.zone`). Colour only supports: position and text carry the information.
enum RideZoneStyle {
    static func color(_ number: Int) -> Color {
        CapyTheme.zone(number)
    }

    static func name(_ zone: TrainingZones.Zone) -> String {
        switch (zone.kind, zone.number) {
        case (_, 1): return String(localized: "Recovery")
        case (_, 2): return String(localized: "Endurance")
        case (_, 3): return String(localized: "Tempo")
        case (_, 4): return String(localized: "Threshold")
        case (.power, 5): return String(localized: "VO2max")
        case (.heartRate, _): return String(localized: "Maximum")
        default: return String(localized: "Anaerobic")
        }
    }

    /// "Z4 · Threshold"
    static func chipText(_ zone: TrainingZones.Zone) -> String {
        "Z\(zone.number) · \(name(zone))"
    }

    /// "82 % LTHR" or, without an LTHR, "73 % HRmax" (issue #847): the heart rate against the
    /// value its zones come from, so the share and the zone chip beside it agree.
    static func heartRateShareText(_ bpm: Double, profile: PowerProfile?) -> String? {
        guard let share = TrainingZones.heartRateShare(bpm, profile: profile) else { return nil }
        switch share.basis {
        case .threshold: return String(localized: "\(share.percent) % LTHR")
        case .maximum: return String(localized: "\(share.percent) % HRmax")
        }
    }

    /// Where the heart-rate zones come from, for the power profile's zone list (issue #847).
    static func heartRateBasisText(_ table: TrainingZones.HeartRateZoneTable) -> String {
        switch table.basis {
        case .threshold:
            return String(
                localized: """
                From your LTHR of \(table.reference) bpm, after Coggan. The line between zones 2 and 3 is an \
                average, so it sits on the safe side. HRmax counts only without an LTHR.
                """
            )
        case .maximum:
            return String(
                localized: "From your maximum heart rate of \(table.reference) bpm. An LTHR would take its place."
            )
        }
    }

    // The chrome of the ride's graphs (issue #957): a target corridor is grey, like every other
    // non-zone mark (design language §1.3); data keeps its zone colors.
    /// The corridor fill in the graph.
    static let corridorFill = CapyTheme.muted.opacity(0.16)
    /// The corridor's hairlines.
    static let corridorLine = CapyTheme.muted
    /// The graph line and its live dot: the muted text colour, so it reads on the light and the
    /// dark card alike (issue #836).
    static let graphLine = CapyTheme.muted
    /// The bar's track.
    static let barTrack = CapyTheme.surfaceRaised
    /// The bar's marker inside the target.
    static let marker = CapyTheme.ink
    /// The bar's marker and a status outside the target (#957: the caution yellow, never red).
    static let offTarget = CapyTheme.caution
}

extension TargetCorridor.Metric {
    /// The card symbol: power a bolt, heart rate a heart, cadence a crank.
    var symbol: String {
        switch self {
        case .power: return "bolt.fill"
        case .heartRate: return "heart.fill"
        case .cadence: return "arrow.triangle.2.circlepath"
        }
    }

    /// Yellow, red, blue: the zone-4 yellow, the heart-rate red and the zone-2 blue, the same in
    /// every scheme (issue #954).
    var tint: Color {
        switch self {
        case .power: return CapyTheme.zone(4)
        case .heartRate: return CapyTheme.heartRate
        case .cadence: return CapyTheme.zone(2)
        }
    }
}
