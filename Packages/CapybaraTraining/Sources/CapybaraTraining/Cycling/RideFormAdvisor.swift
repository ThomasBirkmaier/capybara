import Foundation

/// The hint during a steady ERG segment when heart rate and power don't match (issue #468):
/// rule-based, no AI, and nothing changes without the rider's tap.
///
/// - **When.** Only in an ERG segment of at least `minimumSegmentSeconds`, from
///   `settleSeconds` into it (the heart rate lags behind the power), with heart rate and power
///   recorded and both FTP and heart-rate zones (LTHR or maximum heart rate) in the ride's profile.
/// - **Rule.** Over the last `windowSeconds`, at least `requiredShare` of the seconds with power
///   and heart rate have the heart-rate zone `zoneGap` or more above the power zone → suggest
///   `lowerPercent` ("Heart rate high for this power"). The other way round, in a segment whose
///   target is at most Z`raiseUpToZone` → suggest `raisePercent`.
/// - **Locks** (`Memory`). At most one hint per segment, whether it was taken, declined or
///   ignored; after a "No" none in that direction for the rest of the ride.
nonisolated public enum RideFormAdvisor {

    public static let minimumSegmentSeconds = 360
    public static let settleSeconds = 180
    public static let windowSeconds = 180
    public static let requiredShare = 0.9
    public static let zoneGap = 2
    public static let lowerPercent = -5
    public static let raisePercent = 3
    public static let raiseUpToZone = 3

    nonisolated public enum Direction: String, Codable, Equatable, Sendable {
        /// The heart rate runs high for the power: lower the form.
        case lower
        /// The heart rate runs low for an easy power: raise the form.
        case raise

        public var percent: Int { self == .lower ? RideFormAdvisor.lowerPercent : RideFormAdvisor.raisePercent }
    }

    /// One hint for one segment.
    nonisolated public struct Advice: Codable, Equatable, Sendable {
        public var segment: Int
        public var direction: Direction

        public init(segment: Int, direction: Direction) {
            self.segment = segment
            self.direction = direction
        }
    }

    /// What the ride already showed and was told, kept with the running ride
    /// (`ActiveRideState.formAdvice`) so minimizing or an app kill doesn't bring a hint back.
    nonisolated public struct Memory: Codable, Equatable, Sendable {
        /// Segments that had a hint.
        public var hintedSegments: [Int] = []
        /// Directions the rider said "No" to.
        public var declined: [Direction] = []
        /// The hint on screen, until it is answered or its segment ends.
        public var pending: Advice?

        public init(hintedSegments: [Int] = [], declined: [Direction] = [], pending: Advice? = nil) {
            self.hintedSegments = hintedSegments
            self.declined = declined
            self.pending = pending
        }

        /// The hint to show in `segment`, if one is pending there.
        public func pending(in segment: Int) -> Advice? {
            pending?.segment == segment ? pending : nil
        }

        /// Shows `advice`: pending now, and its segment can't get another.
        public mutating func show(_ advice: Advice) {
            pending = advice
            if !hintedSegments.contains(advice.segment) { hintedSegments.append(advice.segment) }
        }

        /// The rider took the hint.
        public mutating func accept() {
            pending = nil
        }

        /// The rider said "No": no hint in that direction for the rest of the ride.
        public mutating func decline() {
            if let direction = pending?.direction, !declined.contains(direction) { declined.append(direction) }
            pending = nil
        }
    }

    /// Where the ride is: segment `index` (`segment`, ridden in `mode`), `intoSegment` seconds in.
    nonisolated public struct Position: Equatable, Sendable {
        public var segment: RideSegment
        public var index: Int
        public var mode: RideSegment.Mode
        public var intoSegment: Int

        public init(segment: RideSegment, index: Int, mode: RideSegment.Mode, intoSegment: Int) {
            self.segment = segment
            self.index = index
            self.mode = mode
            self.intoSegment = intoSegment
        }
    }

    /// A new hint at `position`, with the recording up to ride second `second`; nil when none
    /// is due.
    ///
    /// Issue #852: none in a segment the heart-rate brake works in (`brakeWorks`), which already
    /// answers a heart rate running high there. Issue #936: none in a segment marked to hold the
    /// heart rate, whose watts follow the heart rate already. Issue #1144: none once the rider
    /// has moved the efforts by hand (`movedByHand`); they have said how hard they want it.
    public static func advice(
        at position: Position, second: Int, samples: RideSamples, profile: PowerProfile?, memory: Memory,
        brakeWorks: Bool = false, movedByHand: Bool = false
    ) -> Advice? {
        let segment = position.segment, index = position.index, mode = position.mode
        let intoSegment = position.intoSegment
        guard !brakeWorks, !movedByHand, !segment.holdsHeartRate, mode == .erg,
              segment.seconds >= minimumSegmentSeconds, intoSegment >= settleSeconds,
              !memory.hintedSegments.contains(index), memory.pending == nil,
              profile?.watts(for: .threshold) != nil, !TrainingZones.heartRateZones(profile: profile).isEmpty
        else { return nil }
        let end = min(second, samples.count)
        let start = max(0, end - windowSeconds)
        var gaps: [Int] = []
        for offset in start..<end {
            guard let watts = samples.power[offset], watts > 0, let bpm = samples.heartRate[offset],
                  let powerZone = TrainingZones.powerZone(for: Double(watts), profile: profile),
                  let heartRateZone = TrainingZones.heartRateZone(for: Double(bpm), profile: profile) else { continue }
            gaps.append(heartRateZone.number - powerZone.number)
        }
        let needed = Int((Double(windowSeconds) * requiredShare).rounded(.up))
        guard gaps.count >= needed else { return nil }
        if !memory.declined.contains(.lower), gaps.filter({ $0 >= zoneGap }).count >= needed {
            return Advice(segment: index, direction: .lower)
        }
        let targetZone = segment.power.flatMap { TrainingZones.powerZone(for: $0.midpoint, profile: profile) }
        if !memory.declined.contains(.raise), let targetZone, targetZone.number <= raiseUpToZone,
           gaps.filter({ $0 <= -zoneGap }).count >= needed {
            return Advice(segment: index, direction: .raise)
        }
        return nil
    }
}

/// A form change taken during a ride (issue #468): from segment `segment` on, the power targets
/// are `percent` higher or lower. `second` is the ride time it was taken at, for the result and
/// the export. Stored on the day (`TrainingDay.rideFormChanges`), so the live ride, its result,
/// the FIT laps and the export all read the same targets.
///
/// Issue #852: a step of the heart-rate brake (`HeartRateBrake`) carries `watts` instead (and
/// `percent` 0): it moves the targets of segment `segment` alone by that many watts. nil for a
/// form change, and in data from before #852.
///
/// Issue #1144: the rider moving the efforts by hand carries `effortPercent` and `effortSegments`
/// instead (and `percent` 0, so a reader that doesn't know them shows the plan rather than a cut
/// of the recoveries): from this second on, the targets of those segments stand at
/// `effortPercent` of the plan. The last change naming a segment counts, they don't add up.
nonisolated public struct RideFormChange: Codable, Equatable, Sendable {
    public var segment: Int
    public var second: Int
    public var percent: Int
    public var watts: Int?
    public var effortPercent: Int?
    public var effortSegments: [Int]?

    public init(
        segment: Int, second: Int, percent: Int, watts: Int? = nil, effortPercent: Int? = nil,
        effortSegments: [Int]? = nil
    ) {
        self.segment = segment
        self.second = second
        self.percent = percent
        self.watts = watts
        self.effortPercent = effortPercent
        self.effortSegments = effortSegments
    }

    /// Whether this is a step of the heart-rate brake (issue #852).
    public var isBrakeStep: Bool { watts != nil }

    /// Whether the rider moved the efforts by hand (issue #1144).
    public var isEffortChange: Bool { effortPercent != nil }

    /// Issue #1144: how far segment `index` stands from the plan by hand, in percent; 0 when no
    /// change names it.
    public static func effortPercent(in changes: [RideFormChange], segment index: Int) -> Int {
        changes.last { $0.isEffortChange && $0.effortSegments?.contains(index) == true }?.effortPercent ?? 0
    }

    /// `segments` with every form change applied from its segment on and the efforts moved by hand
    /// (issue #1144), power and ERG watts rounded to 5 W once, and then each brake step's watts added
    /// to its own segment (issue #852); unchanged without changes.
    public static func apply(_ changes: [RideFormChange], to segments: [RideSegment]) -> [RideSegment] {
        guard !changes.isEmpty else { return segments }
        return segments.enumerated().map { index, segment in
            let form = changes.filter { !$0.isBrakeStep && $0.segment <= index }
                .reduce(1.0) { $0 * (1 + Double($1.percent) / 100) }
            let factor = form * (1 + Double(effortPercent(in: changes, segment: index)) / 100)
            let brake = HeartRateBrake.cut(in: changes, segment: index)
            guard factor != 1 || brake != 0 else { return segment }
            var scaled = segment
            if factor != 1 {
                scaled.power = segment.power.map {
                    TargetCorridor.Range(
                        Double(PowerProfile.roundedToFive($0.lower * factor)),
                        Double(PowerProfile.roundedToFive($0.upper * factor))
                    )
                }
                scaled.ergWatts = segment.ergWatts.map { PowerProfile.roundedToFive(Double($0) * factor) }
            }
            if brake != 0 {
                let shift = Double(brake)
                scaled.power = scaled.power.map {
                    TargetCorridor.Range(max(0, $0.lower + shift), max(0, $0.upper + shift))
                }
                scaled.ergWatts = scaled.ergWatts.map { max(0, $0 + brake) }
            }
            return scaled
        }
    }
}
