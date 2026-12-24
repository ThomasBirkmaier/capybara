import Foundation

/// The Claude exchange file (issue #441): a complete, machine-readable snapshot of the athlete's
/// training data in the documented format `capybara.export`, version 1 — see
/// `docs/interchange/export-v1.md` for the field-by-field description and an annotated example.
///
/// Pure `Codable` value types, deliberately decoupled from the SwiftData models so the format can
/// stay stable while the models evolve. Weights are always kilograms, dates ISO 8601 with a time
/// zone (see `InterchangeExportEncoder`). Raw data is primary; the few derived fields
/// (`Day.tonnageKg`, `Day.performedSetCount`) are convenience only. A breaking change bumps
/// `formatVersion`; new fields may be added without a bump, so readers must ignore unknown keys.
/// Optional values are omitted from the JSON when unknown (`nil`). Built only inside the package
/// (`InterchangeExportBuilder`), so the types rely on their synthesized memberwise initializers.
nonisolated public struct InterchangeExport: Codable, Equatable, Sendable {
    /// The fixed `format` identifier.
    public static let formatIdentifier = "capybara.export"
    /// The format version this build writes.
    public static let currentFormatVersion = 1
    /// The fixed file name written into the exchange folder.
    public static let fileName = "capybara-export.json"

    public var format: String = InterchangeExport.formatIdentifier
    public var formatVersion: Int = InterchangeExport.currentFormatVersion
    public var exportedAt: Date
    /// Marketing version + build of the app that wrote the file — informational only.
    public var appVersion: String
    /// The athlete's display/entry unit — informational only, every weight in the file is kg.
    public var unitPreference: UnitSystem
    public var profile: Profile
    public var exercises: [ExerciseRecord]
    /// Issue #463: the interval library, built-in templates first, then the athlete's own —
    /// what a plan may use as `templateId`.
    public var rideTemplates: [RideTemplate]?
    public var oneRepMaxHistory: [OneRepMaxSnapshot]
    public var blocks: [Block]
    /// Issue #540: the weekly series for the v2 context file; computed from the models, so it
    /// travels with the snapshot. Not part of the v1 file format (never written as v1 any more).
    public var weeklySeries: InterchangeWeeklySeries?
    /// Issue #592: the imported activities (own profile only), oldest first; the v2 files carry
    /// them as rows. Like `weeklySeries`, not part of the v1 file format.
    public var activities: [Activity]?
    /// Issue #594: the training load per week, block and session (own profile only). Like
    /// `weeklySeries`, computed from the models and not part of the v1 file format.
    public var trainingLoad: InterchangeTrainingLoad?
    /// Issue #658: the focus that applies, where each main lift and the bike stand, and the last
    /// 12 weeks the weekly goals count. Like `weeklySeries`, computed from the models and not part
    /// of the v1 file format; only the context file carries it.
    public var focus: InterchangeFocusSection?
}

// MARK: - Imported activities

nonisolated extension InterchangeExport {
    /// One imported activity's summary (issue #592): what `ExternalActivity` holds, without its
    /// series.
    nonisolated public struct Activity: Codable, Equatable, Sendable {
        public var id: UUID
        public var start: Date
        public var sport: ActivitySport
        public var name: String
        public var note: String
        public var elapsedSeconds: Double
        public var movingSeconds: Double?
        public var distanceMeters: Double?
        public var ascentMeters: Double?
        public var averagePower: Int?
        public var maxPower: Int?
        public var averageHeartRate: Int?
        public var maxHeartRate: Int?
        public var averageCadence: Int?
        public var calories: Int?
        public var source: ActivitySource
        /// Issue #631, rides only: the FTP, maximum heart rate and LTHR of the ride's day, which
        /// its zones, IF and training load use (`PowerProfileTimeline`), and which of them are
        /// estimated from the rides of that time.
        public var thresholdWattsThen: Int?
        public var maxHeartRateThen: Int?
        public var thresholdHeartRateThen: Int?
        public var estimatedThen: [PowerProfile.Value]?
    }
}

// MARK: - Profile & library

extension InterchangeExport {
    nonisolated public struct Profile: Codable, Equatable, Sendable {
        public var id: UUID
        public var name: String
        public var createdAt: Date
        /// The power profile (issue #462); absent until the athlete enters it.
        public var power: PowerValues?
        /// The maximum heart rate from the power profile; absent when not entered.
        public var maxHeartRate: Int?
        /// Issue #579: `true` for a coached athlete the user plans for; absent for the user's own
        /// profile.
        public var coached: Bool?
        /// Issue #631: the lactate threshold heart rate; absent when not entered.
        public var thresholdHeartRate: Int?
        /// Issue #631: the power profile over time, oldest first; absent without values.
        public var powerHistory: [PowerHistoryEntry]?
        /// Issue #712: the running FTP estimate from the rides; absent while they show nothing.
        public var thresholdEstimate: ThresholdEstimateRecord?
        /// Issue #734: the learned load curve of each main lift with measured sets; absent without.
        public var loadCurves: [LoadCurveRecord]?
        /// Issue #735: each variation's factor learned from its own sets; absent without.
        public var learnedFactors: [LearnedFactorRecord]?

        public init(
            id: UUID, name: String, createdAt: Date, power: PowerValues? = nil, maxHeartRate: Int? = nil,
            coached: Bool? = nil, thresholdHeartRate: Int? = nil, powerHistory: [PowerHistoryEntry]? = nil,
            thresholdEstimate: ThresholdEstimateRecord? = nil, loadCurves: [LoadCurveRecord]? = nil,
            learnedFactors: [LearnedFactorRecord]? = nil
        ) {
            self.thresholdEstimate = thresholdEstimate
            self.loadCurves = loadCurves
            self.learnedFactors = learnedFactors
            self.coached = coached
            self.id = id
            self.name = name
            self.createdAt = createdAt
            self.power = power
            self.maxHeartRate = maxHeartRate
            self.thresholdHeartRate = thresholdHeartRate
            self.powerHistory = powerHistory
        }
    }

    /// One entry of the power profile's history (issue #631): the values known from `validFrom`
    /// on; a missing value is the one of an older entry.
    nonisolated public struct PowerHistoryEntry: Codable, Equatable, Sendable {
        public var validFrom: Date
        public var sprintWatts: Int?
        public var anaerobicWatts: Int?
        public var mapWatts: Int?
        public var thresholdWatts: Int?
        public var maxHeartRate: Int?
        public var thresholdHeartRate: Int?

        public init(_ entry: PowerProfileHistory.Entry) {
            validFrom = entry.validFrom
            sprintWatts = entry.values.value(.sprint)
            anaerobicWatts = entry.values.value(.anaerobic)
            mapWatts = entry.values.value(.map)
            thresholdWatts = entry.values.value(.threshold)
            maxHeartRate = entry.values.value(.maxHeartRate)
            thresholdHeartRate = entry.values.value(.thresholdHeartRate)
        }
    }

    /// The four reference values of the power profile in watts and the test date (issue #462).
    nonisolated public struct PowerValues: Codable, Equatable, Sendable {
        public var sprintWatts: Int?
        public var anaerobicWatts: Int?
        public var mapWatts: Int?
        public var thresholdWatts: Int?
        public var testedAt: Date?

        public init(_ profile: PowerProfile) {
            sprintWatts = profile.watts(for: .sprint)
            anaerobicWatts = profile.watts(for: .anaerobic)
            mapWatts = profile.watts(for: .map)
            thresholdWatts = profile.watts(for: .threshold)
            testedAt = profile.testedAt
        }
    }

    /// One library exercise. `target`/`load` are the resolved values (an explicit override, else
    /// the kind default) — exactly what the app logs against.
    nonisolated public struct ExerciseRecord: Codable, Equatable, Sendable {
        public var id: UUID
        public var name: String
        public var catalogKey: String?
        public var kind: ExerciseKind
        public var target: SetTarget
        public var load: SetLoad
        /// Muscle-group slug → share (not necessarily summing to 1). Empty when unassigned.
        public var muscleShares: [String: Double]
        public var categoryName: String?
        /// A variation's base main lift (effective 1RM = base 1RM × `oneRepMaxFactor`).
        public var oneRepMaxBaseExerciseId: UUID?
        public var oneRepMaxFactor: Double?
        /// The exercise's own smallest weight step in kg (issue #510); absent ⇒ the app's
        /// global step applies.
        public var weightStepKg: Double?
        /// Issue #862: the systemic load per hard set as the app resolves it (own value, else a
        /// variation's base's, else the kind default); absent for movement exercises.
        public var systemicLoad: Double?
    }

    /// One versioned 1RM snapshot: its values apply from `effectiveDate` until a later snapshot.
    nonisolated public struct OneRepMaxSnapshot: Codable, Equatable, Sendable {
        public var id: UUID
        public var effectiveDate: Date
        public var values: [OneRepMaxValue]
    }

    nonisolated public struct OneRepMaxValue: Codable, Equatable, Sendable {
        public var exerciseId: UUID
        public var valueKg: Double
        public var source: OneRMSource
    }

    /// A block's frozen (planned) 1RM for one exercise — no provenance, it's a pin.
    nonisolated public struct PlannedOneRepMax: Codable, Equatable, Sendable {
        public var exerciseId: UUID
        public var valueKg: Double
    }
}

// MARK: - Block tree

extension InterchangeExport {
    /// The block's place in the Planning → Active → Closed lifecycle (see `BlockLifecycle`).
    nonisolated public enum BlockStatus: String, Codable, Equatable, Sendable {
        case planning
        case active
        case closed
    }

    nonisolated public struct Block: Codable, Equatable, Sendable {
        public var id: UUID
        public var name: String
        public var startDate: Date
        public var createdAt: Date
        public var status: BlockStatus
        public var isArchived: Bool
        /// Calendar weekday components, 1 = Sunday … 7 = Saturday.
        public var trainingWeekdays: [Int]
        public var plannedOneRepMaxes: [PlannedOneRepMax]
        public var cycles: [Cycle]
        /// Issue #502: `true` only on the hidden container for rides started from the Ride tab
        /// while no block ran. It is no training block; omitted (nil) on every real block.
        public var holdsFreeRides: Bool?
    }

    nonisolated public struct Progression: Codable, Equatable, Sendable {
        public var type: ProgressionType
        public var config: ProgressionConfig
    }

    nonisolated public struct Cycle: Codable, Equatable, Sendable {
        public var id: UUID
        public var name: String
        public var sortOrder: Int
        public var iterations: Int
        public var isRoot: Bool
        /// Set when this cycle was materialized from another cycle's iterations.
        public var generatedFromCycleId: UUID?
        /// Progression of the main lifts.
        public var progression: Progression
        /// Progression of everything that is not a main lift (follows `progression` on legacy cycles).
        public var accessoryProgression: Progression
        /// Issue #465: the week's adjustment of its library rides in percent; absent for ±0.
        public var rideScalePercent: Int?
        /// Issue #516: true for a week marked as deload, false (since review 56) for one marked as
        /// none; absent for an unmarked week.
        public var deload: Bool?
        public var days: [Day]
    }

    nonisolated public struct Day: Codable, Equatable, Sendable {
        /// A strength day. Readers must tolerate `sessionType` values they don't know.
        public static let strengthSessionType = "strength"
        /// A cycling day (issue #446) has empty `exercises` and carries `cycling` instead.
        public static let cyclingSessionType = "cycling"

        public var id: UUID
        public var date: Date
        public var sortOrder: Int
        public var iterationIndex: Int
        public var sessionType: String = Day.strengthSessionType
        public var status: TrainingDayStatus
        public var note: String
        public var startedAt: Date?
        public var durationSeconds: Double?
        public var timeToFirstSetSeconds: Double?
        public var averageSetGapSeconds: Double?
        public var setGapSampleCount: Int?
        /// Derived: Σ reps × weight over the day's performed sets of loaded exercises.
        public var tonnageKg: Double
        /// Derived: number of performed sets (measured value > 0) across the day.
        public var performedSetCount: Int
        public var exercises: [ExerciseSlot]
        /// Present exactly when `sessionType == "cycling"` (issue #446).
        public var cycling: InterchangeCyclingSession?
        /// Issue #942: the planned start time (`"HH:mm"`, the phone's clock) of a day that is
        /// planned, not started and has nothing logged; absent otherwise, so the checksum of a day
        /// without one stays as it was before start times existed.
        public var startTime: String?
    }

    /// One exercise slot of a day: the plan (per set) and the log (per set).
    nonisolated public struct ExerciseSlot: Codable, Equatable, Sendable {
        public var id: UUID
        public var sortOrder: Int
        /// The planned library exercise; nil when it was deleted (see `exerciseName`).
        public var exerciseId: UUID?
        /// The substitute actually performed — only present when it differs from `exerciseId`.
        public var loggedExerciseId: UUID?
        /// Display name of the effective exercise (live name, or the snapshot kept after deletion).
        public var exerciseName: String?
        public var status: PlannedExerciseStatus
        public var note: String
        public var plannedSets: [PlannedSet]
        public var loggedSets: [LoggedSet]
        /// The athlete's answer to the day-form suggestion for this exercise (`DailyFormDecision`:
        /// `accepted` or `dismissed`); absent while unanswered or never offered. Not part of the
        /// day's checksum.
        public var dailyForm: String?
    }

    nonisolated public struct PlannedSet: Codable, Equatable, Sendable {
        public var setIndex: Int
        public var reps: Int
        public var rpe: Double
        /// Manual planned weight in kg (accessories; main lifts derive theirs from the 1RM).
        public var weight: Double?
        public var durationSeconds: Double?
        public var isAMRAP: Bool
    }

    nonisolated public struct LoggedSet: Codable, Equatable, Sendable {
        public var setIndex: Int
        public var reps: Int
        /// kg — the barbell load for loaded work, the added weight for bodyweight + weight.
        public var weight: Double
        public var rpe: Double?
        public var durationSeconds: Double?
        public var completedAt: Date?
        /// Not performed: the set's measured value (weight / duration / reps) is 0.
        public var isSkipped: Bool

        /// The model's `LoggedSet.holdsRecordedValue`: checked off, or carrying a weight or a held
        /// duration. A row the session only laid out for a planned set holds none (issue #919).
        public var holdsRecordedValue: Bool {
            completedAt != nil || weight > 0 || (durationSeconds ?? 0) > 0
        }
    }
}
