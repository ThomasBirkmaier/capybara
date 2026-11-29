import Foundation

/// The activity page of an imported ride (issue #593): its figures, the curves over the ride
/// and the line on the map, computed from the stored summary and the per-second series
/// (`ActivitySeries`). Nothing here is stored; a ride is analysed again whenever it is shown.
///
/// - **Short gaps.** Bike computers with smart recording write a value every few seconds, so a
///   gap of up to `filledGap` seconds between two values carries the earlier value forward
///   before power and heart rate are analysed. Longer gaps are pauses and stay out.
/// - **Figures.** The file's own summary wins (moving time, distance, climbing, averages and
///   maxima, as Strava shows them); the series fills in what the file didn't say. Weighted
///   power is normalized power over the recorded seconds (`RideMetrics.normalizedPower`), work
///   the sum of the watts, the intensity the weighted power over today's FTP.
/// - **Zones and bests** use the athlete's profile as it is today, and the same windows as a
///   ride in Capybara (`RideBests`).
/// - **Left/right balance** from two-sided power-meter pedals, weighted by power over the
///   pedaling seconds like a ride in Capybara (`RideBalance`).
nonisolated public enum ActivityAnalysis {

    /// Gaps up to this many seconds between two values are filled with the earlier value.
    public static let filledGap = 10
    /// The curves are drawn from at most this many points.
    public static let maxTracePoints = 600
    /// The map line keeps at most this many positions.
    public static let maxRoutePoints = 2_000
    /// A climb counts once the altitude rose this many meters above the last low.
    static let ascentThresholdMeters = 3.0

    // MARK: - Figures

    /// The summary an activity file brought along (`ExternalActivity`'s plain properties).
    nonisolated public struct Figures: Equatable, Sendable {
        public var elapsedSeconds: Double
        public var movingSeconds: Double?
        public var distanceMeters: Double?
        public var ascentMeters: Double?
        public var averagePower: Int?
        public var maxPower: Int?
        public var averageHeartRate: Int?
        public var maxHeartRate: Int?
        public var averageCadence: Int?

        public init(
            elapsedSeconds: Double = 0, movingSeconds: Double? = nil, distanceMeters: Double? = nil,
            ascentMeters: Double? = nil, averagePower: Int? = nil, maxPower: Int? = nil,
            averageHeartRate: Int? = nil, maxHeartRate: Int? = nil, averageCadence: Int? = nil
        ) {
            self.elapsedSeconds = elapsedSeconds
            self.movingSeconds = movingSeconds
            self.distanceMeters = distanceMeters
            self.ascentMeters = ascentMeters
            self.averagePower = averagePower
            self.maxPower = maxPower
            self.averageHeartRate = averageHeartRate
            self.maxHeartRate = maxHeartRate
            self.averageCadence = averageCadence
        }
    }

    nonisolated public struct Summary: Equatable, Sendable {
        public var elapsedSeconds: Double
        public var movingSeconds: Double?
        public var distanceMeters: Double?
        public var ascentMeters: Double?
        /// m/s: the distance over the moving time.
        public var averageSpeed: Double?
        public var averagePower: Double?
        public var normalizedPower: Double?
        public var maxPower: Double?
        public var averageHeartRate: Double?
        public var maxHeartRate: Double?
        /// Over the pedaling seconds (cadence > 0).
        public var averageCadence: Double?
        public var kilojoules: Double?
        /// Weighted power over today's FTP; nil without either.
        public var intensityFactor: Double?
        /// Seconds per zone, index 0 = Z1; empty without the zone's reference (FTP, max HR).
        public var powerZoneSeconds: [Int]
        public var heartRateZoneSeconds: [Int]
        public var bests: RideBests.Bests
        /// How far heart rate drifted against power from the first half of the paired seconds
        /// to the second, in percent, as for a ride in Capybara (`RideAnalysis`, issue #628);
        /// nil with fewer than two minutes of power and heart rate together.
        public var decouplingPercent: Double?
        /// The left leg's share of the power in percent over the pedaling seconds, as for a ride
        /// in Capybara (`RideBalance`); nil without balance data.
        public var balanceLeft: Double?
        /// The left share as 10-second means; empty without balance data.
        public var balanceTrace: [Double?]
    }

    /// The figures of a ride from its file's summary and its series (nil for a file without
    /// samples), with zones from `profile`.
    public static func summarize(figures: Figures, series: ActivitySeries?, profile: PowerProfile?) -> Summary {
        let power = series.map { filled($0.power) } ?? []
        let heartRate = series.map { filled($0.heartRate) } ?? []
        let watts = power.compactMap { $0 }
        let beats = heartRate.compactMap { $0 }
        let cadence = (series?.cadence ?? []).compactMap { $0 }.filter { $0 > 0 }
        let balance = series.map { filled($0.balance) } ?? []
        let balanceLeft = RideBalance.leftShare(power: power, balance: balance)
        let moving = positive(figures.movingSeconds) ?? series.flatMap { positive(Double(recordedSeconds($0))) }
        let distance = positive(figures.distanceMeters) ?? series.flatMap { positive(lastDistance($0)) }
        let normalized = RideMetrics.normalizedPower(watts)
        let threshold = profile?.watts(for: .threshold)
        return Summary(
            elapsedSeconds: figures.elapsedSeconds,
            movingSeconds: moving,
            distanceMeters: distance,
            ascentMeters: positive(figures.ascentMeters) ?? series.flatMap { positive(ascent($0.altitude)) },
            averageSpeed: distance.flatMap { meters in moving.map { meters / $0 } },
            averagePower: figures.averagePower.map(Double.init) ?? RideAnalysis.mean(watts),
            normalizedPower: normalized,
            maxPower: figures.maxPower.map(Double.init) ?? watts.max().map(Double.init),
            averageHeartRate: figures.averageHeartRate.map(Double.init) ?? RideAnalysis.mean(beats),
            maxHeartRate: figures.maxHeartRate.map(Double.init) ?? beats.max().map(Double.init),
            averageCadence: figures.averageCadence.map(Double.init) ?? RideAnalysis.mean(cadence),
            kilojoules: watts.isEmpty ? nil : Double(watts.reduce(0, +)) / 1_000,
            intensityFactor: normalized.flatMap { weighted in
                threshold.flatMap { $0 > 0 ? weighted / Double($0) : nil }
            },
            // Without a series (a manual log) there is no time in any zone to show.
            powerZoneSeconds: watts.isEmpty
                ? [] : RideAnalysis.zoneSeconds(power, zones: TrainingZones.powerZones(profile: profile)),
            heartRateZoneSeconds: beats.isEmpty
                ? [] : RideAnalysis.zoneSeconds(heartRate, zones: TrainingZones.heartRateZones(profile: profile)),
            bests: series == nil ? RideBests.Bests() : RideBests.bests(power: power, heartRate: heartRate),
            decouplingPercent: decoupling(power: power, heartRate: heartRate),
            balanceLeft: balanceLeft,
            balanceTrace: balanceLeft == nil ? [] : RideBalance.trace(power: power, balance: balance)
        )
    }

    /// Heart rate's drift against power (issue #628): the efficiency (watts per beat) of the
    /// first half of the seconds with both values against the second half, like
    /// `RideAnalysis` measures a ride in Capybara. Seconds without pedaling stay out.
    static func decoupling(power: [Int?], heartRate: [Int?]) -> Double? {
        let paired = zip(power, heartRate).compactMap { watts, beats -> (Int, Int)? in
            guard let watts, watts > 0, let beats else { return nil }
            return (watts, beats)
        }
        guard paired.count >= RideAnalysis.minimumPairedSeconds else { return nil }
        let half = paired.count / 2
        guard let first = RideAnalysis.efficiency(Array(paired[..<half])),
              let second = RideAnalysis.efficiency(Array(paired[half...])), first > 0 else { return nil }
        return (first - second) / first * 100
    }

    /// The bests of a series, the same way `summarize` finds them.
    public static func bests(_ series: ActivitySeries) -> RideBests.Bests {
        RideBests.bests(power: filled(series.power), heartRate: filled(series.heartRate))
    }

    /// `series` with every gap of up to `maxGap` seconds between two values filled with the
    /// earlier value; longer gaps and the ends stay as they are.
    static func filled(_ series: [Int?], maxGap: Int = filledGap) -> [Int?] {
        var result = series
        var last: (index: Int, value: Int)?
        for (index, value) in series.enumerated() {
            guard let value else { continue }
            if let previous = last, index - previous.index > 1, index - previous.index - 1 <= maxGap {
                for gap in (previous.index + 1)..<index { result[gap] = previous.value }
            }
            last = (index, value)
        }
        return result
    }

    /// Seconds with any value, short gaps (up to `filledGap`, smart recording) counted as
    /// recorded: the ridden time when the file didn't say.
    static func recordedSeconds(_ series: ActivitySeries) -> Int {
        let present: [Int?] = (0..<series.count).map { second in
            series.power[second] != nil || series.heartRate[second] != nil || series.cadence[second] != nil
                || series.speed[second] != nil || series.latitude[second] != nil ? 1 : nil
        }
        return filled(present).filter { $0 != nil }.count
    }

    /// Meters at the last second with a distance.
    static func lastDistance(_ series: ActivitySeries) -> Double? {
        series.distance.last { $0 != nil }.flatMap { $0 }.map { Double($0) / 10 }
    }

    /// Meters climbed: every rise of at least `ascentThresholdMeters` above the last low, so the
    /// altimeter's noise doesn't add up. `altitude` in decimeters.
    static func ascent(_ altitude: [Int?]) -> Double? {
        let meters = altitude.compactMap { $0 }.map { Double($0) / 10 }
        guard var low = meters.first else { return nil }
        var total = 0.0
        for value in meters.dropFirst() {
            if value - low >= ascentThresholdMeters {
                total += value - low
                low = value
            } else if value < low {
                low = value
            }
        }
        return total
    }

    private static func positive(_ value: Double?) -> Double? {
        guard let value, value > 0, value.isFinite else { return nil }
        return value
    }

    // MARK: - Curves

    /// What the curves run along.
    nonisolated public enum Axis: String, CaseIterable, Sendable {
        /// Minutes since the start, pauses included.
        case time
        /// Kilometers covered.
        case distance
    }

    /// One point of the curves: the means of a few seconds.
    nonisolated public struct TracePoint: Equatable, Sendable {
        /// The bucket's middle second since the start.
        public var second: Int
        /// The last distance in the bucket; nil without one.
        public var kilometers: Double?
        public var power: Double?
        public var heartRate: Double?
        public var cadence: Double?
        /// km/h.
        public var speed: Double?
        /// Meters above sea level.
        public var altitude: Double?

        public init(
            second: Int, kilometers: Double? = nil, power: Double? = nil, heartRate: Double? = nil,
            cadence: Double? = nil, speed: Double? = nil, altitude: Double? = nil
        ) {
            self.second = second
            self.kilometers = kilometers
            self.power = power
            self.heartRate = heartRate
            self.cadence = cadence
            self.speed = speed
            self.altitude = altitude
        }

        /// Where the point sits on `axis`: minutes or kilometers.
        public func position(on axis: Axis) -> Double? {
            switch axis {
            case .time: Double(second) / 60
            case .distance: kilometers
            }
        }
    }

    /// The series as at most `maxPoints` points of equal seconds; a bucket without any value
    /// (a pause) is left out.
    public static func trace(_ series: ActivitySeries, maxPoints: Int = maxTracePoints) -> [TracePoint] {
        guard !series.isEmpty, maxPoints > 0 else { return [] }
        let size = max(1, Int((Double(series.count) / Double(maxPoints)).rounded(.up)))
        let power = filled(series.power)
        let heartRate = filled(series.heartRate)
        return stride(from: 0, to: series.count, by: size).compactMap { start -> TracePoint? in
            let range = start..<min(start + size, series.count)
            let point = TracePoint(
                second: (range.lowerBound + range.upperBound - 1) / 2,
                kilometers: series.distance[range].last { $0 != nil }.flatMap { $0 }.map { Double($0) / 10_000 },
                power: RideAnalysis.mean(power[range].compactMap { $0 }),
                heartRate: RideAnalysis.mean(heartRate[range].compactMap { $0 }),
                cadence: RideAnalysis.mean(series.cadence[range].compactMap { $0 }),
                speed: RideAnalysis.mean(series.speed[range].compactMap { $0 }).map { $0 * 3.6 / 1_000 },
                altitude: RideAnalysis.mean(series.altitude[range].compactMap { $0 }).map { $0 / 10 }
            )
            let isEmpty = point.power == nil && point.heartRate == nil && point.cadence == nil
                && point.speed == nil && point.altitude == nil
            return isEmpty ? nil : point
        }
    }

    /// The point nearest to `value` on `axis` (minutes or kilometers); nil when no point has a
    /// position there.
    public static func nearest(_ value: Double, on axis: Axis, in points: [TracePoint]) -> TracePoint? {
        points.min { first, second in
            abs((first.position(on: axis) ?? .infinity) - value) < abs((second.position(on: axis) ?? .infinity) - value)
        }.flatMap { $0.position(on: axis) == nil ? nil : $0 }
    }

    // MARK: - Map

    /// One position of the line on the map.
    nonisolated public struct RoutePoint: Equatable, Sendable {
        public var second: Int
        public var latitude: Double
        public var longitude: Double

        public init(second: Int, latitude: Double, longitude: Double) {
            self.second = second
            self.latitude = latitude
            self.longitude = longitude
        }
    }

    /// The positions of the ride in order, thinned to at most `maxPoints` evenly spaced ones;
    /// the last position always stays, so the line ends where the ride did. Empty without a
    /// route.
    public static func route(_ series: ActivitySeries, maxPoints: Int = maxRoutePoints) -> [RoutePoint] {
        let all = (0..<series.count).compactMap { second -> RoutePoint? in
            series.coordinate(at: second).map {
                RoutePoint(second: second, latitude: $0.latitude, longitude: $0.longitude)
            }
        }
        guard maxPoints > 1, all.count > maxPoints else { return all }
        let step = Int((Double(all.count - 1) / Double(maxPoints - 1)).rounded(.up))
        var thinned = stride(from: 0, to: all.count, by: step).map { all[$0] }
        if let last = all.last, thinned.last != last { thinned.append(last) }
        return thinned
    }

    /// The position nearest in time to `second`; nil for an empty route. `route` ascending by
    /// second.
    public static func position(at second: Int, in route: [RoutePoint]) -> RoutePoint? {
        guard !route.isEmpty else { return nil }
        var low = 0
        var high = route.count - 1
        while low < high {
            let middle = (low + high) / 2
            if route[middle].second < second { low = middle + 1 } else { high = middle }
        }
        guard low > 0 else { return route[low] }
        let before = route[low - 1]
        let after = route[low]
        return second - before.second <= after.second - second ? before : after
    }
}

extension ExternalActivity {
    /// The summary the file brought along, for `ActivityAnalysis`.
    public var figures: ActivityAnalysis.Figures {
        ActivityAnalysis.Figures(
            elapsedSeconds: elapsedSeconds, movingSeconds: movingSeconds, distanceMeters: distanceMeters,
            ascentMeters: ascentMeters, averagePower: averagePower, maxPower: maxPower,
            averageHeartRate: averageHeartRate, maxHeartRate: maxHeartRate, averageCadence: averageCadence
        )
    }
}
