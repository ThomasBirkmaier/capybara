import Foundation

/// When the live ride speaks through touch (issue #958): three light ticks before an interval
/// hands over to the next, one cue as the next interval begins (heavy into a harder one, soft into
/// an easier one), and one warning once the rider has stayed outside the target for
/// `offTargetDelay` seconds. Nothing here repeats in a rhythm: each tick plays once per interval,
/// and the warning plays once per stretch outside the target, armed again only by a return into
/// it.
///
/// A value type fed once per screen tick (`cue(at:isRunning:segments:position:corridors:)`); it
/// says which cue is due, at most one per tick, and the app plays it. The app knows only how a cue
/// feels (`CapyHaptics`), never when one is due.
nonisolated public struct RideCueSchedule: Equatable, Sendable {

    /// What the rider feels.
    nonisolated public enum Cue: Equatable, Sendable {
        /// One of the light ticks before the running interval hands over to the next one;
        /// `secondsLeft` is 3, 2 or 1, the whole seconds the screen shows.
        case countdown(secondsLeft: Int)
        /// The next interval has begun, harder, easier or as hard as the one before.
        case intervalChange(Effort)
        /// The rider has stayed outside the target for `offTargetDelay` seconds.
        case offTarget
    }

    /// How the interval that just began compares with the one before, by target power.
    nonisolated public enum Effort: Equatable, Sendable {
        case harder
        case easier
        /// Equal target power, or one of the two has none.
        case same
    }

    /// Where the rider stands against the targets the schedule watches.
    nonisolated public enum TargetStatus: Equatable, Sendable {
        /// Every watched corridor with a reading is in its target.
        case inTarget
        /// At least one watched corridor is below or above its target.
        case outside
        /// No watched corridor has both a target and a reading.
        case unknown

        public init(_ states: [TargetCorridor.State]) {
            if states.contains(where: { $0 == .below || $0 == .above }) {
                self = .outside
            } else if states.contains(.inTarget) {
                self = .inTarget
            } else {
                self = .unknown
            }
        }
    }

    /// The ticks start this many whole seconds before the interval ends.
    public static let countdownSeconds = 3
    /// An interval shorter than this many seconds gets no ticks, so short intervals in a row
    /// don't buzz without a pause.
    public static let minimumCountdownInterval = 10
    /// Seconds of ride time continuously outside the target before the one warning.
    public static let offTargetDelay: TimeInterval = 10

    /// The running interval at the last tick; nil before the first and on a free ride.
    private var segmentIndex: Int?
    /// The lowest tick already played in the running interval.
    private var lastCountdown: Int?
    /// The targets of the watched corridors at the last tick; a change starts the count again.
    private var watchedTargets: [TargetCorridor.Range?]?
    /// Ride time at which the current stretch outside the target began.
    private var outsideSince: TimeInterval?
    /// The warning of the current stretch outside the target has played.
    private var hasWarned = false

    public init() {}

    /// The corridors whose target the warning watches: power and cadence, which the rider steers
    /// with the legs. Heart rate lags the effort by a minute or more, so it would warn at the
    /// start of nearly every interval. In a segment where the heart-rate hold steers the watts
    /// (`RideSegment.holdsHeartRate`), the power target is the hold's start value only and isn't
    /// watched either.
    public static func watchedCorridors(
        _ trackers: [TargetCorridor.Metric: CorridorTracker], holdsHeartRate: Bool = false
    ) -> [CorridorTracker] {
        let metrics: [TargetCorridor.Metric] = holdsHeartRate ? [.cadence] : [.power, .cadence]
        return metrics.compactMap { trackers[$0] }
    }

    /// How `next` compares with `previous`: by the watts each targets (`RideSegment.ergTarget`,
    /// the explicit ERG watts or the middle of the power range).
    public static func effort(from previous: RideSegment, to next: RideSegment) -> Effort {
        guard let before = previous.ergTarget, let after = next.ergTarget else { return .same }
        if after > before { return .harder }
        if after < before { return .easier }
        return .same
    }

    /// One tick of the ride screen. `elapsed` is the ride's pause-aware time, `isRunning` false
    /// while it is paused or not started; `segments` and `position` are the plan and where the
    /// ride stands in it, nil on a free ride; `corridors` are the watched corridors
    /// (`watchedCorridors`). Returns the one cue due now, if any: an interval change before a
    /// tick, a tick before the warning. A warning held back by another cue plays at the next tick.
    public mutating func cue(
        at elapsed: TimeInterval, isRunning: Bool, segments: [RideSegment] = [],
        position: RideTimeline.Position? = nil, corridors: [CorridorTracker]
    ) -> Cue? {
        let change = followSegment(position, segments: segments, isRunning: isRunning)
        let targets = corridors.map(\.range)
        if targets != watchedTargets {
            watchedTargets = targets
            outsideSince = nil
        }
        guard isRunning else {
            outsideSince = nil
            return nil
        }
        let warningDue = followTarget(TargetStatus(corridors.map(\.state)), at: elapsed)
        if let change { return .intervalChange(change) }
        if let tick = countdown(position, segments: segments) { return .countdown(secondsLeft: tick) }
        if warningDue {
            hasWarned = true
            return .offTarget
        }
        return nil
    }

    /// Notes a new interval and returns the change cue when the ride moved on by exactly one
    /// running interval. A jump (back from the background, an undone skip) or the plan's end
    /// changes the memory without a cue.
    private mutating func followSegment(
        _ position: RideTimeline.Position?, segments: [RideSegment], isRunning: Bool
    ) -> Effort? {
        let index = position?.index
        guard index != segmentIndex else { return nil }
        // The stretch outside the target goes on: a new segment with other targets restarts it
        // through the targets themselves (`watchedTargets`).
        defer {
            segmentIndex = index
            lastCountdown = nil
        }
        guard isRunning, let position, !position.isFinished, let previous = segmentIndex,
              position.index == previous + 1,
              segments.indices.contains(previous), segments.indices.contains(position.index)
        else { return nil }
        return Self.effort(from: segments[previous], to: segments[position.index])
    }

    /// Keeps the stretch outside the target and says whether its warning is due. A return into
    /// the target arms the warning again; a tick without a reading breaks the stretch but doesn't
    /// arm it.
    private mutating func followTarget(_ status: TargetStatus, at elapsed: TimeInterval) -> Bool {
        switch status {
        case .inTarget:
            outsideSince = nil
            hasWarned = false
            return false
        case .unknown:
            outsideSince = nil
            return false
        case .outside:
            let since = outsideSince ?? elapsed
            outsideSince = since
            return !hasWarned && elapsed - since >= Self.offTargetDelay
        }
    }

    /// The tick due now: the whole seconds the screen shows (3, 2 or 1) when a next interval
    /// follows, each once per interval. A late tick plays only the current second, never the
    /// ones it missed.
    private mutating func countdown(_ position: RideTimeline.Position?, segments: [RideSegment]) -> Int? {
        guard let position, !position.isFinished,
              segments.indices.contains(position.index), segments.indices.contains(position.index + 1),
              segments[position.index].seconds >= Self.minimumCountdownInterval
        else { return nil }
        let left = Int(position.remaining.rounded(.up))
        guard (1...Self.countdownSeconds).contains(left), left < (lastCountdown ?? Int.max) else { return nil }
        lastCountdown = left
        return left
    }
}
