import Foundation

/// Training zones for the ride view (issues #462, #466): power zones from the threshold power
/// (FTP), heart-rate zones from the lactate threshold heart rate (LTHR, issue #631) when the
/// profile has one, else from the maximum heart rate. Pure "value → zone" lookups with each
/// zone's bounds in watts or bpm, so the view only draws.
///
/// Bounds are lower-inclusive: exactly 55 % FTP is Z2, exactly 105 % is Z5.
nonisolated public enum TrainingZones {

    nonisolated public enum Kind: String, CaseIterable, Sendable {
        /// Six zones from FTP: Recovery, Endurance, Tempo, Threshold, VO2max, Anaerobic.
        case power
        /// Five zones from the maximum heart rate, or from the LTHR (`thresholdHeartRateBoundsPercent`):
        /// Recovery, Endurance, Tempo, Threshold, Maximum.
        case heartRate

        /// Lower bound of zones 2… in percent of the reference value; zone 1 starts at 0.
        var lowerBoundsPercent: [Double] {
            switch self {
            case .power: return [55, 75, 90, 105, 120]
            case .heartRate: return [60, 70, 80, 90]
            }
        }

        public var zoneCount: Int { lowerBoundsPercent.count + 1 }
    }

    /// Issue #631: the lower bounds of heart-rate zones 2… in percent of the LTHR, after Friel's
    /// cycling zones with 5a–5c as one Z5 (Z1 < 81 %, Z2 81–89 %, Z3 90–93 %, Z4 94–99 %, Z5 ≥ 100 %).
    static let thresholdHeartRateBoundsPercent: [Double] = [81, 90, 94, 100]

    /// One zone in absolute units. `lower` is 0 for zone 1; `upper` is nil for the open top zone.
    nonisolated public struct Zone: Equatable, Sendable {
        public let kind: Kind
        /// 1-based zone number ("Z4").
        public let number: Int
        public let lower: Double
        public let upper: Double?

        public func contains(_ value: Double) -> Bool {
            value >= lower && (upper.map { value < $0 } ?? true)
        }
    }

    /// Every zone of `kind` for the reference value (FTP in watts, or max heart rate in bpm).
    /// Empty without a positive reference — no profile means no zones.
    public static func zones(_ kind: Kind, reference: Int?) -> [Zone] {
        zones(kind, reference: reference, lowerBoundsPercent: kind.lowerBoundsPercent)
    }

    /// The power zones of `profile`; empty without an FTP.
    public static func powerZones(profile: PowerProfile?) -> [Zone] {
        zones(.power, reference: profile?.watts(for: .threshold))
    }

    /// The heart-rate zones of `profile` (issue #631): from its LTHR when entered, else from its
    /// maximum heart rate; empty without either.
    public static func heartRateZones(profile: PowerProfile?) -> [Zone] {
        if let threshold = profile?.value(.thresholdHeartRate) {
            return zones(.heartRate, reference: threshold, lowerBoundsPercent: thresholdHeartRateBoundsPercent)
        }
        return zones(.heartRate, reference: profile?.value(.maxHeartRate))
    }

    private static func zones(_ kind: Kind, reference: Int?, lowerBoundsPercent: [Double]) -> [Zone] {
        guard let reference, reference > 0 else { return [] }
        let base = Double(reference)
        let bounds = [0] + lowerBoundsPercent.map { base * $0 / 100 }
        return bounds.enumerated().map { index, lower in
            Zone(
                kind: kind, number: index + 1, lower: lower,
                upper: index + 1 < bounds.count ? bounds[index + 1] : nil
            )
        }
    }

    /// The zone `value` falls into; nil without a reference or for a negative value.
    public static func zone(for value: Double, _ kind: Kind, reference: Int?) -> Zone? {
        guard value >= 0 else { return nil }
        return zones(kind, reference: reference).last { value >= $0.lower }
    }

    /// The power zone of `watts` in `profile`, if FTP is entered.
    public static func powerZone(for watts: Double, profile: PowerProfile?) -> Zone? {
        zone(for: watts, .power, reference: profile?.watts(for: .threshold))
    }

    /// The heart-rate zone of `bpm` in `profile`, if the LTHR or the maximum heart rate is entered.
    public static func heartRateZone(for bpm: Double, profile: PowerProfile?) -> Zone? {
        guard bpm >= 0 else { return nil }
        return heartRateZones(profile: profile).last { bpm >= $0.lower }
    }

    /// The fixed scale the ride screen shows the heart rate on (issue #836): from 85 % of zone
    /// 2's lower bound to 110 % of the top zone's lower bound, so every zone has its place and
    /// only the marker moves, the same in every segment. A planned heart-rate target outside it
    /// widens it. nil with fewer than three zones (no LTHR or maximum heart rate).
    public static func heartRateScale(
        zones: [Zone], target: TargetCorridor.Range? = nil
    ) -> ClosedRange<Double>? {
        guard zones.count >= 3, let top = zones.last else { return nil }
        var lower = zones[1].lower * 0.85
        var upper = top.lower * 1.1
        if let target {
            lower = min(lower, target.lower)
            upper = max(upper, target.upper)
        }
        return lower...upper
    }

    /// The power zone number for an intensity given as % of FTP, without a profile — for
    /// drawing a relative target's zone color.
    public static func powerZoneNumber(forPercentOfFTP percent: Double) -> Int {
        let bounds = Kind.power.lowerBoundsPercent
        return (bounds.lastIndex { percent >= $0 }.map { $0 + 2 }) ?? 1
    }
}
