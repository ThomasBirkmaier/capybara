import Foundation

/// The heart-rate hold (issue #936): rule-based, no AI. In an ERG segment Claude planned as a
/// heart-rate band in % of the LTHR (`RideSegment.heartRateHold`), the trainer's watts follow the
/// heart rate instead of the plan. The planned watts are only where it starts.
///
/// The heart rate answers a change of power only after minutes (a time constant of about 66 s),
/// so judging the heart rate as it is would step too often and swing. The hold judges the steady
/// heart rate it predicts instead: the 60-second mean plus what the last change of power has yet
/// to add (`bpmPerWatt` × (the target − the measured power through the same lag)). Simulated on
/// 48 steady rides, that kept the 60-second mean in a band of 8 bpm about 92 % of the time with
/// two or three changes an hour and no swinging, for a heart rate answering at 0.2 to 0.8 bpm/W
/// and with a lag of 30 to 130 s.
///
/// - **Where.** In an ERG segment marked to hold that has a heart-rate target, with an FTP in the
///   profile, until the athlete switches it off for the ride (`Memory.isOff`).
/// - **Settle.** The first `settleSeconds` of the segment ride the start target.
/// - **Lower.** When the predicted heart rate stayed at or above the band's upper bound at every
///   second of the last `lowerAfterSeconds` and as long since the last step: `stepWatts` less.
/// - **Raise.** When it stayed at or below the lower bound for `raiseAfterSeconds` and as long
///   since the last step: `stepWatts` more. Slower up than down.
/// - **Ceiling.** `maximumShareOfThreshold` of the FTP, rounded down to 5 W (the start target
///   where that is higher). Above the plan is allowed: holding the heart rate is the point.
/// - **Floor.** `maximumCutShare` of the start target below it, rounded down to 5 W; there it holds
///   and tells the athlete once per ride, since more would hide heat, thirst or illness.
/// - **Quiet.** A second without power or below half the target in the 60 seconds a prediction
///   looks back on (a pedalling pause) makes that prediction missing; after an interruption of the
///   checks (a paused stopwatch, the app in the background, a restart) no step follows for
///   `quietSeconds` (`Memory.resuming`).
/// - **Off.** The segment keeps the watts it was last held at.
/// - **No carry.** Each hold segment starts at its own start target.
///
/// Each step is stored on the day as a `RideFormChange` with `watts`, like the brake's, so the live
/// ride, the result, the FIT laps and the export read the same targets.
nonisolated public enum HeartRateHold {

    public static let settleSeconds = 480
    public static let bpmPerWatt = 0.35
    public static let lagSeconds = 66.0
    public static let lowerAfterSeconds = 60
    public static let raiseAfterSeconds = 90
    public static let stepWatts = HeartRateControl.stepWatts
    public static let maximumShareOfThreshold = 0.75
    public static let maximumCutShare = 0.25
    public static let minimumBandBPM = 8.0
    /// More clock time than this between two checks is an interruption.
    public static let interruptionSeconds: TimeInterval = 5
    public static let quietSeconds = 60
    /// Plan rules (`InterchangePlanValidator`): a hold segment lasts at least 20 minutes and its
    /// band reaches at most 94 % of the LTHR.
    public static let minimumSegmentSeconds = 1_200
    public static let maximumThresholdHeartRatePercent = 94.0

    /// What the ride already did with the hold, kept with the running ride
    /// (`ActiveRideState.heartRateHold`) so an app kill doesn't repeat a step or the notice.
    nonisolated public struct Memory: Codable, Equatable, Sendable {
        /// The athlete switched the hold off for the rest of the ride.
        public var isOff: Bool
        /// The recorded ride second of the last step.
        public var lastStepSecond: Int?
        /// The athlete was told the hold reached its floor.
        public var floorNoticeShown: Bool
        /// No step before this recorded second (after an interruption of the checks).
        public var quietUntilSecond: Int?

        public init(
            isOff: Bool = false, lastStepSecond: Int? = nil, floorNoticeShown: Bool = false,
            quietUntilSecond: Int? = nil
        ) {
            self.isOff = isOff
            self.lastStepSecond = lastStepSecond
            self.floorNoticeShown = floorNoticeShown
            self.quietUntilSecond = quietUntilSecond
        }

        /// The memory for a check at ride second `second`, `gap` seconds of clock time after the
        /// last check (nil: no check yet since the screen came up, as after a restart): after an
        /// interruption no step follows for `quietSeconds`.
        public func resuming(after gap: TimeInterval?, at second: Int) -> Memory {
            guard gap.map({ $0 > HeartRateHold.interruptionSeconds }) ?? true else { return self }
            var memory = self
            memory.quietUntilSecond = max(quietUntilSecond ?? 0, second + HeartRateHold.quietSeconds)
            return memory
        }
    }

    /// What the hold does now.
    nonisolated public enum Action: Equatable, Sendable {
        case lower
        case raise
        /// The floor is reached and the heart rate stays high: tell the athlete, change nothing.
        case floorReached

        /// The watts this action changes the target by.
        public var watts: Int {
            switch self {
            case .lower: -HeartRateHold.stepWatts
            case .raise: HeartRateHold.stepWatts
            case .floorReached: 0
            }
        }
    }

    /// What one check reads: the ride's samples, the profile, and the clock time since the last
    /// check (nil: the first since the screen came up).
    nonisolated public struct Reading: Sendable {
        public var samples: RideSamples
        public var profile: PowerProfile?
        public var gap: TimeInterval?

        public init(_ samples: RideSamples, _ profile: PowerProfile?, gap: TimeInterval?) {
            self.samples = samples
            self.profile = profile
            self.gap = gap
        }
    }

    // MARK: - Plan

    /// A band of at least `minimumBandBPM` around the middle of `band`: narrower ones swing.
    public static func widenedBand(_ band: TargetCorridor.Range) -> TargetCorridor.Range {
        guard band.upper - band.lower < minimumBandBPM else { return band }
        let half = minimumBandBPM / 2
        return TargetCorridor.Range(band.midpoint - half, band.midpoint + half)
    }

    /// Whether the hold works in `planned` (the segment as planned, without steps), ridden in `mode`.
    public static func applies(
        to planned: RideSegment, mode: RideSegment.Mode, profile: PowerProfile?, memory: Memory
    ) -> Bool {
        guard !memory.isOff, mode == .erg, planned.holdsHeartRate, planned.ergTarget != nil,
              let threshold = profile?.watts(for: .threshold), threshold > 0
        else { return false }
        return true
    }

    /// The highest target in watts: `maximumShareOfThreshold` of the FTP, rounded down to 5 W, or
    /// the start target where that is higher; nil without either.
    public static func ceilingWatts(of planned: RideSegment, profile: PowerProfile?) -> Int? {
        guard let start = planned.ergTarget, let threshold = profile?.watts(for: .threshold) else { return nil }
        let cap = Int(Double(threshold) * maximumShareOfThreshold) / stepWatts * stepWatts
        return max(cap, start)
    }

    /// The largest cut below the start target in watts (negative): `maximumCutShare` of it,
    /// rounded down to 5 W.
    public static func floorWatts(of planned: RideSegment) -> Int {
        guard let start = planned.ergTarget else { return 0 }
        return -(Int(Double(start) * maximumCutShare) / stepWatts * stepWatts)
    }

    /// The planned seconds of `segments` the hold works in (the day's chip).
    public static func holdSeconds(_ segments: [RideSegment]) -> Int {
        segments.filter(\.holdsHeartRate).reduce(0) { $0.saturatingAdd(max(0, $1.seconds)) }
    }

    /// `band` in % of the LTHR of `profile`, rounded; nil without an LTHR.
    public static func percentOfThreshold(
        _ band: TargetCorridor.Range, profile: PowerProfile?
    ) -> TargetCorridor.Range? {
        guard let threshold = profile?.value(.thresholdHeartRate), threshold > 0 else { return nil }
        let base = Double(threshold)
        return TargetCorridor.Range((band.lower / base * 100).rounded(), (band.upper / base * 100).rounded())
    }

    // MARK: - Prediction

    /// The predicted steady heart rate per ride second of one hold segment.
    nonisolated public struct Prediction: Sendable {
        let samples: RideSamples
        let segmentStart: Int
        let startWatts: Int
        let steps: [RideFormChange]
        /// The measured power through the lag, per ride second from `segmentStart`.
        let lagged: [Double]

        /// `steps` are the segment's own steps (with `watts`); `segmentStart` its first recorded second.
        public init(
            samples: RideSamples, segmentStart: Int, upTo second: Int, startWatts: Int, steps: [RideFormChange]
        ) {
            let first = max(0, segmentStart)
            self.samples = samples
            self.segmentStart = first
            self.startWatts = startWatts
            self.steps = steps
            var lag = Double(startWatts)
            var lagged: [Double] = []
            let end = min(second, samples.count)
            if end > first {
                lagged.reserveCapacity(end - first)
                for index in first..<end {
                    // A second without power keeps the lag where it was.
                    if let power = samples.power[index] { lag += (Double(power) - lag) / HeartRateHold.lagSeconds }
                    lagged.append(lag)
                }
            }
            self.lagged = lagged
        }

        /// The target in force at ride second `second`.
        public func target(at second: Int) -> Int {
            startWatts + steps.filter { $0.second <= second }.compactMap(\.watts).reduce(0, +)
        }

        /// Whether a second of the 60 before `second` had no power or less than half its target.
        public func pausedBefore(_ second: Int) -> Bool {
            let start = second - HeartRateControl.meanSeconds
            guard start >= segmentStart, second <= samples.count else { return true }
            for index in start..<second {
                guard let power = samples.power[index], Double(power) >= Double(target(at: index)) / 2 else {
                    return true
                }
            }
            return false
        }

        /// The predicted steady heart rate from the 60 seconds before `second`; nil in a pause,
        /// without enough heart-rate values, or before 60 seconds of the segment.
        public func value(before second: Int) -> Double? {
            guard !pausedBefore(second),
                  let heartRate = HeartRateControl.meanHeartRate(samples, before: second) else { return nil }
            let from = second - HeartRateControl.meanSeconds - segmentStart, to = second - segmentStart
            guard from >= 0, to <= lagged.count, to > from else { return nil }
            let meanLagged = lagged[from..<to].reduce(0, +) / Double(to - from)
            return heartRate + HeartRateHold.bpmPerWatt * (Double(target(at: second - 1)) - meanLagged)
        }
    }

    /// The prediction for the segment at `position`, with the day's `changes`.
    public static func prediction(
        at position: HeartRateControl.Position, samples: RideSamples, changes: [RideFormChange]
    ) -> Prediction? {
        guard let start = position.planned.ergTarget else { return nil }
        return Prediction(
            samples: samples, segmentStart: position.second - position.intoSegment, upTo: position.second,
            startWatts: start, steps: changes.filter { $0.segment == position.index && $0.watts != nil }
        )
    }

    // MARK: - Action

    /// What the hold does at `position`, with the day's `changes` so far; nil when nothing is due.
    public static func action(
        at position: HeartRateControl.Position, samples: RideSamples, profile: PowerProfile?,
        changes: [RideFormChange], memory: Memory
    ) -> Action? {
        let planned = position.planned, second = position.second
        guard applies(to: planned, mode: position.mode, profile: profile, memory: memory),
              let band = planned.heartRate, let start = planned.ergTarget,
              let ceiling = ceilingWatts(of: planned, profile: profile),
              position.intoSegment >= settleSeconds,
              second >= (memory.quietUntilSecond ?? 0),
              let forecast = prediction(at: position, samples: samples, changes: changes)
        else { return nil }
        let offset = HeartRateControl.watts(in: changes, segment: position.index)
        let target = start + offset
        let sinceLast = memory.lastStepSecond.map { second - $0 } ?? Int.max
        if sinceLast >= lowerAfterSeconds,
           HeartRateControl.held(
               for: lowerAfterSeconds, before: second, value: forecast.value(before:), { $0 >= band.upper }
           ) {
            if offset - stepWatts >= floorWatts(of: planned) { return .lower }
            return memory.floorNoticeShown ? nil : .floorReached
        }
        if sinceLast >= raiseAfterSeconds, target + stepWatts <= ceiling,
           HeartRateControl.held(
               for: raiseAfterSeconds, before: second, value: forecast.value(before:), { $0 <= band.lower }
           ) {
            return .raise
        }
        return nil
    }

    // MARK: - Status

    /// Where the heart rate sits against the band.
    nonisolated public enum Placement: Equatable, Sendable {
        case below, inside, above
    }

    /// What the live ride says about the hold (`RideHoldBar`).
    nonisolated public enum Status: Equatable, Sendable {
        /// The first minutes of the segment: the hold starts at `fromMinute` of it.
        case settling(fromMinute: Int)
        /// The hold works: the 60-second mean heart rate against the band, the target in watts.
        case holding(placement: Placement?, target: Int)
        /// A step within the last minute: by `watts` to `target`, answering a predicted heart rate.
        case stepped(watts: Int, target: Int, predicted: Int?)
        /// A pedalling pause or an interruption: no step until the rider rides on.
        case waiting
        /// The floor is reached and the heart rate stays high.
        case atFloor(target: Int)
    }

    /// The hold's status at `position`; nil where it doesn't work.
    public static func status(
        at position: HeartRateControl.Position, samples: RideSamples, profile: PowerProfile?,
        changes: [RideFormChange], memory: Memory
    ) -> Status? {
        let planned = position.planned, second = position.second
        guard applies(to: planned, mode: position.mode, profile: profile, memory: memory),
              let band = planned.heartRate, let start = planned.ergTarget
        else { return nil }
        guard position.intoSegment >= settleSeconds else { return .settling(fromMinute: settleSeconds / 60) }
        let steps = changes.filter { $0.segment == position.index && $0.watts != nil }
        let offset = steps.compactMap(\.watts).reduce(0, +)
        let target = start + offset
        if memory.floorNoticeShown, offset <= floorWatts(of: planned) { return .atFloor(target: target) }
        if let last = steps.max(by: { $0.second < $1.second }), let watts = last.watts,
           second - last.second < quietSeconds {
            let predicted = prediction(at: position, samples: samples, changes: changes)?
                .value(before: last.second).map { Int($0.rounded()) }
            return .stepped(watts: watts, target: target, predicted: predicted)
        }
        let forecast = prediction(at: position, samples: samples, changes: changes)
        if second < (memory.quietUntilSecond ?? 0) || forecast?.pausedBefore(second) != false {
            return .waiting
        }
        let placement = HeartRateControl.meanHeartRate(samples, before: second).map { mean -> Placement in
            mean > band.upper ? .above : mean < band.lower ? .below : .inside
        }
        return .holding(placement: placement, target: target)
    }

    // MARK: - Result

    /// One hold segment in the result: the start target, the target it ended at and its steps.
    nonisolated public struct Summary: Equatable, Sendable {
        public var segment: Int
        public var startWatts: Int
        public var lastWatts: Int
        public var steps: Int

        public init(segment: Int, startWatts: Int, lastWatts: Int, steps: Int) {
            self.segment = segment
            self.startWatts = startWatts
            self.lastWatts = lastWatts
            self.steps = steps
        }
    }

    /// Per hold segment of `planned` (as planned, without steps) the ride reached with steps, in
    /// segment order.
    public static func summaries(_ changes: [RideFormChange], planned: [RideSegment]) -> [Summary] {
        HeartRateControl.holdSegments(planned).sorted().compactMap { index in
            let steps = changes.filter { $0.segment == index && $0.watts != nil }
            guard !steps.isEmpty, let start = planned[index].ergTarget else { return nil }
            let offset = steps.compactMap(\.watts).reduce(0, +)
            return Summary(segment: index, startWatts: start, lastWatts: start + offset, steps: steps.count)
        }
    }
}
