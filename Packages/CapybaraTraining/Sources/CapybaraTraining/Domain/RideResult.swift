import Foundation

/// What was ridden on a cycling day (issue #448). Persisted as JSON in
/// `TrainingDay.rideResultData`; every field beyond the times is optional so later additions
/// (sensor averages, samples in #449) decode against older blobs.
///
/// A manual log (`source == .manual`) carries the duration and whatever the rider typed in:
/// average power, average heart rate, RPE.
nonisolated public struct RideResult: Codable, Equatable, Sendable {
    nonisolated public enum Source: String, Codable, Sendable {
        /// Typed in by the rider after the ride.
        case manual
        /// Recorded from the trainer and sensors (issue #449).
        case trainer
    }

    /// Share 0–1 of a segment's recorded seconds inside each planned target (issue #449); nil
    /// where the segment had no target or no value.
    nonisolated public struct TimeInTarget: Codable, Equatable, Sendable {
        public var power: Double?
        public var cadence: Double?
        public var heartRate: Double?

        public init(power: Double? = nil, cadence: Double? = nil, heartRate: Double? = nil) {
            self.power = power
            self.cadence = cadence
            self.heartRate = heartRate
        }

        public var isEmpty: Bool { power == nil && cadence == nil && heartRate == nil }
    }

    /// How the trainer ran a segment (issue #450).
    nonisolated public enum ModeUsed: String, Codable, Equatable, Sendable {
        /// Held the ERG target throughout.
        case erg
        /// No power target at any point.
        case free
        /// Partly ERG, partly free — the rider switched, or the trainer refused control for a while.
        case mixed
    }

    /// One planned segment as ridden.
    nonisolated public struct Segment: Codable, Equatable, Sendable {
        /// Index into the day's `rideSegments`.
        public var index: Int
        public var seconds: Int
        public var skipped: Bool
        /// Measured averages (issue #449); nil for a manual log.
        public var avgPower: Double?
        public var avgCadence: Double?
        public var avgHeartRate: Double?
        public var timeInTarget: TimeInTarget?
        /// From the recording's per-second ERG flag (issue #450); nil for a manual log.
        public var modeUsed: ModeUsed?

        public init(
            index: Int, seconds: Int, skipped: Bool, avgPower: Double? = nil, avgCadence: Double? = nil,
            avgHeartRate: Double? = nil, timeInTarget: TimeInTarget? = nil, modeUsed: ModeUsed? = nil
        ) {
            self.index = index
            self.seconds = seconds
            self.skipped = skipped
            self.avgPower = avgPower
            self.avgCadence = avgCadence
            self.avgHeartRate = avgHeartRate
            self.timeInTarget = timeInTarget
            self.modeUsed = modeUsed
        }

        /// Tolerant decoding: an unknown `modeUsed` reads as none rather than failing the result.
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: RideResultSegmentKeys.self)
            index = try container.decode(Int.self, forKey: .index)
            seconds = try container.decode(Int.self, forKey: .seconds)
            skipped = try container.decode(Bool.self, forKey: .skipped)
            avgPower = try container.decodeIfPresent(Double.self, forKey: .avgPower)
            avgCadence = try container.decodeIfPresent(Double.self, forKey: .avgCadence)
            avgHeartRate = try container.decodeIfPresent(Double.self, forKey: .avgHeartRate)
            timeInTarget = try container.decodeIfPresent(TimeInTarget.self, forKey: .timeInTarget)
            modeUsed = (try? container.decodeIfPresent(String.self, forKey: .modeUsed))
                .flatMap { $0 }.flatMap(ModeUsed.init(rawValue:))
        }
    }

    public var source: Source
    public var startedAt: Date
    public var finishedAt: Date
    /// Ridden time without pauses, in seconds.
    public var durationSeconds: Double
    public var avgPower: Double?
    public var avgHeartRate: Double?
    public var rpe: Double?
    /// Issue #473: the rider's note after the ride ("How hard was it?"); nil = none.
    public var note: String?
    public var segments: [Segment]
    // Measured on a recorded ride (issue #449); nil for a manual log.
    public var powerSource: RideSensorSource?
    public var cadenceSource: RideSensorSource?
    public var normalizedPower: Double?
    public var maxPower: Double?
    public var kilojoules: Double?
    public var avgCadence: Double?
    public var maxHeartRate: Double?
    /// Review FIT-1: the pauses of a ride recorded in the app, on its ridden time; nil for a
    /// manual log and for rides saved before this was kept.
    public var pauses: [Pause]?

    /// One pause of a live ride: `start` is the ridden time it began at, `seconds` its length on the
    /// clock. The FIT export places every record on its real time with these.
    nonisolated public struct Pause: Codable, Equatable, Sendable {
        public var start: Double
        public var seconds: Double

        public init(start: Double, seconds: Double) {
            self.start = start
            self.seconds = seconds
        }

        /// The stopwatch's pause spans (wall clock) on the ridden time of a ride that ended after
        /// `endedAt` ridden seconds. Worked out backwards from the end — the start of the open
        /// pause that ended the ride, else `now` — using only the gaps between the spans, so the
        /// day's start time (a reopened ride's is older) doesn't enter. Spans of no length and
        /// pauses at the very start are left out.
        public static func ridden(
            _ spans: [ActiveWorkoutState.PauseSpan], endedAt: TimeInterval, now: Date
        ) -> [Pause] {
            let sorted = spans.sorted { $0.start < $1.start }
            var moment = sorted.last(where: { $0.end == nil })?.start ?? now
            var ridden = endedAt
            var pauses: [Pause] = []
            for span in sorted.reversed() {
                guard let end = span.end, end > span.start, end <= moment else { continue }
                ridden -= moment.timeIntervalSince(end)
                moment = span.start
                guard ridden > 0 else { break }
                pauses.append(Pause(start: ridden, seconds: end.timeIntervalSince(span.start)))
            }
            return pauses.reversed()
        }

        /// Seconds paused before ridden time `ridden`; `including` counts a pause that begins
        /// exactly there (a record or lap starting after it), else not (one ending there).
        public static func total(_ pauses: [Pause], before ridden: TimeInterval, including: Bool) -> TimeInterval {
            pauses.reduce(0) { sum, pause in
                (including ? pause.start <= ridden : pause.start < ridden) ? sum + pause.seconds : sum
            }
        }
    }

    public init(
        source: Source, startedAt: Date, finishedAt: Date, durationSeconds: Double,
        avgPower: Double? = nil, avgHeartRate: Double? = nil, rpe: Double? = nil,
        segments: [Segment] = []
    ) {
        self.source = source
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.durationSeconds = durationSeconds
        self.avgPower = avgPower
        self.avgHeartRate = avgHeartRate
        self.rpe = rpe
        self.segments = segments
    }

    private enum CodingKeys: String, CodingKey {
        case source, startedAt, finishedAt, durationSeconds, avgPower, avgHeartRate, rpe, note, segments
        case powerSource, cadenceSource, normalizedPower, maxPower, kilojoules, avgCadence, maxHeartRate
        case pauses
    }

    /// Tolerant decoding: an unknown source reads as manual, a missing segment list as empty.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawSource = try container.decodeIfPresent(String.self, forKey: .source)
        source = rawSource.flatMap(Source.init(rawValue:)) ?? .manual
        startedAt = try container.decode(Date.self, forKey: .startedAt)
        finishedAt = try container.decode(Date.self, forKey: .finishedAt)
        durationSeconds = try container.decode(Double.self, forKey: .durationSeconds)
        avgPower = try container.decodeIfPresent(Double.self, forKey: .avgPower)
        avgHeartRate = try container.decodeIfPresent(Double.self, forKey: .avgHeartRate)
        rpe = try container.decodeIfPresent(Double.self, forKey: .rpe)
        note = try container.decodeIfPresent(String.self, forKey: .note)
        segments = try container.decodeIfPresent([Segment].self, forKey: .segments) ?? []
        // An unknown device reads as none rather than failing the whole result.
        powerSource = (try? container.decodeIfPresent(String.self, forKey: .powerSource))
            .flatMap { $0 }.flatMap(RideSensorSource.init(rawValue:))
        cadenceSource = (try? container.decodeIfPresent(String.self, forKey: .cadenceSource))
            .flatMap { $0 }.flatMap(RideSensorSource.init(rawValue:))
        normalizedPower = try container.decodeIfPresent(Double.self, forKey: .normalizedPower)
        maxPower = try container.decodeIfPresent(Double.self, forKey: .maxPower)
        kilojoules = try container.decodeIfPresent(Double.self, forKey: .kilojoules)
        avgCadence = try container.decodeIfPresent(Double.self, forKey: .avgCadence)
        maxHeartRate = try container.decodeIfPresent(Double.self, forKey: .maxHeartRate)
        pauses = try? container.decodeIfPresent([Pause].self, forKey: .pauses)
    }

    /// Fills the measured figures from a ride's recording (issue #449): source `trainer`, the
    /// totals, and each segment's averages and time in target. Averages the rider typed stay
    /// where the recording has none.
    public mutating func applyMeasurements(
        _ samples: RideSamples, spans: [RideMetrics.Span], planned: [RideSegment],
        brakeSteps: [RideFormChange] = [], effortShifts: [RideMetrics.EffortShift] = []
    ) {
        guard samples.hasValues else { return }
        let totals = RideMetrics.totals(samples)
        source = .trainer
        powerSource = samples.powerSource
        cadenceSource = samples.cadenceSource
        avgPower = totals.avgPower ?? avgPower
        avgHeartRate = totals.avgHeartRate ?? avgHeartRate
        normalizedPower = totals.normalizedPower
        maxPower = totals.maxPower
        kilojoules = totals.kilojoules
        avgCadence = totals.avgCadence
        maxHeartRate = totals.maxHeartRate
        let figures = Dictionary(
            RideMetrics.segments(
                samples, spans: spans, planned: planned, brakeSteps: brakeSteps, effortShifts: effortShifts
            ).map { ($0.index, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        segments = segments.map { segment in
            guard let figure = figures[segment.index] else { return segment }
            var measured = segment
            measured.avgPower = figure.avgPower
            measured.avgCadence = figure.avgCadence
            measured.avgHeartRate = figure.avgHeartRate
            measured.timeInTarget = figure.timeInTarget
            measured.modeUsed = figure.modeUsed
            return measured
        }
    }

    /// Issue #847 (and #1059): works out each segment's time in target again from the ride's recording with
    /// today's rule (`RideMetrics.share`), on the segments as stored back to back. A skipped
    /// segment's stored length is rounded, so the segments after the first skip could sit a
    /// second off the recording; they keep their share. Changes nothing else, and nothing on a
    /// manual log or without a recording; safe to repeat. Returns whether a share changed.
    @discardableResult
    public mutating func reworkTimeInTarget(
        _ samples: RideSamples, planned: [RideSegment], brakeSteps: [RideFormChange] = [],
        effortShifts: [RideMetrics.EffortShift] = []
    ) -> Bool {
        guard source == .trainer, samples.hasValues, !segments.isEmpty else { return false }
        let firstSkip = segments.firstIndex { $0.skipped } ?? segments.count
        let exact = Set(segments.prefix(through: min(firstSkip, segments.count - 1)).map(\.index))
        let figures = Dictionary(
            RideMetrics.segments(
                samples, spans: RideAnalysis.spans(self), planned: planned, brakeSteps: brakeSteps,
                effortShifts: effortShifts
            ).map { ($0.index, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var changed = false
        segments = segments.map { segment in
            guard exact.contains(segment.index), let figure = figures[segment.index],
                  figure.timeInTarget != segment.timeInTarget else {
                return segment
            }
            var reworked = segment
            reworked.timeInTarget = figure.timeInTarget
            changed = true
            return reworked
        }
        return changed
    }
}

/// Keys of `RideResult.Segment`'s tolerant decoder; top level to keep type nesting at one level.
/// They match the keys the synthesised `encode(to:)` writes.
private enum RideResultSegmentKeys: String, CodingKey {
    case index, seconds, skipped, avgPower, avgCadence, avgHeartRate, timeInTarget, modeUsed
}
