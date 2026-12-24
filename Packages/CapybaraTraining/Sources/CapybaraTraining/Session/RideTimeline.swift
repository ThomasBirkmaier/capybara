import Foundation

/// Where a ride stands (issue #448): which segment is running, how long it has left, and what
/// was ridden so far. A pure function of the planned segment lengths, the moments the rider
/// skipped ahead, and the ride's elapsed time — the shared stopwatch (`ActiveWorkoutState`)
/// already supplies a pause-aware elapsed time, so the ride only has to persist its skips
/// (`ActiveRideState`) to rebuild its position after minimizing or an app kill.
nonisolated public enum RideTimeline {

    /// One segment that has ended, by running out or by a skip.
    nonisolated public struct Lap: Codable, Equatable, Sendable {
        /// Index into the planned segments.
        public let index: Int
        /// Ride elapsed time at the segment's start and end, in seconds.
        public let start: TimeInterval
        public let end: TimeInterval
        /// Ended by the rider before its planned length ran out.
        public let skipped: Bool

        public init(index: Int, start: TimeInterval, end: TimeInterval, skipped: Bool) {
            self.index = index
            self.start = start
            self.end = end
            self.skipped = skipped
        }

        public var seconds: TimeInterval { end - start }
    }

    nonisolated public struct Position: Equatable, Sendable {
        /// The running segment; equals the segment count once every segment has ended.
        public let index: Int
        /// Elapsed time at which the running segment started.
        public let segmentStart: TimeInterval
        /// Seconds left in the running segment; 0 once the plan is done.
        public let remaining: TimeInterval
        /// Seconds into the running segment.
        public let intoSegment: TimeInterval
        /// Every segment that has ended, oldest first.
        public let laps: [Lap]
        public let isFinished: Bool
    }

    /// A skip within this many seconds of the running segment's start is ignored, so a double
    /// tap on "Skip interval" skips one segment, not two.
    public static let skipDebounce: TimeInterval = 1

    /// The position at `elapsed`. `skips` are elapsed times at which the rider skipped the then
    /// running segment; a skip within `skipDebounce` of the running segment's own start (a double
    /// tap, or one recorded just as the segment ran out) is ignored, as are skips after `elapsed`.
    public static func position(
        planned: [Int], skips: [TimeInterval], at elapsed: TimeInterval
    ) -> Position {
        let pending = skips.filter { $0 <= elapsed }.sorted()
        var skipIndex = 0
        var index = 0
        var start: TimeInterval = 0
        var laps: [Lap] = []
        while index < planned.count {
            let end = start + TimeInterval(max(planned[index], 0))
            while skipIndex < pending.count, pending[skipIndex] <= start + skipDebounce { skipIndex += 1 }
            if skipIndex < pending.count, pending[skipIndex] < end {
                let skipAt = pending[skipIndex]
                laps.append(Lap(index: index, start: start, end: skipAt, skipped: true))
                skipIndex += 1
                start = skipAt
                index += 1
                continue
            }
            guard end <= elapsed else { break }
            laps.append(Lap(index: index, start: start, end: end, skipped: false))
            start = end
            index += 1
        }
        let finished = index >= planned.count
        let length = finished ? 0 : TimeInterval(max(planned[index], 0))
        let into = finished ? 0 : max(0, elapsed - start)
        return Position(
            index: index, segmentStart: start,
            remaining: finished ? 0 : max(0, length - into),
            intoSegment: into, laps: laps, isFinished: finished
        )
    }

    /// The per-segment result of a ride ended at `elapsed`: every ended lap, then the running
    /// segment cut short and every segment never reached, all as skipped (the unreached ones with
    /// 0 seconds). Exactly one entry per planned segment, in order.
    public static func segmentResults(
        planned: [Int], skips: [TimeInterval], endedAt elapsed: TimeInterval
    ) -> [RideResult.Segment] {
        let position = position(planned: planned, skips: skips, at: elapsed)
        var results = position.laps.map {
            RideResult.Segment(index: $0.index, seconds: Int($0.seconds.rounded()), skipped: $0.skipped)
        }
        guard !position.isFinished else { return results }
        results.append(RideResult.Segment(
            index: position.index, seconds: Int(position.intoSegment.rounded()), skipped: true
        ))
        for index in (position.index + 1)..<planned.count {
            results.append(RideResult.Segment(index: index, seconds: 0, skipped: true))
        }
        return results
    }
}

/// The in-progress ride beside the shared stopwatch slot (issue #448): which day and when the
/// rider skipped ahead. JSON in `@AppStorage(storageKey)`, cleared with the stopwatch.
nonisolated public struct ActiveRideState: Codable, Equatable, Sendable {
    public static let storageKey = "activeRideState"

    public var dayId: UUID
    /// Ride elapsed times of each "skip segment", oldest first.
    public var skips: [TimeInterval]
    /// The last moment the ride screen saw the ride running, refreshed every few seconds. After
    /// an app kill it is the crash anchor (`CrashedSessionNormalizer`) for a ride, which has no
    /// logged sets to anchor on — so the ridden time up to it survives.
    public var lastSeenRunning: Date?
    /// The rider's ERG | Free switch for the running segment (issue #450).
    public var modeOverride: RideErgPlan.Override?
    /// Issue #464: a free ride's trainer settings and their log; nil on a planned ride.
    public var freeRide: FreeRide.Settings?
    /// Issue #468: the form hints the ride showed and the rider's answers; nil before the first.
    public var formAdvice: RideFormAdvisor.Memory?
    /// Issue #852: what the heart-rate brake did on this ride; nil before its first step.
    public var heartRateBrake: HeartRateBrake.Memory?
    /// Issue #936: what the heart-rate hold did on this ride; nil before its first check.
    public var heartRateHold: HeartRateHold.Memory?
    /// Issue #1112: a reopened ride ridden again: what the day held before this start, so a
    /// discarded or shorter new ride gives it back. nil on a first ride.
    public var reopened: ReopenedRide?

    /// Issue #1112: what a reopened ride's day held before it was started again: the targets
    /// and form changes its saved result was ridden with, and the form it was scaled with.
    nonisolated public struct ReopenedRide: Codable, Equatable, Sendable {
        public var segments: [RideSegment]
        public var formChanges: [RideFormChange]
        public var scaling: AppliedRideScaling?

        public init(segments: [RideSegment], formChanges: [RideFormChange], scaling: AppliedRideScaling?) {
            self.segments = segments
            self.formChanges = formChanges
            self.scaling = scaling
        }
    }

    public init(
        dayId: UUID, skips: [TimeInterval] = [], lastSeenRunning: Date? = nil,
        modeOverride: RideErgPlan.Override? = nil, freeRide: FreeRide.Settings? = nil,
        formAdvice: RideFormAdvisor.Memory? = nil, heartRateBrake: HeartRateBrake.Memory? = nil,
        heartRateHold: HeartRateHold.Memory? = nil
    ) {
        self.dayId = dayId
        self.skips = skips
        self.lastSeenRunning = lastSeenRunning
        self.modeOverride = modeOverride
        self.freeRide = freeRide
        self.formAdvice = formAdvice
        self.heartRateBrake = heartRateBrake
        self.heartRateHold = heartRateHold
    }

    /// Issue #936: the heart-rate hold's memory `raw` holds for `dayID`; empty for another ride's
    /// state.
    public static func heartRateHold(in raw: String, forDayID dayID: UUID) -> HeartRateHold.Memory {
        guard let state = decode(raw), state.dayId == dayID else { return HeartRateHold.Memory() }
        return state.heartRateHold ?? HeartRateHold.Memory()
    }

    /// Issue #852: the heart-rate brake's memory `raw` holds for `dayID`; empty for another
    /// ride's state.
    public static func heartRateBrake(in raw: String, forDayID dayID: UUID) -> HeartRateBrake.Memory {
        guard let state = decode(raw), state.dayId == dayID else { return HeartRateBrake.Memory() }
        return state.heartRateBrake ?? HeartRateBrake.Memory()
    }

    /// The form hints `raw` holds for `dayID`; empty for another ride's state.
    public static func formAdvice(in raw: String, forDayID dayID: UUID) -> RideFormAdvisor.Memory {
        guard let state = decode(raw), state.dayId == dayID else { return RideFormAdvisor.Memory() }
        return state.formAdvice ?? RideFormAdvisor.Memory()
    }

    /// The free ride settings `raw` holds for `dayID`, if any.
    public static func freeRide(in raw: String, forDayID dayID: UUID) -> FreeRide.Settings? {
        guard let state = decode(raw), state.dayId == dayID else { return nil }
        return state.freeRide
    }

    /// The ERG | Free switch `raw` holds for `dayID`, if any.
    public static func modeOverride(in raw: String, forDayID dayID: UUID) -> RideErgPlan.Override? {
        guard let state = decode(raw), state.dayId == dayID else { return nil }
        return state.modeOverride
    }

    /// The crash anchor `raw` holds for `dayID`, if any.
    public static func lastSeenRunning(in raw: String, forDayID dayID: UUID) -> Date? {
        guard let state = decode(raw), state.dayId == dayID else { return nil }
        return state.lastSeenRunning
    }

    /// Review R-4: takes back the skip recorded at `elapsed` — the timeline is a pure function of
    /// the skips, so the skipped segment simply runs on. False when no such skip is stored.
    @discardableResult
    public mutating func undoSkip(at elapsed: TimeInterval) -> Bool {
        guard let index = skips.lastIndex(of: elapsed) else { return false }
        skips.remove(at: index)
        return true
    }

    /// The skips that belong to `dayID`; a state left from another ride counts as none.
    public static func skips(in raw: String, forDayID dayID: UUID) -> [TimeInterval] {
        guard let state = decode(raw), state.dayId == dayID else { return [] }
        return state.skips
    }

    public static func decode(_ raw: String) -> ActiveRideState? {
        guard !raw.isEmpty else { return nil }
        return try? JSONDecoder().decode(ActiveRideState.self, from: Data(raw.utf8))
    }

    public func encoded() -> String {
        guard let data = try? JSONEncoder().encode(self) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
}
