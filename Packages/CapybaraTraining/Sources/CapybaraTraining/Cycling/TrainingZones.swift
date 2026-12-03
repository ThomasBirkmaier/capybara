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

    /// Issue #849: the lower bounds of heart-rate zones 2… in percent of the LTHR, after
    /// Coggan's levels 1–5 (Z1 < 69 %, Z2 69–83 %, Z3 84–94 %, Z4 95–105 %, Z5 ≥ 106 %). Until #849
    /// they followed Friel (81/90/94/100 %), whose zone 2 reached well into tempo by power.
    /// The border of zones 2 and 3 is a cautious average, not a measured aerobic threshold.
    static let thresholdHeartRateBoundsPercent: [Double] = [69, 84, 95, 106]

    /// Issue #849: the lower bounds of the split easy / middle / hard (Seiler's three zones: below the
    /// first threshold, between the thresholds, above the second) in percent of each reference. The
    /// second threshold is the LTHR or the FTP itself, so "hard" starts at 100 % LTHR, not at the
    /// start of heart-rate zone 5 (106 %). Power and the maximum heart rate keep the split they had
    /// as zones 1–2, 3–4 and 5 and above.
    static let powerIntensityBoundsPercent: [Double] = [75, 105]
    static let thresholdHeartRateIntensityBoundsPercent: [Double] = [84, 100]
    static let maxHeartRateIntensityBoundsPercent: [Double] = [70, 90]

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

    /// Issue #849: the three intensity bands of `profile` for power (easy, middle, hard as zones 1–3);
    /// empty without an FTP.
    public static func powerIntensityZones(profile: PowerProfile?) -> [Zone] {
        zones(.power, reference: profile?.watts(for: .threshold), lowerBoundsPercent: powerIntensityBoundsPercent)
    }

    /// Issue #849: the three intensity bands of `profile` for heart rate: from its LTHR when entered
    /// (hard from 100 %), else from its maximum heart rate; empty without either.
    public static func heartRateIntensityZones(profile: PowerProfile?) -> [Zone] {
        if let threshold = profile?.value(.thresholdHeartRate) {
            return zones(
                .heartRate, reference: threshold, lowerBoundsPercent: thresholdHeartRateIntensityBoundsPercent
            )
        }
        return zones(
            .heartRate, reference: profile?.value(.maxHeartRate), lowerBoundsPercent: maxHeartRateIntensityBoundsPercent
        )
    }

    /// Which heart rate the heart-rate zones are worked out from (issue #847).
    nonisolated public enum HeartRateBasis: Equatable, Sendable {
        /// The lactate threshold heart rate, after Coggan (issue #849).
        case threshold
        /// The maximum heart rate, without an LTHR.
        case maximum
    }

    /// The heart-rate zones of a profile as the power profile screen lists them (issue #847):
    /// the value they come from, and each zone with its first and last whole bpm.
    nonisolated public struct HeartRateZoneTable: Equatable, Sendable {
        public let basis: HeartRateBasis
        /// The heart rate the zones come from, in bpm.
        public let reference: Int
        public let rows: [HeartRateZoneRow]
    }

    /// The heart rate the zones of `profile` come from: the LTHR when entered, else the maximum
    /// heart rate; nil without either. The same choice `heartRateZones(profile:)` makes.
    public static func heartRateBasis(profile: PowerProfile?) -> (basis: HeartRateBasis, bpm: Int)? {
        if let threshold = profile?.value(.thresholdHeartRate) { return (.threshold, threshold) }
        if let maximum = profile?.value(.maxHeartRate) { return (.maximum, maximum) }
        return nil
    }

    /// The table of `profile`'s heart-rate zones; nil without an LTHR or maximum heart rate.
    /// A zone holds a bpm from its lower bound up to below the next one's (`Zone.contains`), so
    /// its first whole bpm is its lower bound rounded up and its last is one below the next
    /// zone's first.
    public static func heartRateZoneTable(profile: PowerProfile?) -> HeartRateZoneTable? {
        guard let source = heartRateBasis(profile: profile) else { return nil }
        let zones = heartRateZones(profile: profile)
        let firsts = zones.map { Int($0.lower.rounded(.up)) }
        let percent = { (bpm: Double) in Int((bpm / Double(source.bpm) * 100).rounded()) }
        let rows = zones.indices.map { index in
            HeartRateZoneRow(
                zone: zones[index], firstBPM: firsts[index],
                lastBPM: index + 1 < firsts.count ? firsts[index + 1] - 1 : nil,
                lowerPercent: percent(zones[index].lower), upperPercent: zones[index].upper.map(percent)
            )
        }
        return HeartRateZoneTable(basis: source.basis, reference: source.bpm, rows: rows)
    }

    /// The heart rates as typed in the power profile, before Save (issue #847): a field holding a
    /// whole number in its range counts, anything else as not entered. The zone list follows it.
    public static func typedHeartRates(maximum: String, threshold: String) -> PowerProfile {
        func parsed(_ text: String, in range: ClosedRange<Int>) -> Int? {
            guard let value = Int(text.trimmingCharacters(in: .whitespaces)), range.contains(value) else { return nil }
            return value
        }
        return PowerProfile(
            maxHeartRate: parsed(maximum, in: PowerProfile.maxHeartRateRange),
            thresholdHeartRate: parsed(threshold, in: PowerProfile.thresholdHeartRateRange)
        )
    }

    /// The heart rate as a share of the value the zones come from, in whole percent (issue
    /// #847): of the LTHR when the zones come from it, else of the maximum; nil without either.
    public static func heartRateShare(_ bpm: Double, profile: PowerProfile?) -> (percent: Int, basis: HeartRateBasis)? {
        guard bpm >= 0, let source = heartRateBasis(profile: profile) else { return nil }
        return (Int((bpm / Double(source.bpm) * 100).rounded()), source.basis)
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

/// One zone of `TrainingZones.HeartRateZoneTable` (issue #847); top level to keep type nesting
/// at one level.
nonisolated public struct HeartRateZoneRow: Equatable, Sendable {
    public let zone: TrainingZones.Zone
    /// The lowest whole bpm in the zone; 0 for zone 1.
    public let firstBPM: Int
    /// The highest whole bpm in the zone; nil for the open top zone.
    public let lastBPM: Int?
    /// The zone's bounds in whole percent of the value the zones come from: 0 for zone 1, and no
    /// upper one for the open top zone.
    public let lowerPercent: Int
    public let upperPercent: Int?
}
