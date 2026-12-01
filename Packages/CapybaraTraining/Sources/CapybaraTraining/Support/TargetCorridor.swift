import Foundation

/// Pure geometry and state for the ride view's target corridors (issue #447, design spec
/// `docs/design/ride-view.md` §4/§5): one measured value (power, heart rate or
/// cadence) shown against its planned `[lower, upper]` range.
///
/// The view only asks two questions — where on the track do the band and the marker sit, and is
/// the rider below / in / above the target — so both live here, testable without a clock.
nonisolated public enum TargetCorridor {

    /// A planned target range. `lower <= upper` is guaranteed by the initializer (swapped when
    /// given the wrong way round) so callers never have to defend against an inverted band.
    nonisolated public struct Range: Codable, Equatable, Sendable {
        public let lower: Double
        public let upper: Double

        public init(_ first: Double, _ second: Double) {
            lower = min(first, second)
            upper = max(first, second)
        }

        public func contains(_ value: Double) -> Bool { value >= lower && value <= upper }

        /// The midpoint — the default ERG target of a power range.
        public var midpoint: Double { (lower + upper) / 2 }

        /// Issue #836: the band the ride screen shows and judges "on target" by. A power target
        /// planned as one value ("140–140 W") has no width, so it gets ±5 % around that value,
        /// at least ±5 W; a planned range, and every other metric, stays as planned. ERG still
        /// holds the planned value itself.
        public func displayed(for metric: Metric) -> Range {
            guard metric == .power, upper - lower < 1 else { return self }
            let tolerance = max(
                midpoint * TargetCorridor.pointTolerancePercent / 100, TargetCorridor.minimumPointTolerance
            )
            return Range(max(0, midpoint - tolerance), midpoint + tolerance)
        }

        /// Decoding goes through the normalising initializer too, so a stored inverted pair can
        /// never surface as an inverted band.
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: RangeCodingKeys.self)
            self.init(
                try container.decode(Double.self, forKey: .lower),
                try container.decode(Double.self, forKey: .upper)
            )
        }
    }

    /// Issue #836: the tolerance of a power target planned as one value, in percent of it…
    public static let pointTolerancePercent: Double = 5
    /// …and at least this many watts.
    public static let minimumPointTolerance: Double = 5

    /// Which metric a corridor shows. Drives the minimum band width and the smoothing window.
    nonisolated public enum Metric: String, CaseIterable, Sendable {
        case power
        case heartRate
        case cadence

        /// The narrowest band span the scale is computed from, so a 2 W corridor still reads as a
        /// band rather than a hairline (spec §4).
        public var minimumSpan: Double {
            switch self {
            case .power: return 10
            case .heartRate: return 5
            case .cadence: return 4
            }
        }

        /// Rolling-mean window in seconds: power jitters most under ERG and gets five seconds
        /// (issue #836), cadence three, heart rate is already smooth (spec §5).
        public var smoothingWindow: TimeInterval {
            switch self {
            case .power: return 5
            case .cadence: return 3
            case .heartRate: return 0
            }
        }
    }

    /// The displayed state of one corridor (spec §5).
    nonisolated public enum State: Equatable, Sendable {
        case inTarget
        case below
        case above
        /// The segment plans no range for this metric — value only, no band.
        case noTarget
        /// No reading recently.
        case noSignal
    }

    /// The visible scale of a track: the target band padded by twice its (minimum) span on each
    /// side, clamped at 0, so the band sits in the middle with room to show a deviation.
    nonisolated public struct Scale: Equatable, Sendable {
        public let minimum: Double
        public let maximum: Double

        /// A scale with fixed ends, e.g. the heart rate's zone scale (issue #836).
        public init(minimum: Double, maximum: Double) {
            self.minimum = min(minimum, maximum)
            self.maximum = max(minimum, maximum)
        }

        public init(range: Range, metric: Metric) {
            let span = max(range.upper - range.lower, metric.minimumSpan)
            let center = (range.lower + range.upper) / 2
            let halfWidth = span / 2 + 2 * span
            var low = center - halfWidth
            var high = center + halfWidth
            if low < 0 {
                high -= low
                low = 0
            }
            minimum = low
            maximum = high
        }

        /// The position of `value` along the track, 0 = left edge, 1 = right edge, clamped so an
        /// out-of-scale value pins the marker to the edge.
        public func fraction(of value: Double) -> Double {
            guard maximum > minimum else { return 0.5 }
            return min(1, max(0, (value - minimum) / (maximum - minimum)))
        }

        /// The band's leading edge and width as fractions of the track.
        public func band(for range: Range) -> (start: Double, width: Double) {
            let start = fraction(of: range.lower)
            return (start, max(0, fraction(of: range.upper) - start))
        }
    }
}

/// Turns a stream of raw readings into the corridor's displayed value and state (issue #447, spec
/// §5): a rolling mean over the metric's smoothing window, and a hysteresis so a state change only
/// shows once the smoothed value has stayed across the band edge for `hysteresis` seconds — ERG
/// oscillating around the target never flickers between "in" and "out".
///
/// A value type driven by the caller's clock: feed it `record(_:at:)` once per reading (or `nil`
/// for a tick without one) and read `displayedValue`/`state`.
nonisolated public struct CorridorTracker: Equatable, Sendable {
    public let metric: TargetCorridor.Metric
    public let range: TargetCorridor.Range?
    /// The rolling-mean window; the metric's own unless the values come in already averaged.
    public let smoothingWindow: TimeInterval
    public let hysteresis: TimeInterval
    /// A reading older than this counts as lost signal.
    public let signalTimeout: TimeInterval

    public private(set) var state: TargetCorridor.State
    /// The smoothed value the card shows; `nil` while there's no signal.
    public private(set) var displayedValue: Double?

    private var samples: [Sample] = []
    private var lastReadingAt: Date?
    /// The raw (pre-hysteresis) state the smoothed value currently implies and since when.
    private var pending: (state: TargetCorridor.State, since: Date)?

    private struct Sample: Equatable, Sendable {
        let value: Double
        let time: Date
    }

    public init(
        metric: TargetCorridor.Metric,
        range: TargetCorridor.Range?,
        smoothingWindow: TimeInterval? = nil,
        hysteresis: TimeInterval = 3,
        signalTimeout: TimeInterval = 5
    ) {
        self.metric = metric
        self.range = range
        self.smoothingWindow = smoothingWindow ?? metric.smoothingWindow
        self.hysteresis = hysteresis
        self.signalTimeout = signalTimeout
        self.state = .noSignal
        self.displayedValue = nil
    }

    /// Feeds one tick. `value` is the newest raw reading, or `nil` when none arrived this tick.
    public mutating func record(_ value: Double?, at now: Date) {
        if let value {
            samples.append(Sample(value: value, time: now))
            lastReadingAt = now
        }
        if smoothingWindow > 0 {
            // Keep the newest reading even when it fell out of the window, so a sensor that
            // reports slower than once per window (cadence at very low rpm) still shows a value
            // until `signalTimeout` says it's gone.
            let windowStart = now.addingTimeInterval(-smoothingWindow)
            let newest = samples.last
            samples.removeAll { $0.time < windowStart }
            if samples.isEmpty, let newest { samples = [newest] }
        } else if let last = samples.last {
            samples = [last]
        }

        guard let lastReadingAt, now.timeIntervalSince(lastReadingAt) <= signalTimeout,
              !samples.isEmpty else {
            displayedValue = nil
            state = .noSignal
            pending = nil
            return
        }

        let mean = samples.map(\.value).reduce(0, +) / Double(samples.count)
        displayedValue = mean

        guard let range else {
            state = .noTarget
            pending = nil
            return
        }

        let raw: TargetCorridor.State = range.contains(mean) ? .inTarget : (mean < range.lower ? .below : .above)
        // The first reading after no signal shows immediately; only changes between measured
        // states wait for the hysteresis.
        if state == .noSignal || state == .noTarget || raw == state {
            state = raw
            pending = nil
            return
        }
        if let pending, pending.state == raw {
            if now.timeIntervalSince(pending.since) >= hysteresis {
                state = raw
                self.pending = nil
            }
        } else {
            pending = (raw, now)
            if hysteresis <= 0 {
                state = raw
                pending = nil
            }
        }
    }

    public static func == (lhs: CorridorTracker, rhs: CorridorTracker) -> Bool {
        lhs.metric == rhs.metric && lhs.range == rhs.range && lhs.state == rhs.state
            && lhs.smoothingWindow == rhs.smoothingWindow
            && lhs.hysteresis == rhs.hysteresis && lhs.signalTimeout == rhs.signalTimeout
            && lhs.displayedValue == rhs.displayedValue && lhs.samples == rhs.samples
            && lhs.lastReadingAt == rhs.lastReadingAt
            && lhs.pending?.state == rhs.pending?.state && lhs.pending?.since == rhs.pending?.since
    }
}

/// Keys of `TargetCorridor.Range`'s decoder; top level to keep type nesting at one level.
/// They match the keys the synthesised `encode(to:)` writes.
private enum RangeCodingKeys: String, CodingKey { case lower, upper }
