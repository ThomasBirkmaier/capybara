import Foundation
import OSLog

/// One activity read from a file, ready to import (issue #592): the summary, and for a ride its
/// series already compressed, so the import only has to insert it. `Sendable`, so files are read
/// off the main actor.
nonisolated public struct ParsedActivity: Equatable, Sendable {
    public var source: ActivitySource
    public var fileFormat: ActivityFileFormat
    public var sport: ActivitySport
    public var name: String
    public var notes: String
    public var start: Date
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
    public var sourceFileName: String
    public var externalID: String
    /// `ActivitySeries.encoded()` for a ride with data points; nil otherwise.
    public var seriesData: Data?
    /// Whether the series carries a left/right balance while pedaling (issue #593), so a ride
    /// imported before the balance was read can get it from a second import.
    public var hasBalance = false
}

/// Reads one activity file (issue #592): FIT, GPX or TCX, each also gzipped (`.fit.gz`, as
/// Strava's archive stores them). The archive's `activities.csv` (`StravaActivityIndex`), when
/// given, supplies the title, description, type and Strava's id. Pure and `nonisolated`.
nonisolated public enum ActivityFileReader {

    nonisolated public enum ReadError: LocalizedError, Equatable {
        case unsupportedFile
        case damaged
        case notAnActivity
        case noTime
        /// Larger than `FileLimits.activityFileBytes`, packed or unpacked (issue #892).
        case tooLarge

        public var errorDescription: String? {
            switch self {
            case .unsupportedFile: String(localized: "Not a FIT, GPX or TCX file.")
            case .damaged: String(localized: "The file can't be read.")
            case .notAnActivity: String(localized: "The file holds a route or workout, not an activity.")
            case .noTime: String(localized: "The file has no start time.")
            case .tooLarge:
                String(localized: "The file is larger than \(FileLimits.activityFileBytes / 1_048_576) MB.")
            }
        }
    }

    /// The format a file name stands for (`.gz` looked through); nil for any other file.
    public static func format(ofFileNamed name: String) -> ActivityFileFormat? {
        var lower = name.lowercased()
        if lower.hasSuffix(".gz") { lower.removeLast(3) }
        if lower.hasSuffix(".fit") { return .fit }
        if lower.hasSuffix(".gpx") { return .gpx }
        if lower.hasSuffix(".tcx") { return .tcx }
        return nil
    }

    /// The activity in `data`, a file named `fileName` (its path within the archive, for the
    /// Strava archive). Values the file can't really have measured are dropped
    /// (`ActivityPlausibility`, issue #891).
    public static func read(
        _ data: Data, fileName: String, archive: StravaActivityIndex? = nil, now: Date = .now
    ) throws -> ParsedActivity {
        guard let format = format(ofFileNamed: fileName) else { throw ReadError.unsupportedFile }
        guard data.count <= FileLimits.activityFileBytes else { throw ReadError.tooLarge }
        var bytes = data
        if Gzip.isGzip(bytes) {
            let unpacked: Data?
            do {
                unpacked = try Gzip.decompress(bytes, limit: FileLimits.activityFileBytes)
            } catch {
                throw ReadError.tooLarge
            }
            guard let unpacked else { throw ReadError.damaged }
            bytes = unpacked
        }
        let content: ActivityFileContent
        do {
            switch format {
            case .fit: content = try FitActivityDecoder.decode(bytes)
            case .gpx: content = try GPXActivityParser.parse(bytes)
            case .tcx: content = try TCXActivityParser.parse(bytes)
            }
        } catch FitActivityDecoder.DecodeError.notAnActivity {
            throw ReadError.notAnActivity
        } catch {
            throw ReadError.damaged
        }
        return try assemble(
            ActivityPlausibility.sanitized(content, now: now), format: format, fileName: fileName,
            entry: archive?.entry(forFile: fileName)
        )
    }

    /// The file's own summary, with what it lacks worked out from its points; the archive's
    /// title, description and type over the file's.
    static func assemble(
        _ content: ActivityFileContent, format: ActivityFileFormat, fileName: String,
        entry: StravaActivityIndex.Entry?
    ) throws -> ParsedActivity {
        let points = content.points
        guard let start = content.start ?? points.first?.time else { throw ReadError.noTime }
        let fileSport = content.fileSport ?? ActivitySport.fromName(content.sportName)
        let sport = ActivitySport.resolve(fileSport: fileSport, archiveType: entry?.type)
        let figures = ActivityFigures(points)
        let elapsed = min(
            content.elapsedSeconds
                ?? points.last.map { max(0, $0.time.timeIntervalSince(start)) }
                ?? content.movingSeconds
                ?? 0,
            Plausible.maxActivitySeconds
        )

        // Issue #1116 (review F9): a file that names no sport (a GPX without `<type>`, Apple
        // Health's export) keeps its series too, so it can be counted as a ride later
        // (`ExternalActivity.countAsRide`) with its curves and map.
        let namesNoSport = fileSport == nil && (entry?.type).flatMap(ActivitySport.fromName) == nil
        let (seriesData, hasBalance) = sport.isCycling || namesNoSport
            ? storedSeries(points, start: start, lapStarts: content.lapStarts)
            : (nil, false)
        return ParsedActivity(
            source: entry == nil ? .file : .stravaArchive,
            fileFormat: format,
            sport: sport,
            name: (entry?.name).flatMap { $0.isEmpty ? nil : $0 } ?? content.name,
            notes: (entry?.description).flatMap { $0.isEmpty ? nil : $0 } ?? content.notes,
            start: start,
            elapsedSeconds: elapsed,
            // The figures worked out from the points get the same limits as the file's own (#891).
            movingSeconds: content.movingSeconds
                ?? Plausible.value(figures.movingSeconds, in: 0...Plausible.maxActivitySeconds),
            distanceMeters: content.distanceMeters
                ?? Plausible.value(figures.distanceMeters, in: 0...Plausible.maxDistanceMeters),
            ascentMeters: content.ascentMeters
                ?? Plausible.value(figures.ascentMeters, in: 0...Plausible.maxAscentMeters),
            averagePower: content.averagePower ?? figures.averagePower,
            maxPower: content.maxPower ?? figures.maxPower,
            averageHeartRate: content.averageHeartRate ?? figures.averageHeartRate,
            maxHeartRate: content.maxHeartRate ?? figures.maxHeartRate,
            averageCadence: content.averageCadence ?? figures.averageCadence,
            calories: content.calories,
            sourceFileName: fileName,
            externalID: entry?.activityID ?? "",
            seriesData: seriesData,
            hasBalance: hasBalance
        )
    }

    /// A ride's stored curves, and whether it has a balance the page can show: one with pedaling
    /// power beside it.
    private static func storedSeries(
        _ points: [ActivityPoint], start: Date, lapStarts: [Date]
    ) -> (data: Data?, hasBalance: Bool) {
        guard !points.isEmpty else { return (nil, false) }
        let series = ActivitySeries(points: points, start: start, lapStarts: lapStarts)
        guard !series.isEmpty else { return (nil, false) }
        do {
            let data = try series.encoded()
            let hasBalance = series.hasBalance
                && RideBalance.leftShare(power: series.power, balance: series.balance) != nil
            return (data, hasBalance)
        } catch {
            // Issue #894 (review F5): not silent; the activity still comes in, without curves.
            Logger.persistence.error("A ride's series couldn't be stored: \(error.localizedDescription)")
            return (nil, false)
        }
    }
}

/// The summary worked out from data points, for files that carry none (GPX, most TCX).
nonisolated struct ActivityFigures: Equatable {
    var movingSeconds: Double?
    var distanceMeters: Double?
    var ascentMeters: Double?
    var averagePower: Int?
    var maxPower: Int?
    var averageHeartRate: Int?
    var maxHeartRate: Int?
    var averageCadence: Int?

    /// Below this a point counts as standing still.
    static let movingSpeed = 0.5
    /// A longer gap between two points counts as a pause.
    static let pauseGap: TimeInterval = 10
    /// Climbing counts only once the altitude rose this far, so sensor noise adds nothing.
    static let ascentThreshold = 3.0

    init(_ points: [ActivityPoint]) {
        distanceMeters = points.compactMap(\.distance).max() ?? Self.trackLength(points)
        movingSeconds = Self.movingTime(points)
        ascentMeters = Self.ascent(points.compactMap(\.altitude))
        let powers = points.compactMap(\.power)
        averagePower = Self.mean(powers)
        maxPower = powers.max()
        let heartRates = points.compactMap(\.heartRate).filter { $0 > 0 }
        averageHeartRate = Self.mean(heartRates)
        maxHeartRate = heartRates.max()
        // Pedaling only, as the app averages cadence: coasting isn't 0 rpm of effort.
        averageCadence = Self.mean(points.compactMap(\.cadence).filter { $0 > 0 })
    }

    static func mean(_ values: [Int]) -> Int? {
        guard !values.isEmpty else { return nil }
        return Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
    }

    /// The length of the track along its positions; nil without two.
    static func trackLength(_ points: [ActivityPoint]) -> Double? {
        let positions = points.filter(\.hasPosition)
        guard positions.count >= 2 else { return nil }
        return zip(positions, positions.dropFirst()).reduce(0.0) { $0 + meters(from: $1.0, to: $1.1) }
    }

    /// The time between consecutive points closer than `pauseGap` in which something moved; nil
    /// with fewer than two points.
    static func movingTime(_ points: [ActivityPoint]) -> Double? {
        guard points.count >= 2 else { return nil }
        var total: TimeInterval = 0
        for (previous, next) in zip(points, points.dropFirst()) {
            let gap = next.time.timeIntervalSince(previous.time)
            guard gap > 0, gap <= pauseGap else { continue }
            let speed: Double?
            if let from = previous.distance, let to = next.distance {
                speed = (to - from) / gap
            } else if let value = next.speed {
                speed = value
            } else if previous.hasPosition, next.hasPosition {
                speed = meters(from: previous, to: next) / gap
            } else {
                speed = nil
            }
            if (speed ?? movingSpeed) >= movingSpeed { total += gap }
        }
        return total
    }

    /// The meters climbed, counting a rise only once it reached `ascentThreshold`; nil without
    /// altitudes.
    static func ascent(_ altitudes: [Double]) -> Double? {
        guard var reference = altitudes.first else { return nil }
        var total = 0.0
        for altitude in altitudes.dropFirst() {
            if altitude < reference {
                reference = altitude
            } else if altitude - reference >= ascentThreshold {
                total += altitude - reference
                reference = altitude
            }
        }
        return total
    }

    /// The great-circle distance in meters (haversine).
    static func meters(from first: ActivityPoint, to second: ActivityPoint) -> Double {
        guard let lat1 = first.latitude, let lon1 = first.longitude,
              let lat2 = second.latitude, let lon2 = second.longitude else { return 0 }
        let radius = 6_371_000.0
        let dLat = (lat2 - lat1) * .pi / 180
        let dLon = (lon2 - lon1) * .pi / 180
        let haversine = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1 * .pi / 180) * cos(lat2 * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return radius * 2 * atan2(haversine.squareRoot(), (1 - haversine).squareRoot())
    }
}
