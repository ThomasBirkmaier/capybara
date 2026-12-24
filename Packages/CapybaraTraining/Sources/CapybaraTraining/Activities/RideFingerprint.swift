import Foundation

/// The figures of one ride that only depend on its per-second recording, worked out once and kept
/// with the ride (performance review H3): normalized power, work, the bests, the best 20-minute
/// heart rate, how many seconds were ridden at each wattage and each heart rate, and where the
/// route went. With it no list, tab, export or comparison has to decode a recording again; only
/// the activity page itself still opens the one ride it shows.
///
/// - **Same rules as the activity page.** An imported ride's power and heart rate are first filled
///   over short gaps (`ActivityAnalysis.filled`), as `ActivityAnalysis.summarize` does; a ride
///   trained in Capybara uses its recording as it is, as `RideAnalysis` does.
/// - **Time in zones for any profile.** The histograms keep the seconds per whole watt and per
///   beat, so the zones of any FTP, LTHR or maximum heart rate (also one entered later for an old
///   ride, issue #631) come out exactly as from the series (`zoneSeconds`).
/// - **Steady segments.** The stretches at an even power with the heart rate they settled at
///   (issue #712), which the running FTP estimate reads.
/// - **Power curve.** The best mean power from 15 s to 60 min (issue #726), which the Progress
///   tab's radar reads.
/// - **Versioned.** `version` names the rules it was made with; a change of the rules counts
///   `currentVersion` up, and stored fingerprints of an older version are made again. One that only
///   lacks what a later version added (`oldestReadableVersion`) is still read until then, so an
///   app update doesn't send every list back to decoding the recordings.
nonisolated public struct RideFingerprint: Codable, Equatable, Sendable {
    /// Counts up whenever what goes into a fingerprint changes.
    public static let currentVersion = 3
    /// Version 1 has everything but `steady` and `curve`, version 2 everything but `curve`.
    public static let oldestReadableVersion = 1

    public var version: Int = RideFingerprint.currentVersion
    public var normalizedPower: Double?
    /// The work from the seconds with power, kJ; nil without power.
    public var kilojoules: Double?
    /// Best mean power over 5 s, 1 min, 5 min and 20 min.
    public var fiveSeconds: Int?
    public var oneMinute: Int?
    public var fiveMinutes: Int?
    public var twentyMinutes: Int?
    /// The highest heart rate held for `RideBests.heartRateHold` seconds.
    public var maxHeartRate: Int?
    /// The highest mean heart rate over 20 minutes (issue #631); a second without heart rate
    /// counts as 0 bpm, so a strap that drops out never makes it higher.
    public var twentyMinuteHeartRate: Int?
    /// Seconds per wattage, of the seconds with power.
    public var power: Histogram = Histogram()
    /// Seconds per heart rate, of the seconds with heart rate.
    public var heartRate: Histogram = Histogram()
    /// Whether any second has a position (`ActivitySeries.hasRoute`).
    public var hasRoute = false
    /// Where the route starts and is at half its distance; nil without a route on the map or
    /// without a distance to measure it with.
    public var route: Route?
    /// The file's distance, else the series' last one, m; what the route key is measured with.
    public var distanceMeters: Double?
    /// Whether two-sided pedals measured the left/right balance.
    public var hasBalance = false
    /// Issue #712, since version 2: `SteadySegments.find` of the power and heart rate; nil in a
    /// fingerprint made before.
    public var steady: [SteadySegment]?
    /// Issue #726, since version 3: `PowerCurve.curve` of the power, the best mean power over
    /// each of `PowerCurve.durations`; empty without power, nil in a fingerprint made before.
    public var curve: [Int?]?

    public init() {}

    /// Seconds per value: `values` ascending, `seconds[i]` the seconds at `values[i]`.
    nonisolated public struct Histogram: Codable, Equatable, Sendable {
        public var values: [Int] = []
        public var seconds: [Int] = []

        public init() {}

        public init(_ series: [Int?]) {
            var counts: [Int: Int] = [:]
            for value in series {
                guard let value else { continue }
                counts[value, default: 0] += 1
            }
            let sorted = counts.sorted { $0.key < $1.key }
            values = sorted.map(\.key)
            seconds = sorted.map(\.value)
        }

        /// The seconds with a value.
        public var totalSeconds: Int { seconds.reduce(0, +) }

        public var isEmpty: Bool { values.isEmpty }

        /// The seconds in each of `zones`, exactly as `RideAnalysis.zoneSeconds` counts them from
        /// the series: each value in the highest zone whose lower bound it reaches.
        public func zoneSeconds(zones: [TrainingZones.Zone]) -> [Int] {
            guard !zones.isEmpty else { return [] }
            var result = Array(repeating: 0, count: zones.count)
            for (value, count) in zip(values, seconds) {
                if let zone = zones.last(where: { Double(value) >= $0.lower }) {
                    result[zone.number - 1] += count
                }
            }
            return result
        }
    }

    /// `ActivityComparisons.RouteKey`, in a form that can be stored.
    nonisolated public struct Route: Codable, Equatable, Sendable {
        public var startLatitude: Double
        public var startLongitude: Double
        public var halfwayLatitude: Double
        public var halfwayLongitude: Double

        public init(_ key: ActivityComparisons.RouteKey) {
            startLatitude = key.start.latitude
            startLongitude = key.start.longitude
            halfwayLatitude = key.halfway.latitude
            halfwayLongitude = key.halfway.longitude
        }

        public func key(distanceMeters: Double) -> ActivityComparisons.RouteKey {
            ActivityComparisons.RouteKey(
                start: .init(latitude: startLatitude, longitude: startLongitude),
                halfway: .init(latitude: halfwayLatitude, longitude: halfwayLongitude),
                distanceMeters: distanceMeters
            )
        }
    }

    // MARK: - Making one

    /// The fingerprint of an imported ride's series; `distanceMeters` is the file's distance
    /// when it has one (else the series' last distance).
    public init(series: ActivitySeries, distanceMeters: Double?) {
        self.init(
            power: ActivityAnalysis.filled(series.power), heartRate: ActivityAnalysis.filled(series.heartRate),
            hasBalance: series.hasBalance
        )
        let distance = distanceMeters ?? ActivityAnalysis.lastDistance(series)
        self.distanceMeters = distance
        hasRoute = series.hasRoute
        route = ActivityComparisons.routeKey(series, distanceMeters: distance).map(Route.init)
    }

    /// The fingerprint of a recording made in Capybara (on the trainer, so without a route).
    public init(samples: RideSamples) {
        self.init(
            power: samples.power, heartRate: samples.heartRate,
            hasBalance: samples.balance.contains { $0 != nil }
        )
    }

    /// From 1 Hz power and heart rate as they are to be measured.
    public init(power: [Int?], heartRate: [Int?], hasBalance: Bool = false) {
        let watts = power.compactMap { $0 }
        if !watts.isEmpty {
            normalizedPower = RideMetrics.normalizedPower(watts)
            kilojoules = Double(watts.reduce(0, +)) / 1_000
        }
        let bests = RideBests.bests(power: power, heartRate: heartRate)
        fiveSeconds = bests.fiveSeconds
        oneMinute = bests.oneMinute
        fiveMinutes = bests.fiveMinutes
        twentyMinutes = bests.twentyMinutes
        maxHeartRate = bests.maxHeartRate
        if heartRate.contains(where: { $0 != nil }) {
            twentyMinuteHeartRate = RideBests.bestMean(heartRate.map { $0 ?? 0 }, window: 1_200)
        }
        self.power = Histogram(power)
        self.heartRate = Histogram(heartRate)
        self.hasBalance = hasBalance
        steady = SteadySegments.find(power: power, heartRate: heartRate)
        curve = PowerCurve.curve(power: power)
    }

    // MARK: - Reading

    public var bests: RideBests.Bests {
        RideBests.Bests(
            fiveSeconds: fiveSeconds, oneMinute: oneMinute, fiveMinutes: fiveMinutes,
            twentyMinutes: twentyMinutes, maxHeartRate: maxHeartRate
        )
    }

    public var routeKey: ActivityComparisons.RouteKey? {
        guard let route, let distanceMeters else { return nil }
        return route.key(distanceMeters: distanceMeters)
    }

    /// Whether it was made with today's rules.
    public var isCurrent: Bool { version == Self.currentVersion }

    /// Whether a stored blob was made with today's rules, mostly without decoding it (code review
    /// E5: the check at launch and on every return to the app decoded every imported ride).
    /// `encoded()` sorts the keys and `version` is the last of them, so a current blob ends in
    /// `"version":3}`; anything else is decoded to be sure.
    public static func isCurrent(data: Data) -> Bool {
        if data.count > currentMarker.count, data.suffix(currentMarker.count).elementsEqual(currentMarker) {
            return true
        }
        return RideFingerprint(data: data)?.isCurrent == true
    }

    private static let currentMarker = Data("\"version\":\(currentVersion)}".utf8)

    // MARK: - Storing

    /// The stored fingerprint of an imported ride's encoded series, worked out off the main actor
    /// by `RideFingerprints`. A blob that doesn't decode gets an empty fingerprint, so it isn't
    /// tried again at every launch (its figures are empty either way).
    public static func make(seriesData: Data, distanceMeters: Double?) -> Data? {
        guard let series = ActivitySeries(data: seriesData) else { return RideFingerprint().encoded() }
        return RideFingerprint(series: series, distanceMeters: distanceMeters).encoded()
    }

    public func encoded() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(self)
    }

    /// nil for a blob that doesn't decode or was made with rules too old or too new to read.
    public init?(data: Data) {
        guard let decoded = try? JSONDecoder().decode(Self.self, from: data),
              (Self.oldestReadableVersion...Self.currentVersion).contains(decoded.version) else { return nil }
        self = decoded
    }
}
