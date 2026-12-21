import Foundation

/// The athlete's power profile (issue #462): four reference values from a power test, plus an
/// optional maximum heart rate and lactate threshold heart rate (LTHR, issue #631). Interval targets are written relative to one of the four values
/// ("95–105 % threshold") and resolved to watts just before a ride, with the day's scaling.
///
/// Capybara uses general training terms only, no vendor names. Persisted as JSON in
/// `AthleteProfile.powerProfileData`; every field is optional so later additions decode against
/// older blobs, and a half-filled profile still resolves the targets it can.
nonisolated public struct PowerProfile: Codable, Equatable, Sendable {

    /// The four reference values, ordered from the shortest effort to the longest.
    nonisolated public enum Reference: String, Codable, CaseIterable, Sendable {
        /// Peak power over about 5 s.
        case sprint
        /// Short, very hard efforts, about 1 min.
        case anaerobic
        /// Maximal aerobic power (MAP), the VO2max range, about 5 min.
        case map
        /// Functional threshold power (FTP), about 60 min.
        case threshold

        /// The test duration each value stands for, in seconds.
        public var referenceSeconds: Int {
            switch self {
            case .sprint: return 5
            case .anaerobic: return 60
            case .map: return 300
            case .threshold: return 3600
            }
        }

        /// The short label used in targets ("92–98 % FTP").
        public var abbreviation: String {
            switch self {
            case .sprint: return "Sprint"
            case .anaerobic: return "AC"
            case .map: return "MAP"
            case .threshold: return "FTP"
            }
        }
    }

    public var sprintWatts: Int?
    public var anaerobicWatts: Int?
    public var mapWatts: Int?
    public var thresholdWatts: Int?
    /// Optional, the reference for heart-rate targets and, without an LTHR, the zones.
    public var maxHeartRate: Int?
    /// The day of the test the values come from.
    public var testedAt: Date?
    /// Optional (issue #631): the lactate threshold heart rate. When entered, the heart-rate
    /// zones are worked out from it instead of the maximum (`TrainingZones.heartRateZones`).
    public var thresholdHeartRate: Int?

    public init(
        sprintWatts: Int? = nil, anaerobicWatts: Int? = nil, mapWatts: Int? = nil,
        thresholdWatts: Int? = nil, maxHeartRate: Int? = nil, testedAt: Date? = nil,
        thresholdHeartRate: Int? = nil
    ) {
        self.sprintWatts = sprintWatts
        self.anaerobicWatts = anaerobicWatts
        self.mapWatts = mapWatts
        self.thresholdWatts = thresholdWatts
        self.maxHeartRate = maxHeartRate
        self.testedAt = testedAt
        self.thresholdHeartRate = thresholdHeartRate
    }

    /// Every value of the profile that can change over time (issue #631): the four reference
    /// values and the two heart rates.
    nonisolated public enum Value: String, Codable, CaseIterable, Sendable {
        case sprint, anaerobic, map, threshold, maxHeartRate, thresholdHeartRate

        /// The reference value of a power value; nil for the heart rates.
        public var reference: Reference? {
            switch self {
            case .sprint: return .sprint
            case .anaerobic: return .anaerobic
            case .map: return .map
            case .threshold: return .threshold
            case .maxHeartRate, .thresholdHeartRate: return nil
            }
        }
    }

    /// The heart rate a heart-rate target is written against (issue #631): the maximum (the
    /// default, as before) or the LTHR.
    nonisolated public enum HeartRateReference: String, Codable, CaseIterable, Sendable {
        case maxHeartRate, thresholdHeartRate

        public var value: Value {
            switch self {
            case .maxHeartRate: return .maxHeartRate
            case .thresholdHeartRate: return .thresholdHeartRate
            }
        }
    }

    /// One value; nil (or a non-positive value) = not entered.
    public func value(_ value: Value) -> Int? {
        let stored: Int?
        switch value {
        case .sprint: stored = sprintWatts
        case .anaerobic: stored = anaerobicWatts
        case .map: stored = mapWatts
        case .threshold: stored = thresholdWatts
        case .maxHeartRate: stored = maxHeartRate
        case .thresholdHeartRate: stored = thresholdHeartRate
        }
        guard let stored, stored > 0 else { return nil }
        return stored
    }

    public mutating func setValue(_ newValue: Int?, for value: Value) {
        switch value {
        case .sprint: sprintWatts = newValue
        case .anaerobic: anaerobicWatts = newValue
        case .map: mapWatts = newValue
        case .threshold: thresholdWatts = newValue
        case .maxHeartRate: maxHeartRate = newValue
        case .thresholdHeartRate: thresholdHeartRate = newValue
        }
    }

    /// No value entered at all.
    public var isEmpty: Bool { Value.allCases.allSatisfy { value($0) == nil } }

    /// The same values without the test date: what a history entry keeps.
    public var valuesOnly: PowerProfile {
        var copy = self
        copy.testedAt = nil
        return copy
    }

    /// This profile with every value it lacks taken from `other`.
    public func filled(from other: PowerProfile?) -> PowerProfile {
        guard let other else { return self }
        var filled = self
        for value in Value.allCases where self.value(value) == nil {
            filled.setValue(other.value(value), for: value)
        }
        return filled
    }

    /// The stored watts of one reference value; nil (or a non-positive value) = not entered.
    public func watts(for reference: Reference) -> Int? {
        let value: Int?
        switch reference {
        case .sprint: value = sprintWatts
        case .anaerobic: value = anaerobicWatts
        case .map: value = mapWatts
        case .threshold: value = thresholdWatts
        }
        guard let value, value > 0 else { return nil }
        return value
    }

    public mutating func setWatts(_ watts: Int?, for reference: Reference) {
        switch reference {
        case .sprint: sprintWatts = watts
        case .anaerobic: anaerobicWatts = watts
        case .map: mapWatts = watts
        case .threshold: thresholdWatts = watts
        }
    }

    /// All four values entered — what the power profile form requires before it saves.
    public var isComplete: Bool { Reference.allCases.allSatisfy { watts(for: $0) != nil } }

    /// Plausible input bounds for the power profile fields.
    public static let wattsRange = 30...3000
    public static let maxHeartRateRange = 100...230
    public static let thresholdHeartRateRange = 90...220

    /// The value the trainer is set to: `watts` rounded to the nearest 5 W, never below 5.
    public static func roundedToFive(_ watts: Double) -> Int {
        max(5, Int((watts / 5).rounded()) * 5)
    }

    /// One reference value with the day's scaling applied, unrounded; nil when not entered.
    public func scaledWatts(for reference: Reference, scaling: DailyScaling) -> Double? {
        watts(for: reference).map { Double($0) * scaling.factor(for: reference) }
    }

    /// Resolves a relative power target to absolute watts, rounded to 5 W. Nil when the
    /// reference value isn't entered — the caller then rides the segment without a power target.
    public func resolve(
        _ target: RelativePowerTarget, scaling: DailyScaling = DailyScaling()
    ) -> TargetCorridor.Range? {
        guard let base = scaledWatts(for: target.reference, scaling: scaling) else { return nil }
        return TargetCorridor.Range(
            Double(Self.roundedToFive(base * target.lowerPercent / 100)),
            Double(Self.roundedToFive(base * target.upperPercent / 100))
        )
    }

    /// Resolves a heart-rate target given as % of the maximum heart rate or, since issue #631,
    /// of the LTHR, rounded to whole bpm; nil without that value. Heart rate is never scaled by
    /// the day's form.
    public func resolveHeartRate(
        lowerPercent: Double, upperPercent: Double, of reference: HeartRateReference = .maxHeartRate
    ) -> TargetCorridor.Range? {
        guard let base = value(reference.value).map(Double.init) else { return nil }
        return TargetCorridor.Range(
            (base * lowerPercent / 100).rounded(), (base * upperPercent / 100).rounded()
        )
    }
}

/// A power target relative to one value of the `PowerProfile` (issue #462): "92–98 % FTP".
nonisolated public struct RelativePowerTarget: Codable, Equatable, Sendable {
    public var reference: PowerProfile.Reference
    public var lowerPercent: Double
    public var upperPercent: Double

    public init(_ reference: PowerProfile.Reference, _ lowerPercent: Double, _ upperPercent: Double) {
        self.reference = reference
        self.lowerPercent = min(lowerPercent, upperPercent)
        self.upperPercent = max(lowerPercent, upperPercent)
    }

    private enum CodingKeys: String, CodingKey {
        case reference, lowerPercent, upperPercent
    }

    /// Decoding goes through the normalising initializer, so an inverted pair stays ordered.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            try container.decode(PowerProfile.Reference.self, forKey: .reference),
            try container.decode(Double.self, forKey: .lowerPercent),
            try container.decode(Double.self, forKey: .upperPercent)
        )
    }
}

/// The day's form (issue #462): one percentage for all values plus one per value, chosen just
/// before a ride and valid for that ride only. Overall and single percentages multiply:
/// profile × (1 + overall) × (1 + single); rounding to 5 W happens after.
nonisolated public struct DailyScaling: Codable, Equatable, Sendable {
    /// The slider range in percent, in 1 % steps.
    public static let percentRange = -10...10

    public var overallPercent: Int
    public var sprintPercent: Int
    public var anaerobicPercent: Int
    public var mapPercent: Int
    public var thresholdPercent: Int

    public init(
        overallPercent: Int = 0, sprintPercent: Int = 0, anaerobicPercent: Int = 0,
        mapPercent: Int = 0, thresholdPercent: Int = 0
    ) {
        self.overallPercent = overallPercent
        self.sprintPercent = sprintPercent
        self.anaerobicPercent = anaerobicPercent
        self.mapPercent = mapPercent
        self.thresholdPercent = thresholdPercent
    }

    public func percent(for reference: PowerProfile.Reference) -> Int {
        switch reference {
        case .sprint: return sprintPercent
        case .anaerobic: return anaerobicPercent
        case .map: return mapPercent
        case .threshold: return thresholdPercent
        }
    }

    /// Sets one value's percentage, clamped to `percentRange`.
    public mutating func setPercent(_ percent: Int, for reference: PowerProfile.Reference) {
        let clamped = Self.clamp(percent)
        switch reference {
        case .sprint: sprintPercent = clamped
        case .anaerobic: anaerobicPercent = clamped
        case .map: mapPercent = clamped
        case .threshold: thresholdPercent = clamped
        }
    }

    /// Sets the overall percentage, clamped to `percentRange`.
    public mutating func setOverall(_ percent: Int) {
        overallPercent = Self.clamp(percent)
    }

    /// The multiplier for a value: (1 + overall) × (1 + single).
    public func factor(for reference: PowerProfile.Reference) -> Double {
        (1 + Double(overallPercent) / 100) * (1 + Double(percent(for: reference)) / 100)
    }

    /// No adjustment at all.
    public var isNeutral: Bool {
        overallPercent == 0 && PowerProfile.Reference.allCases.allSatisfy { percent(for: $0) == 0 }
    }

    static func clamp(_ percent: Int) -> Int {
        min(percentRange.upperBound, max(percentRange.lowerBound, percent))
    }

    // Tolerant decoding: a missing percentage reads as 0.
    private enum CodingKeys: String, CodingKey {
        case overallPercent, sprintPercent, anaerobicPercent, mapPercent, thresholdPercent
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        overallPercent = try container.decodeIfPresent(Int.self, forKey: .overallPercent) ?? 0
        sprintPercent = try container.decodeIfPresent(Int.self, forKey: .sprintPercent) ?? 0
        anaerobicPercent = try container.decodeIfPresent(Int.self, forKey: .anaerobicPercent) ?? 0
        mapPercent = try container.decodeIfPresent(Int.self, forKey: .mapPercent) ?? 0
        thresholdPercent = try container.decodeIfPresent(Int.self, forKey: .thresholdPercent) ?? 0
    }
}

/// What a ride was resolved with (issue #462): the profile values at the start and the day's
/// scaling. Stamped on the day when the ride starts, so the live ride, its result and the export
/// all read the same targets, and Claude can later see which reference values applied.
nonisolated public struct AppliedRideScaling: Codable, Equatable, Sendable {
    public var profile: PowerProfile?
    public var scaling: DailyScaling

    public init(profile: PowerProfile?, scaling: DailyScaling) {
        self.profile = profile
        self.scaling = scaling
    }

    /// Applies the day's form to segments written in absolute watts (Claude's plans, #446).
    /// Their reference value is unknown, so only the overall percentage applies; with 0 % the
    /// planned watts stay exactly as written (no rounding).
    public func applyToAbsolute(_ segments: [RideSegment]) -> [RideSegment] {
        guard scaling.overallPercent != 0 else { return segments }
        let factor = 1 + Double(scaling.overallPercent) / 100
        return segments.map { segment in
            var scaled = segment
            scaled.power = segment.power.map {
                TargetCorridor.Range(
                    Double(PowerProfile.roundedToFive($0.lower * factor)),
                    Double(PowerProfile.roundedToFive($0.upper * factor))
                )
            }
            scaled.ergWatts = segment.ergWatts.map { PowerProfile.roundedToFive(Double($0) * factor) }
            return scaled
        }
    }
}
