import Foundation

/// The cycling part of `capybara.export` v1 (issue #441): a day whose `sessionType` is
/// `"cycling"` carries this instead of `exercises`. Written by `InterchangeRidePlan.plan(of:)`:
/// the plan since issue #446, the ridden `result` since #448. See `docs/interchange/export-v1.md`
/// › "Rides".
///
/// All values are absolute (watts, rpm, bpm), times in seconds, ranges as `[min, max]`. Optional
/// fields are absent when no sensor supplied them or the session was logged manually.
nonisolated public struct InterchangeCyclingSession: Codable, Equatable, Sendable {
    public var name: String
    /// Absolute segments. Empty for a library day (`templateId`) that hasn't been ridden yet;
    /// once ridden, the watts it was resolved to.
    public var segments: [Segment]
    /// Only for a ridden session; absent for a planned one.
    public var result: Result?
    /// Issue #463: a library template (`RideTemplate.id`) instead of written-out segments; its
    /// watts are resolved from the power profile when the ride starts.
    public var templateId: String?
    /// Issue #463: an adjustment of all values for a `templateId` day, in percent.
    public var scalePercent: Int?
    /// Review L2: only present (true) on a reopened or skipped ride that still keeps its stored
    /// result for the next finish. `result` is absent then, but the day counts as logged, so a
    /// week plan can't move it, in the app and on the MCP server alike.
    public var resultKept: Bool?
    /// Issue #856, export only (an import ignores it): where a ridden session from the Ride tab
    /// came from; absent for a planned ride. A free ride is compared with nothing.
    public var origin: RideOrigin?
    /// Issue #856, export only (an import ignores it): the short code of the app's comparison key
    /// of a ridden session (`RideHistory.unitCode(ofKey:)`); two rides with the same code are the
    /// same unit. Absent for a free ride and a ride whose structure isn't known.
    public var unitKey: String?

    public init(
        name: String, segments: [Segment], templateId: String? = nil, scalePercent: Int? = nil,
        result: Result? = nil
    ) {
        self.name = name
        self.segments = segments
        self.result = result
        self.templateId = templateId
        self.scalePercent = scalePercent
    }

    private enum CodingKeys: String, CodingKey {
        case name, segments, result, templateId, scalePercent, resultKept, origin, unitKey
    }

    /// Tolerant decoding: a library day may leave out `segments` and `name`.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        segments = try container.decodeIfPresent([Segment].self, forKey: .segments) ?? []
        result = try container.decodeIfPresent(Result.self, forKey: .result)
        templateId = try container.decodeIfPresent(String.self, forKey: .templateId)
        scalePercent = try container.decodeIfPresent(Int.self, forKey: .scalePercent)
        resultKept = try container.decodeIfPresent(Bool.self, forKey: .resultKept)
        // Issue #856: an origin this version doesn't know reads as none.
        origin = try? container.decodeIfPresent(RideOrigin.self, forKey: .origin)
        unitKey = try container.decodeIfPresent(String.self, forKey: .unitKey)
    }

    nonisolated public enum Mode: String, Codable, Equatable, Sendable {
        /// The trainer holds `ergWatts`.
        case erg
        /// The rider controls the power.
        case free
    }

    /// One planned segment.
    nonisolated public struct Segment: Codable, Equatable, Sendable {
        public var name: String
        /// > 0.
        public var seconds: Int
        public var mode: Mode
        /// `[minW, maxW]` — required for `erg`.
        public var power: [Double]?
        /// The ERG target; defaults to the midpoint of `power` when absent.
        public var ergWatts: Int?
        /// `[minRpm, maxRpm]`.
        public var cadence: [Double]?
        /// `[minBpm, maxBpm]`.
        public var heartRate: [Double]?
        public var note: String?
        /// Issue #936: the trainer held the heart rate in `heartRate` here (`HeartRateHold`), with
        /// `ergWatts` as the start target. Only `true` is written; only a library ride carries it.
        public var heartRateHold: Bool?
    }

    nonisolated public enum Source: String, Codable, Equatable, Sendable {
        case trainer
        case manual
    }

    /// Which device measured a sensor stream.
    nonisolated public enum SensorSource: String, Codable, Equatable, Sendable {
        /// Power-meter pedals.
        case pedals
        /// The smart trainer.
        case trainer
    }

    /// What was actually ridden in a segment — differs from the planned `mode` when, e.g., ERG
    /// was overridden.
    nonisolated public enum ModeUsed: String, Codable, Equatable, Sendable {
        case erg
        case free
        /// Partly ERG, partly free.
        case mixed
    }

    /// The ridden result. A manual log carries `durationSeconds`, the per-segment times and
    /// whichever of `avgPower`, `avgHeartRate` and `rpe` the rider entered.
    nonisolated public struct Result: Codable, Equatable, Sendable {
        public var startedAt: Date
        public var finishedAt: Date
        public var durationSeconds: Double
        public var source: Source
        /// Which device measured `avgPower`/`samples.power`; absent for a manual log.
        public var powerSource: SensorSource?
        /// Which device measured `avgCadence`/`samples.cadence`; absent for a manual log.
        public var cadenceSource: SensorSource?
        public var rpe: Double?
        /// Issue #473: the rider's note after the ride; absent without one.
        public var note: String?
        /// Absent for a manual log without a power value.
        public var avgPower: Double?
        public var normalizedPower: Double?
        public var maxPower: Double?
        public var kilojoules: Double?
        public var avgCadence: Double?
        public var avgHeartRate: Double?
        public var maxHeartRate: Double?
        public var segments: [SegmentResult]
        public var samples: Samples?
        /// The day's form the ride was resolved with, and the profile values at its start
        /// (issue #462); absent for rides from before #462 and without any adjustment.
        public var scaling: Scaling?
        /// Issue #495: the left leg's share of the power in percent over the pedaling seconds;
        /// absent without two-sided power-meter pedals.
        public var balanceLeft: Double?
        /// Issue #468: form changes the rider took during the ride; absent without any.
        public var formChanges: [FormChange]?
        /// Issue #468: heart-rate decoupling (Pa:HR) of the work seconds in percent, first against
        /// second half; positive = the heart rate drifted up for the same power. Absent with
        /// fewer than two minutes of power and heart rate.
        public var decouplingPercent: Double?
        /// Issue #469: the best mean power over 5 s, 1 min, 5 min and 20 min; absent without a
        /// recorded power.
        public var bests: Bests?
        /// Issue #856: the ride's figures over its work seconds; absent without a recording.
        public var work: Work?
    }

    /// Issue #856, export only: a recorded ride's figures over its work seconds (the intervals,
    /// segments whose power target (before efforts were moved by hand) reaches 90 % of the hardest one's, else the whole
    /// ride), as `RideAnalysis.summarize` works them out from the 1 Hz recording. Each is absent
    /// when the recording lacks what it needs.
    nonisolated public struct Work: Codable, Equatable, Sendable {
        /// Mean power in W over the work seconds.
        public var power: Double?
        /// Mean heart rate in bpm over the work seconds.
        public var heartRate: Double?
        /// Mean cadence in rpm over the work seconds while pedaling.
        public var cadence: Double?
        /// Power ÷ heart rate over the work seconds with both (W per beat); absent below 120 s.
        public var wattsPerBeat: Double?
        /// The mean heart-rate drop in bpm in the minute after each interval.
        public var heartRateRecovery: Double?
        /// Only present (true) when the cadence fell by at least 5 rpm from the first to the last
        /// third of the work seconds.
        public var cadenceFades: Bool?

        public init(
            power: Double? = nil, heartRate: Double? = nil, cadence: Double? = nil, wattsPerBeat: Double? = nil,
            heartRateRecovery: Double? = nil, cadenceFades: Bool? = nil
        ) {
            self.power = power
            self.heartRate = heartRate
            self.cadence = cadence
            self.wattsPerBeat = wattsPerBeat
            self.heartRateRecovery = heartRateRecovery
            self.cadenceFades = cadenceFades
        }
    }

    /// A form change during the ride (issue #468): from segment `segmentIndex` on, the power
    /// targets moved by `percent`; taken at ride second `atSecond`. Issue #852: a step of the
    /// heart-rate brake has `watts` instead (with `percent` 0) and moves segment `segmentIndex`
    /// alone. Issue #1144: the rider moving the efforts by hand has `effortPercent` and
    /// `effortSegments` (with `percent` 0): from then on those segments stand at that percent of
    /// the plan; the last change naming a segment counts.
    nonisolated public struct FormChange: Codable, Equatable, Sendable {
        public var segmentIndex: Int
        public var atSecond: Int
        public var percent: Int
        public var watts: Int?
        public var effortPercent: Int?
        public var effortSegments: [Int]?

        public init(
            segmentIndex: Int, atSecond: Int, percent: Int, watts: Int? = nil, effortPercent: Int? = nil,
            effortSegments: [Int]? = nil
        ) {
            self.segmentIndex = segmentIndex
            self.atSecond = atSecond
            self.percent = percent
            self.watts = watts
            self.effortPercent = effortPercent
            self.effortSegments = effortSegments
        }

        /// The change as the ride day stores it.
        public var rideFormChange: RideFormChange {
            RideFormChange(
                segment: segmentIndex, second: atSecond, percent: percent, watts: watts,
                effortPercent: effortPercent, effortSegments: effortSegments
            )
        }
    }

    /// Best mean power in W over fixed windows (issue #469); a window longer than the ride is
    /// absent.
    nonisolated public struct Bests: Codable, Equatable, Sendable {
        public var fiveSecondsWatts: Int?
        public var oneMinuteWatts: Int?
        public var fiveMinutesWatts: Int?
        public var twentyMinutesWatts: Int?
    }

    /// The day's form of a ride (issue #462): percentages for all values and each value, and the
    /// profile values that applied at the start.
    nonisolated public struct Scaling: Codable, Equatable, Sendable {
        public var overallPercent: Int
        public var sprintPercent: Int
        public var anaerobicPercent: Int
        public var mapPercent: Int
        public var thresholdPercent: Int
        public var profile: InterchangeExport.PowerValues?
        public var maxHeartRate: Int?
    }

    nonisolated public struct SegmentResult: Codable, Equatable, Sendable {
        /// Index into the planned `segments`.
        public var index: Int
        public var actualSeconds: Int
        public var skipped: Bool
        /// What was actually ridden; absent when unknown.
        public var modeUsed: ModeUsed?
        public var avgPower: Double?
        public var avgCadence: Double?
        public var avgHeartRate: Double?
        public var timeInTarget: TimeInTarget?
        /// Issue #495: the segment's left share in percent; absent without balance data.
        public var balanceLeft: Double?
    }

    /// Fraction 0–1 of the segment spent inside each target range.
    nonisolated public struct TimeInTarget: Codable, Equatable, Sendable {
        public var power: Double?
        public var cadence: Double?
        public var heartRate: Double?
    }

    /// Raw sensor streams at a fixed interval; `null` entries mark sample gaps.
    nonisolated public struct Samples: Codable, Equatable, Sendable {
        /// Always 10 in v1.
        public var intervalSeconds: Int
        public var power: [Int?]
        public var cadence: [Int?]
        public var heartRate: [Int?]
    }
}
