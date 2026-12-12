import Foundation

/// The heart-rate brake of a long easy ERG segment (issue #852): rule-based, no AI. Planned by
/// power, held back by heart rate. As the heart rate drifts up over a long ride at the same power
/// (cardiovascular drift), the brake takes the trainer's target down in small steps once the heart
/// rate has stayed above the zone 2 limit for a while, and gives the watts back just as slowly once
/// it stays clearly below. It never goes above the plan and never more than 15 % below it.
///
/// - **Where.** Only in an ERG segment of at least `minimumSegmentSeconds` whose planned target is
///   below `maximumShareOfThreshold` of the FTP, with heart-rate zones in the profile, until the
///   athlete switches the brake off for the ride (`Memory.isOff`).
/// - **Limit.** The upper bound of the segment's planned heart-rate target, else the start of
///   heart-rate zone 3 (84 % LTHR, or 70 % of the maximum heart rate).
/// - **Lower.** From `settleSeconds` into the segment (the heart rate needs about 4–5 minutes to
///   settle after a change of power: a time constant of about 66 s), when the 60-second mean has
///   stayed at or above the limit for `lowerAfterSeconds` and as long since the last step:
///   `stepWatts` less. At about 0.4 bpm per W a step takes about 2 bpm off.
/// - **Raise.** Below the plan, when the 60-second mean has stayed `raiseMarginBPM` or more below
///   the limit for `raiseAfterSeconds` and as long since the last step: `stepWatts` more. Slower
///   up than down, with a margin, so it doesn't swing.
/// - **Floor.** At most `maximumCutShare` of the planned target, rounded down to 5 W; there it
///   holds and tells the athlete once per ride, since more would hide heat, thirst or illness.
/// - **Carry.** A cut still in force at the end of a segment starts the next segment the brake
///   works in at the same cut (the drift doesn't end with the segment); segments between keep
///   their plan.
///
/// Each step is stored on the day as a `RideFormChange` with `watts`, so the live ride, the
/// result, the FIT laps and the export read the same targets.
///
/// Issue #936: never in a segment the heart-rate hold works in (`RideSegment.holdsHeartRate`),
/// and the hold's steps are never carried or summed as brake steps.
nonisolated public enum HeartRateBrake {

    public static let minimumSegmentSeconds = 1_200
    public static let maximumShareOfThreshold = 0.75
    public static let settleSeconds = 300
    public static let meanSeconds = HeartRateControl.meanSeconds
    public static let minimumMeanSamples = HeartRateControl.minimumMeanSamples
    public static let lowerAfterSeconds = 120
    public static let raiseAfterSeconds = 180
    public static let raiseMarginBPM = 5.0
    public static let stepWatts = HeartRateControl.stepWatts
    public static let maximumCutShare = 0.15

    /// What the ride already did with the brake, kept with the running ride
    /// (`ActiveRideState.heartRateBrake`) so an app kill doesn't repeat a step or the notice.
    nonisolated public struct Memory: Codable, Equatable, Sendable {
        /// The athlete switched the brake off for the rest of the ride.
        public var isOff: Bool
        /// The recorded ride second of the last step (or carry).
        public var lastStepSecond: Int?
        /// The athlete was told the brake reached its floor.
        public var floorNoticeShown: Bool

        public init(isOff: Bool = false, lastStepSecond: Int? = nil, floorNoticeShown: Bool = false) {
            self.isOff = isOff
            self.lastStepSecond = lastStepSecond
            self.floorNoticeShown = floorNoticeShown
        }
    }

    /// What the brake does now.
    nonisolated public enum Action: Equatable, Sendable {
        /// `stepWatts` less.
        case lower
        /// `stepWatts` more.
        case raise
        /// The segment starts at the cut the previous brake segment ended with (negative watts).
        case carry(watts: Int)
        /// The floor is reached and the heart rate stays high: tell the athlete, change nothing.
        case floorReached

        /// The watts this action changes the target by.
        public var watts: Int {
            switch self {
            case .lower: -HeartRateBrake.stepWatts
            case .raise: HeartRateBrake.stepWatts
            case .carry(let watts): watts
            case .floorReached: 0
            }
        }
    }

    /// Whether the brake works in `planned` (the segment as planned, without brake steps), ridden
    /// in `mode`.
    public static func applies(
        to planned: RideSegment, mode: RideSegment.Mode, profile: PowerProfile?, memory: Memory
    ) -> Bool {
        guard !memory.isOff, mode == .erg, !planned.holdsHeartRate, planned.seconds >= minimumSegmentSeconds,
              let target = planned.ergTarget, let threshold = profile?.watts(for: .threshold), threshold > 0,
              Double(target) < Double(threshold) * maximumShareOfThreshold,
              !TrainingZones.heartRateZones(profile: profile).isEmpty
        else { return false }
        return limit(of: planned, profile: profile) != nil
    }

    /// The heart rate the brake holds `planned` below: its planned target's upper bound, else the
    /// start of heart-rate zone 3; nil without heart-rate zones.
    public static func limit(of planned: RideSegment, profile: PowerProfile?) -> Double? {
        if let target = planned.heartRate { return target.upper }
        let zones = TrainingZones.heartRateZones(profile: profile)
        return zones.count >= 3 ? zones[2].lower : nil
    }

    /// The largest cut for `planned` in watts (negative): `maximumCutShare` of its target, rounded
    /// down to 5 W.
    public static func floorWatts(of planned: RideSegment) -> Int {
        guard let target = planned.ergTarget else { return 0 }
        let cut = Int(Double(target) * maximumCutShare) / stepWatts * stepWatts
        return -cut
    }

    /// The brake's net cut of segment `index` in watts (0 or negative).
    public static func cut(in changes: [RideFormChange], segment index: Int) -> Int {
        changes.filter { $0.segment == index }.compactMap(\.watts).reduce(0, +)
    }

    /// The 60-second mean heart rate before ride second `second`; nil with fewer than
    /// `minimumMeanSamples` values in it.
    public static func meanHeartRate(_ samples: RideSamples, before second: Int) -> Double? {
        HeartRateControl.meanHeartRate(samples, before: second)
    }

    /// Whether `condition` held for the 60-second mean at every second of the last `seconds`
    /// before `second`; false as soon as a mean is missing.
    private static func held(
        for seconds: Int, before second: Int, samples: RideSamples, _ condition: (Double) -> Bool
    ) -> Bool {
        HeartRateControl.held(
            for: seconds, before: second, value: { meanHeartRate(samples, before: $0) }, condition
        )
    }

    /// Where the ride is (shared with the heart-rate hold).
    public typealias Position = HeartRateControl.Position

    /// What the brake does at `position`, with the day's `changes` so far; nil when nothing is due.
    /// Issue #936: steps in `holdSegments` (the segments the heart-rate hold works in) are the
    /// hold's, never the brake's, so they are neither carried nor counted.
    public static func action(
        at position: Position, samples: RideSamples, profile: PowerProfile?,
        changes allChanges: [RideFormChange], memory: Memory, holdSegments: Set<Int> = []
    ) -> Action? {
        let changes = allChanges.filter { !holdSegments.contains($0.segment) }
        let planned = position.planned, index = position.index, second = position.second
        guard applies(to: planned, mode: position.mode, profile: profile, memory: memory),
              let limit = limit(of: planned, profile: profile)
        else { return nil }
        let floor = floorWatts(of: planned)
        let stepsHere = changes.contains { $0.segment == index && $0.watts != nil }
        if !stepsHere {
            // The cut the last segment the brake worked in ended with; steps only ever happen in
            // segments the brake works in.
            let earlier = changes.filter { $0.segment < index && $0.watts != nil }.map(\.segment)
            if let last = earlier.max() {
                let carried = max(cut(in: changes, segment: last), floor)
                if carried < 0 { return .carry(watts: carried) }
            }
        }
        guard position.intoSegment >= settleSeconds else { return nil }
        let current = cut(in: changes, segment: index)
        let sinceLast = memory.lastStepSecond.map { second - $0 } ?? Int.max
        if sinceLast >= lowerAfterSeconds,
           held(for: lowerAfterSeconds, before: second, samples: samples, { $0 >= limit }) {
            if current - stepWatts >= floor { return .lower }
            return memory.floorNoticeShown ? nil : .floorReached
        }
        if current < 0, sinceLast >= raiseAfterSeconds,
           held(for: raiseAfterSeconds, before: second, samples: samples, { $0 <= limit - raiseMarginBPM }) {
            return .raise
        }
        return nil
    }

    /// One segment's brake in the result: the lowest cut it reached and the cut it ended with,
    /// both in watts (negative or 0).
    nonisolated public struct Summary: Equatable, Sendable {
        public var segment: Int
        public var lowestWatts: Int
        public var lastWatts: Int

        public init(segment: Int, lowestWatts: Int, lastWatts: Int) {
            self.segment = segment
            self.lowestWatts = lowestWatts
            self.lastWatts = lastWatts
        }
    }

    /// Per segment with brake steps, in segment order: the lowest and the last cut. Issue #936:
    /// the steps of `holdSegments` are the heart-rate hold's and left out.
    public static func summaries(_ changes: [RideFormChange], holdSegments: Set<Int> = []) -> [Summary] {
        let steps = changes.filter { $0.watts != nil && !holdSegments.contains($0.segment) }
        let segments = Set(steps.map(\.segment)).sorted()
        return segments.map { segment in
            var running = 0, lowest = 0
            for step in steps where step.segment == segment {
                running += step.watts ?? 0
                lowest = min(lowest, running)
            }
            return Summary(segment: segment, lowestWatts: lowest, lastWatts: running)
        }
    }
}
