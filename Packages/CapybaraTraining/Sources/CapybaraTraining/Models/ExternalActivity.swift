import Foundation
import SwiftData

/// An activity recorded outside the app and imported from a file (issue #592): a ride from the
/// Strava archive or a bike computer, or another sport. Deliberately not a `TrainingDay`, since it
/// belongs to no block, cycle or plan. Always the athlete's own training (coached athletes don't
/// import).
///
/// One row per activity: the summary figures as plain properties, and for rides the per-second
/// series (power, heart rate, cadence, speed, altitude, distance, position) as one compressed
/// blob in `seriesData` (`ActivitySeries`). The original file isn't kept. Other sports keep only
/// their summary.
@Model
public final class ExternalActivity {
    public var id: UUID = UUID()
    /// Where it came from (`ActivitySource`), read through `source`.
    var sourceRaw: String = ActivitySource.file.rawValue
    /// The file format it was read from (`ActivityFileFormat`), read through `fileFormat`.
    var fileFormatRaw: String = ActivityFileFormat.fit.rawValue
    /// The sport (`ActivitySport`), read through `sport`.
    var sportRaw: String = ActivitySport.other.rawValue
    /// The title from Strava or the file; empty when neither had one.
    public var name: String = ""
    /// Strava's description of the activity; empty without one.
    public var notes: String = ""
    public var startDate: Date = Date()
    /// From start to end, pauses included.
    public var elapsedSeconds: Double = 0
    /// Moving time (the device's timer time); nil when the file didn't say and it couldn't be
    /// worked out.
    public var movingSeconds: Double?
    public var distanceMeters: Double?
    public var ascentMeters: Double?
    public var averagePower: Int?
    public var maxPower: Int?
    public var averageHeartRate: Int?
    public var maxHeartRate: Int?
    public var averageCadence: Int?
    public var calories: Int?
    /// The file's name as it was imported (for the Strava archive its path in the archive, such
    /// as `activities/1234.fit.gz`).
    public var sourceFileName: String = ""
    /// Strava's activity id from the archive's `activities.csv`; empty for a single file. A
    /// second import of the same archive recognizes its activities by it.
    public var externalID: String = ""
    public var importedAt: Date = Date()
    /// The per-second series (`ActivitySeries.encoded()`), read through `series`; nil for other
    /// sports and for a file without samples.
    @Attribute(.externalStorage) var seriesData: Data?
    /// Issue #637: the backup this activity was restored from said it had a series, but its file
    /// couldn't be read then. Keeps the next backups flagging `hasSeries`, so the file is looked
    /// for again, until `TrainingBackupActivityFiles.fillMissingSeries` puts it back.
    public var seriesMissing: Bool = false
    /// Performance review H3: the ride's figures from its series (`RideFingerprint.encoded()`),
    /// read through `fingerprint`, so lists, the Progress tab and the export don't decode the
    /// series again. Made in the background by `RideFingerprints`; nil until then, for other
    /// sports, and once the series is replaced (`replaceSeries`). Derived from `seriesData`, so
    /// the backup leaves it out and it is made again after a restore.
    var fingerprintData: Data?

    @Transient var seriesCache = DecodeCache<ActivitySeries?>()
    @Transient var fingerprintCache = DecodeCache<RideFingerprint?>()

    public init() {}

    public var source: ActivitySource {
        get { ActivitySource(rawValue: sourceRaw) ?? .file }
        set { sourceRaw = newValue.rawValue }
    }

    public var fileFormat: ActivityFileFormat {
        get { ActivityFileFormat(rawValue: fileFormatRaw) ?? .fit }
        set { fileFormatRaw = newValue.rawValue }
    }

    /// Falls back to `.other` for a value a newer app wrote.
    public var sport: ActivitySport {
        get { ActivitySport(rawValue: sportRaw) ?? .other }
        set { sportRaw = newValue.rawValue }
    }

    public var hasSeries: Bool { seriesData != nil }

    /// Issue #1116 (review F9): an activity whose file named no sport, kept with its series, can
    /// be counted as the ride it most often is; then it gets the ride's page, its load and its
    /// place among the rides.
    public var canCountAsRide: Bool { sport == .other && hasSeries }

    /// Counts the activity as an outdoor ride (`canCountAsRide`); its route fingerprint follows
    /// at the next refresh, as for a newly imported ride.
    public func countAsRide() {
        guard canCountAsRide else { return }
        sport = .ride
    }

    /// The decoded series; nil without one or for an undecodable blob.
    public var series: ActivitySeries? {
        seriesCache.resolve(seriesData, fallback: nil) { data -> ActivitySeries?? in
            guard let series = ActivitySeries(data: data) else { return nil }
            return .some(series)
        }
    }

    /// The stored figures of the series (performance review H3); nil while they aren't made yet
    /// or were made with rules too old to read. Readers fall back to the series then.
    public var fingerprint: RideFingerprint? {
        fingerprintCache.resolve(fingerprintData, fallback: nil) { data -> RideFingerprint?? in
            guard let fingerprint = RideFingerprint(data: data) else { return nil }
            return .some(fingerprint)
        }
    }

    /// Whether the stored fingerprint was made with today's rules, without decoding it
    /// (`RideFingerprint.isCurrent(data:)`).
    public var hasCurrentFingerprint: Bool {
        fingerprintData.map(RideFingerprint.isCurrent(data:)) ?? false
    }

    /// Sets the series and drops the figures made from the old one. Every write of the series
    /// goes through here.
    public func replaceSeries(_ data: Data?) {
        seriesData = data
        fingerprintData = nil
    }

    /// When it ended: the start plus the elapsed time.
    public var endDate: Date { startDate.addingTimeInterval(elapsedSeconds) }
}

/// Where an `ExternalActivity` came from.
nonisolated public enum ActivitySource: String, CaseIterable, Codable, Sendable {
    /// Strava's data archive ("Download your data"), with `activities.csv` naming each file.
    case stravaArchive
    /// A single file: from a bike computer, the Files app or the share sheet.
    case file
}

/// The file format an `ExternalActivity` was read from.
nonisolated public enum ActivityFileFormat: String, CaseIterable, Codable, Sendable {
    case fit
    case gpx
    case tcx
}
