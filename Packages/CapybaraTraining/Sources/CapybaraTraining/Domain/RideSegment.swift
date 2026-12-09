import Foundation

/// One planned segment of a cycling session (issue #446): a named, timed block with absolute
/// targets. Claude writes every value out in full (watts, rpm, bpm — no % of FTP), so the app
/// never computes a target; it only shows and, in ERG segments, applies them.
///
/// Persisted as JSON in `TrainingDay.rideSegmentsData`. All fields beyond `name`/`seconds`/`mode`
/// are optional, so later additions decode against older blobs.
nonisolated public struct RideSegment: Codable, Equatable, Sendable {
    /// How the trainer behaves during the segment.
    nonisolated public enum Mode: String, Codable, CaseIterable, Sendable {
        /// The trainer holds `ergTarget` watts regardless of cadence.
        case erg
        /// No trainer control — the rider sets the power (sprints, tests, free riding).
        case free
    }

    public var name: String
    /// Planned length in seconds; > 0 for a valid plan.
    public var seconds: Int
    public var mode: Mode
    /// Target power range in watts. Required for `.erg`.
    public var power: TargetCorridor.Range?
    /// Explicit ERG target in watts; `nil` = the midpoint of `power`.
    public var ergWatts: Int?
    /// Target cadence range in rpm.
    public var cadence: TargetCorridor.Range?
    /// Target heart-rate range in bpm.
    public var heartRate: TargetCorridor.Range?
    public var note: String?

    public init(
        name: String,
        seconds: Int,
        mode: Mode,
        power: TargetCorridor.Range? = nil,
        ergWatts: Int? = nil,
        cadence: TargetCorridor.Range? = nil,
        heartRate: TargetCorridor.Range? = nil,
        note: String? = nil
    ) {
        self.name = name
        self.seconds = seconds
        self.mode = mode
        self.power = power
        self.ergWatts = ergWatts
        self.cadence = cadence
        self.heartRate = heartRate
        self.note = note
    }

    /// The watts the trainer holds when this segment runs in ERG: the explicit `ergWatts`, else
    /// the middle of `power`, rounded; `nil` when neither is planned (ERG then can't be offered).
    public var ergTarget: Int? {
        if let ergWatts { return ergWatts }
        guard let power else { return nil }
        return Int(clampingRounded: power.midpoint)
    }
}

extension Array where Element == RideSegment {
    /// Total planned length in seconds.
    nonisolated public var totalSeconds: Int { reduce(0) { $0.saturatingAdd(Swift.max(0, $1.seconds)) } }

    /// Start offset of each segment from the ride's start, in seconds.
    nonisolated public var startOffsets: [Int] {
        var offsets: [Int] = []
        var running = 0
        for segment in self {
            offsets.append(running)
            running = running.saturatingAdd(Swift.max(0, segment.seconds))
        }
        return offsets
    }
}
