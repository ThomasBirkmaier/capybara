import Foundation

/// The backup file (issue #558): a lossless copy of every stored property of all SwiftData
/// models, in the documented format `capybara.backup` version 1 — see
/// `docs/interchange/backup-v1.md`. Unlike the Claude export (`InterchangeExport`), which is a
/// readable view for planning, this file exists only so `TrainingBackupRestorer` can put the
/// store back exactly as it was after the app was deleted or the phone replaced.
///
/// Flat lists of records, one per model, linked by the models' `id`s. Each record mirrors its
/// model's stored property names one to one; a to-one relationship is stored as `<name>Id`, a
/// to-many relationship is the inverse of one of those and is rebuilt from it.
/// `TrainingBackupCoverageTests` compares these names with the SwiftData schema, so a new model
/// property fails the tests until the backup carries it. New fields must be optional here, so
/// older backups keep decoding; a breaking change bumps `formatVersion`.
///
/// Issue #592: the imported activities' series (`ExternalActivity.seriesData`) are not in this
/// file. Each lives in a file of its own beside it (`TrainingBackupActivityFiles`), written once,
/// so the backup after every session stays small however many rides were imported.
nonisolated public struct TrainingBackup: Codable, Equatable, Sendable {
    public static let formatIdentifier = "capybara.backup"
    public static let currentFormatVersion = 1
    /// Issue #895 (review L21): which stored data this app knows, raised with every new stored
    /// property or backup field. It is the last version in the schema snapshot
    /// (`Tests/CapybaraTrainingTests/Fixtures/stored-data-snapshot.txt`), which a test holds it to.
    /// A backup from a newer app may carry fields this one would drop without a word, so it is
    /// refused (`CodingError.newerApp`) rather than restored with gaps.
    public static let currentSchemaVersion = 4
    /// The file extension of a backup file.
    public static let fileExtension = "capybackup"

    public var format: String = TrainingBackup.formatIdentifier
    public var formatVersion: Int = TrainingBackup.currentFormatVersion
    /// Issue #895: `currentSchemaVersion` of the app that wrote the file; absent in backups from
    /// before it (app 2.6 and earlier), which every later app reads.
    public var schemaVersion: Int? = TrainingBackup.currentSchemaVersion
    public var createdAt: Date
    /// Marketing version + build of the app that wrote the file — informational only.
    public var appVersion: String

    public var profiles: [Profile]
    public var categories: [Category]
    public var exercises: [ExerciseRecord]
    public var strengthSnapshots: [Snapshot]
    public var blocks: [Block]
    public var cycles: [Cycle]
    public var days: [Day]
    public var plannedExercises: [Planned]
    public var loggedSets: [SetRecord]
    /// Issue #592; absent in backups from before it.
    public var activities: [Activity]?
    /// Issue #637: the training settings of the app (unit, weight steps, rest timer, calendar
    /// times); absent in backups from before it, which leave the settings as they are.
    public var settings: Settings?
    /// Issue #637: the `UserDefaults` flags of the one-time data fixes that had run on the data
    /// in this file, so a restore can run the ones it lacks. Absent in backups from before it.
    public var appliedDataFixes: [String]?

    nonisolated public struct Profile: Codable, Equatable, Sendable {
        var id: UUID
        var name: String
        var createdAt: Date
        var sortOrder: Int
        var trainingRootCategoryId: UUID?
        var powerProfileData: Data?
        /// Issue #631; absent in backups from before it and until the profile first changes.
        var powerProfileHistoryData: Data?
        var customRideTemplatesData: Data?
        /// Issue #658; absent in backups from before it and until the first focus is applied.
        var focusHistoryData: Data?
        /// Issue #579; always written, absent only in backups from before it, which restore as
        /// the own profile.
        var isCoachedAthlete: Bool?
        /// Issue #751; absent in backups from before it, which restore as purple.
        var exportAccentRaw: String?
        /// `AthleteProfile.exercises` / `.categories` declare no inverse, so they are kept as
        /// lists as well; the restorer only adds what setting the child's `profile` didn't.
        var exerciseIds: [UUID]
        var categoryIds: [UUID]
    }

    nonisolated public struct Category: Codable, Equatable, Sendable {
        var id: UUID
        var name: String
        var colorHex: String
        var sortOrder: Int
        var profileId: UUID?
        var parentId: UUID?
    }

    nonisolated public struct ExerciseRecord: Codable, Equatable, Sendable {
        var id: UUID
        var name: String
        var sortOrder: Int
        var kindRaw: String
        var measurementTargetRaw: String?
        var loadModeRaw: String?
        var oneRMBaseExerciseId: UUID?
        var oneRMFactor: Double?
        var strainFactor: Double?
        var weightStepKg: Double?
        var muscleSharesData: Data?
        var catalogKey: String?
        var profileId: UUID?
        var categoryId: UUID?
    }

    nonisolated public struct Snapshot: Codable, Equatable, Sendable {
        var id: UUID
        var effectiveDate: Date
        var oneRepMaxesData: Data?
        var oneRMSourcesData: Data?
        var profileId: UUID?
    }

    nonisolated public struct Block: Codable, Equatable, Sendable {
        var id: UUID
        var name: String
        var startDate: Date
        var createdAt: Date
        var sortOrder: Int
        var isArchived: Bool
        var isClosed: Bool?
        var isPlanningFinished: Bool
        var holdsFreeRides: Bool
        var repeatedFromBlockId: UUID?
        var defaultTrainingWeekdaysRawValue: String
        var plannedOneRepMaxesData: Data?
        /// Issue #1125 (schema version 4): absent in older backups.
        var pinsBeforeAdoptionData: Data?
        var profileId: UUID?
    }

    nonisolated public struct Cycle: Codable, Equatable, Sendable {
        var id: UUID
        var name: String
        var sortOrder: Int
        var iterations: Int
        var progressionRawValue: String
        var progressionData: Data
        var accessoryProgressionRawValue: String?
        var accessoryProgressionData: Data?
        var generatedFromCycleId: UUID?
        var isRoot: Bool
        var rideScalePercent: Int?
        var isDeload: Bool?
        var deloadPlanData: Data?
        var blockId: UUID?
    }

    nonisolated public struct Day: Codable, Equatable, Sendable {
        var id: UUID
        var date: Date
        var sortOrder: Int
        var note: String
        var statusRawValue: String
        var iterationIndex: Int
        var durationSeconds: Double?
        var averageSetGapSeconds: Double?
        var setGapSampleCount: Int?
        var timeToFirstSetSeconds: Double?
        var startedAt: Date?
        var fitSharedAt: Date?
        var calendarEventIdentifier: String?
        var sessionTypeRaw: String
        var rideName: String
        var rideSegmentsData: Data?
        var rideResultData: Data?
        var rideSamplesData: Data?
        var rideScalingData: Data?
        var rideFormChangesData: Data?
        var rideTemplateId: String?
        var ridePlanPercent: Int?
        var rideOriginRaw: String?
        /// Issue #942 (schema version 2): absent in older backups.
        var plannedStartMinute: Int?
        var cycleId: UUID?
    }

    nonisolated public struct Planned: Codable, Equatable, Sendable {
        var id: UUID
        var sortOrder: Int
        var exerciseId: UUID?
        var loggedExerciseId: UUID?
        var exerciseNameSnapshot: String
        var plannedSets: Int
        var plannedReps: Int
        var targetRPE: Double
        var plannedWeightManual: Double?
        var plannedDurationManual: Double?
        var setPlansData: Data?
        var note: String
        var statusRawValue: String
        var dailyFormDecisionRawValue: String?
        /// Issue #1114 (schema version 3): absent in older backups.
        var deletedExerciseMeasureRaw: String?
        var dayId: UUID?
    }

    nonisolated public struct SetRecord: Codable, Equatable, Sendable {
        var id: UUID
        var setIndex: Int
        var reps: Int
        var weight: Double
        var rpe: Double?
        var durationSeconds: Double?
        var completedAt: Date?
        /// Issue #1125 (schema version 4): absent in older backups.
        var planSetIndex: Int?
        var exerciseId: UUID?
    }

    /// Issue #592: an imported activity, without its series.
    nonisolated public struct Activity: Codable, Equatable, Sendable {
        var id: UUID
        var sourceRaw: String
        var fileFormatRaw: String
        var sportRaw: String
        var name: String
        var notes: String
        var startDate: Date
        var elapsedSeconds: Double
        var movingSeconds: Double?
        var distanceMeters: Double?
        var ascentMeters: Double?
        var averagePower: Int?
        var maxPower: Int?
        var averageHeartRate: Int?
        var maxHeartRate: Int?
        var averageCadence: Int?
        var calories: Int?
        var sourceFileName: String
        var externalID: String
        var importedAt: Date
        /// Whether the activity has a series (`seriesData`), which lives in its own file beside
        /// the backup (`TrainingBackupActivityFiles`).
        var hasSeries: Bool
    }

    /// Issue #637: the app's training settings, each nil when it was never changed from its
    /// default on the device that wrote the backup (and then left alone by a restore). Device-
    /// bound settings (the calendar chosen, paired sensors, folders) are not part of it: their
    /// identifiers only mean something on the device that made them.
    nonisolated public struct Settings: Codable, Equatable, Sendable {
        /// `UnitSystem` raw value.
        public var unitSystem: String?
        public var weightStepKg: Double?
        public var weightStepLb: Double?
        /// The soft tone at the end of a rest.
        public var restTimerSound: Bool?
        /// The remembered rest durations per exercise (`RestDurationMemory.encoded()`).
        public var restDurations: String?
        public var calendarTravelTimeMinutes: Double?
        public var calendarStrengthStartMinute: Int?
        public var calendarRideStartMinute: Int?
        public var freeRideLastErgWatts: Int?

        public init(
            unitSystem: String? = nil, weightStepKg: Double? = nil, weightStepLb: Double? = nil,
            restTimerSound: Bool? = nil, restDurations: String? = nil,
            calendarTravelTimeMinutes: Double? = nil, calendarStrengthStartMinute: Int? = nil,
            calendarRideStartMinute: Int? = nil, freeRideLastErgWatts: Int? = nil
        ) {
            self.unitSystem = unitSystem
            self.weightStepKg = weightStepKg
            self.weightStepLb = weightStepLb
            self.restTimerSound = restTimerSound
            self.restDurations = restDurations
            self.calendarTravelTimeMinutes = calendarTravelTimeMinutes
            self.calendarStrengthStartMinute = calendarStrengthStartMinute
            self.calendarRideStartMinute = calendarRideStartMinute
            self.freeRideLastErgWatts = freeRideLastErgWatts
        }
    }

    /// The ids of the activities whose series a complete restore needs from beside the file.
    public var activityIDsWithSeries: Set<UUID> {
        Set((activities ?? []).filter(\.hasSeries).map(\.id))
    }

    /// What the confirmation before a restore names.
    nonisolated public struct Summary: Equatable, Sendable {
        public var createdAt: Date
        public var blockCount: Int
        public var completedDayCount: Int
        public var loggedSetCount: Int
        /// Issue #592.
        public var activityCount: Int
    }

    public var summary: Summary {
        Summary(
            createdAt: createdAt,
            blockCount: blocks.count,
            completedDayCount: days.filter { $0.statusRawValue == TrainingDayStatus.completed.rawValue }.count,
            loggedSetCount: loggedSets.count,
            activityCount: activities?.count ?? 0
        )
    }
}

// MARK: - Coding

nonisolated public extension TrainingBackup {
    nonisolated enum CodingError: LocalizedError, Equatable {
        case notABackup
        /// The file's bytes aren't the ones that were written (issue #1114).
        case damaged
        case newerFormat(Int)
        /// Issue #895: the format is known, but the stored data holds fields this app lacks.
        case newerApp

        public var errorDescription: String? {
            switch self {
            case .notABackup:
                String(localized: "This file isn't a Capybara backup.")
            case .damaged:
                String(localized: "This backup file is damaged. Choose another one.")
            case .newerFormat(let version):
                String(
                    localized: "A newer Capybara wrote this backup (format \(version)). Update the app first."
                )
            case .newerApp:
                String(localized: "A newer Capybara wrote this backup. Update the app first, then restore it.")
            }
        }
    }

    /// Compact JSON with sorted keys. Dates stay `Double`s (`deferredToDate`) and blobs base64,
    /// so a restore gives back the exact bits that were stored. A number JSON can't hold (NaN,
    /// infinite) is written as a string (`nonFiniteNumbers`) rather than failing the whole backup.
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: Self.nonFiniteNumbers.positiveInfinity,
            negativeInfinity: Self.nonFiniteNumbers.negativeInfinity,
            nan: Self.nonFiniteNumbers.nan
        )
        return try encoder.encode(self)
    }

    /// What a backup file starts with when its JSON is compressed (performance review H5). JSON
    /// itself always starts with `{`, so the two forms can't be mistaken for each other.
    static let compressedMagic = Data("CPBZ".utf8)

    /// The same with a checksum (issue #1114): after these bytes come the CRC-32 of the compressed
    /// JSON (4 bytes, big-endian) and the compressed JSON. Without it a flipped bit could pass as
    /// a slightly different backup.
    static let checkedMagic = Data("CPBC".utf8)

    /// The bytes of a backup file: `checkedMagic`, the checksum, then the JSON of `encoded()` as
    /// raw DEFLATE (performance review H5). The JSON of a backup shrinks to about a tenth, which is what each
    /// session uploads to iCloud.
    func fileData() throws -> Data {
        let json = try encoded()
        let payload = try (json as NSData).compressed(using: .zlib) as Data
        let checksum = withUnsafeBytes(of: CRC32.checksum(payload).bigEndian) { Data($0) }
        return Self.checkedMagic + checksum + payload
    }

    /// The JSON of a backup file in any form: compressed with a checksum (`fileData()`), compressed
    /// without one (before issue #1114) or plain (before performance review H5).
    static func json(ofFile data: Data) throws -> Data {
        let payload: Data
        if data.starts(with: checkedMagic) {
            let checksum = data.dropFirst(checkedMagic.count).prefix(4)
            payload = Data(data.dropFirst(checkedMagic.count + 4))
            guard checksum.count == 4,
                  checksum.reduce(UInt32(0), { $0 << 8 | UInt32($1) }) == CRC32.checksum(payload)
            else { throw CodingError.damaged }
        } else if data.starts(with: compressedMagic) {
            payload = Data(data.dropFirst(compressedMagic.count))
        } else {
            return data
        }
        do {
            return try Inflate.data(payload, limit: FileLimits.backupBytes)
        } catch is Inflate.TooLarge {
            // Issue #892: a crafted file mustn't fill the memory.
            throw FileLimits.TooLarge(fileName: String(localized: "The backup"), limit: FileLimits.backupBytes)
        } catch {
            throw CodingError.notABackup
        }
    }

    /// How a backup spells the numbers JSON has no literal for.
    private static let nonFiniteNumbers = (positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN")

    /// Decodes a backup file, compressed or plain, refusing anything that isn't one or that a
    /// newer app wrote (a newer format, or data this app doesn't know, issue #895). A number that
    /// isn't finite comes back as 0 or nothing (`replaceNonFiniteNumbers`, code review E6).
    static func decode(_ file: Data) throws -> TrainingBackup {
        let data = try json(ofFile: file)
        guard let header = try? JSONDecoder().decode(TrainingBackupHeader.self, from: data),
              header.format == formatIdentifier, let version = header.formatVersion
        else { throw CodingError.notABackup }
        guard version <= currentFormatVersion else { throw CodingError.newerFormat(version) }
        if let schema = header.schemaVersion, schema > currentSchemaVersion { throw CodingError.newerApp }
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: nonFiniteNumbers.positiveInfinity,
            negativeInfinity: nonFiniteNumbers.negativeInfinity,
            nan: nonFiniteNumbers.nan
        )
        var backup = try decoder.decode(TrainingBackup.self, from: data)
        _ = backup.replaceNonFiniteNumbers()
        return backup
    }
}

/// Just the fields that tell a backup file from any other JSON, and whether this app can read it.
private nonisolated struct TrainingBackupHeader: Decodable {
    var format: String?
    var formatVersion: Int?
    var schemaVersion: Int?
}
