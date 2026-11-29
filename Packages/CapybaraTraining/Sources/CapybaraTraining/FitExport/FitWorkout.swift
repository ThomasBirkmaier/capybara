import Foundation

/// One finished workout as the FIT export (issue #445) writes it — a neutral value, independent
/// of SwiftData, so every source shares one encoder: a strength day (`StrengthFitBuilder`) fills
/// `sets`; a ride fills `samples` and `laps`. `FitEncoder` turns it into a `.fit` file that
/// Strava (or any FIT reader) imports.
nonisolated public struct FitWorkout: Equatable, Sendable {

    /// The FIT `sport`/`sub_sport` pair the session is filed under.
    nonisolated public enum Activity: Equatable, Sendable {
        /// `training` / `strength_training` — Strava's "Weight Training", the type it reads
        /// `set` messages for.
        case strengthTraining
        /// `cycling` / `indoor_cycling` — a trainer ride.
        case indoorCycling

        var sport: UInt8 {
            switch self {
            case .strengthTraining: 10
            case .indoorCycling: 2
            }
        }

        var subSport: UInt8 {
            switch self {
            case .strengthTraining: 20
            case .indoorCycling: 6
            }
        }
    }

    /// One lap (a ride segment). An empty `laps` list makes the encoder write a single lap
    /// spanning the whole session — every FIT activity needs at least one.
    nonisolated public struct Lap: Equatable, Sendable {
        public var start: Date
        public var end: Date
        /// Moving time in seconds; nil = `end - start`.
        public var timerSeconds: Double?

        public init(start: Date, end: Date, timerSeconds: Double? = nil) {
            self.start = start
            self.end = end
            self.timerSeconds = timerSeconds
        }
    }

    /// One recorded data point (a ride writes one per second). Missing values are omitted from
    /// the file (written as FIT "invalid"), never written as 0.
    nonisolated public struct Sample: Equatable, Sendable {
        public var time: Date
        public var heartRate: Int?
        public var power: Int?
        public var cadence: Int?
        /// m/s (issue #479).
        public var speed: Double?
        /// Meters ridden up to and including this sample (issue #479).
        public var distance: Double?
        /// The left leg's share of the power in percent (issue #495).
        public var balanceLeft: Double?

        public init(
            time: Date, heartRate: Int? = nil, power: Int? = nil, cadence: Int? = nil,
            speed: Double? = nil, distance: Double? = nil, balanceLeft: Double? = nil
        ) {
            self.time = time
            self.heartRate = heartRate
            self.power = power
            self.cadence = cadence
            self.speed = speed
            self.distance = distance
            self.balanceLeft = balanceLeft
        }
    }

    /// One strength set — a working set or the rest before the next one.
    nonisolated public struct WorkoutSet: Equatable, Sendable {
        public var kind: FitSetKind
        public var start: Date
        public var durationSeconds: Double
        /// nil for a rest or a held (time-targeted) set.
        public var repetitions: Int?
        /// In kg; nil when the set carries no weight (rest, pure bodyweight).
        public var weightKg: Double?
        /// nil for a rest.
        public var category: FitExerciseCategory?

        public init(
            kind: FitSetKind, start: Date, durationSeconds: Double, repetitions: Int? = nil,
            weightKg: Double? = nil, category: FitExerciseCategory? = nil
        ) {
            self.kind = kind
            self.start = start
            self.durationSeconds = durationSeconds
            self.repetitions = repetitions
            self.weightKg = weightKg
            self.category = category
        }

        /// When the set ended — its FIT `timestamp`.
        public var end: Date { start.addingTimeInterval(durationSeconds) }
    }

    public var activity: Activity
    public var start: Date
    public var end: Date
    /// Moving time in seconds (pauses excluded); nil = `end - start`.
    public var timerSeconds: Double?
    /// Total energy in kcal; nil = not known (Strava then estimates or leaves it empty).
    public var calories: Int?
    /// Session averages for a workout without samples (a ride logged by hand, issue #451);
    /// with samples the encoder works them out from those instead.
    public var avgPower: Int?
    public var avgHeartRate: Int?
    public var laps: [Lap]
    public var samples: [Sample]
    public var sets: [WorkoutSet]

    public init(
        activity: Activity, start: Date, end: Date, timerSeconds: Double? = nil, calories: Int? = nil,
        avgPower: Int? = nil, avgHeartRate: Int? = nil,
        laps: [Lap] = [], samples: [Sample] = [], sets: [WorkoutSet] = []
    ) {
        self.activity = activity
        self.start = start
        self.end = end
        self.timerSeconds = timerSeconds
        self.calories = calories
        self.avgPower = avgPower
        self.avgHeartRate = avgHeartRate
        self.laps = laps
        self.samples = samples
        self.sets = sets
    }
}

/// FIT `set_type` of a `FitWorkout.WorkoutSet`: a working set or a rest.
/// Top level rather than nested in `WorkoutSet`, which already sits inside `FitWorkout`.
nonisolated public enum FitSetKind: UInt8, Equatable, Sendable {
    case rest = 0
    case active = 1
}
