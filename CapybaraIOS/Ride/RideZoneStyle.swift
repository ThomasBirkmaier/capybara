import SwiftUI
import CapybaraTraining

/// Colours and names of the training zones on the ride screens (issue #466, mockup values in
/// `docs/design/ride-view.md` §11). Power uses Z1–Z6, heart rate Z1–Z5 in the
/// same colours. Colour only supports: position and text carry the information.
enum RideZoneStyle {
    static func color(_ number: Int) -> Color {
        switch number {
        case 1: return Color(red: 142 / 255, green: 155 / 255, blue: 179 / 255)
        case 2: return Color(red: 92 / 255, green: 184 / 255, blue: 217 / 255)
        case 3: return Color(red: 92 / 255, green: 217 / 255, blue: 169 / 255)
        case 4: return Color(red: 242 / 255, green: 201 / 255, blue: 76 / 255)
        case 5: return Color(red: 255 / 255, green: 159 / 255, blue: 92 / 255)
        default: return Color(red: 255 / 255, green: 95 / 255, blue: 168 / 255)
        }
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

    // Mockup colours of the card chrome.
    /// The corridor fill in the graph.
    static let corridorFill = Color(red: 141 / 255, green: 126 / 255, blue: 1).opacity(0.20)
    /// The corridor's hairlines.
    static let corridorLine = Color(red: 190 / 255, green: 182 / 255, blue: 1).opacity(0.95)
    /// The graph line and its live dot: the text colour, softened, so it reads on the light and
    /// the dark card alike (issue #836).
    static let graphLine = Color.primary.opacity(0.55)
    /// The bar's track.
    static let barTrack = CapyTheme.surfaceRaised
    /// The bar's target band and its edge.
    static let barBand = Color(red: 141 / 255, green: 126 / 255, blue: 1)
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

    /// Yellow, red, blue (mockup).
    var tint: Color {
        switch self {
        case .power: return Color(red: 242 / 255, green: 201 / 255, blue: 76 / 255)
        case .heartRate: return Color(red: 1, green: 90 / 255, blue: 100 / 255)
        case .cadence: return Color(red: 92 / 255, green: 184 / 255, blue: 1)
        }
    }
}
