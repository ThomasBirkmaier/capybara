import Foundation

/// How an imported ride stands against the athlete's other rides (issue #593): whether one of
/// its bests is the best so far or the best for a while, and which earlier rides took the same
/// route.
///
/// - **Inputs.** Every ride in the Ride tab's lists (`RideEntry`): imported ones with their
///   series, ridden ones in Capybara with their trainer recording. Gathering them reads the
///   stored blobs on the main actor; `evaluate` decodes and measures one ride and runs anywhere,
///   so the app can do the whole list off the main thread.
/// - **Same route.** Two rides with a route take the same one when they start within
///   `sameStartMeters`, their distances differ by at most `distanceTolerance`, they go the same
///   way round, and their whole tracks lie on each other (issue #861, `ActivityComparisons+Track`):
///   of each ride's track at most `maxOffShare`, and never more than `maxOffStretchMeters` in one
///   piece, lies farther than `corridorMeters` from the other's. A short detour stays the same
///   route; another road for a stretch, or a loop the other way round, does not.
/// - **Best notes.** Per window (5 s to 20 min): "best so far" when no earlier ride with that
///   window reached it, "best since <date>" when the last earlier ride that did lies at least
///   `bestSinceDays` back. Only earlier rides count, so the note says what it said that day.
nonisolated public enum ActivityComparisons {

    public static let sameStartMeters = 300.0
    public static let distanceTolerance = 0.1
    public static let halfwayMinimumMeters = 500.0
    public static let halfwayShare = 0.05
    public static let bestSinceDays = 60

    nonisolated public struct Coordinate: Equatable, Sendable {
        public var latitude: Double
        public var longitude: Double

        public init(latitude: Double, longitude: Double) {
            self.latitude = latitude
            self.longitude = longitude
        }
    }

    /// What identifies a route: where it starts, where it is at half its distance, how long it
    /// is, and (issue #861) its track, a position every `trackStepMeters` along it.
    nonisolated public struct RouteKey: Equatable, Sendable {
        public var start: Coordinate
        public var halfway: Coordinate
        public var distanceMeters: Double
        /// Empty in a key kept in a `RideFingerprint`, which compares with nothing.
        public var track: [Coordinate]

        public init(start: Coordinate, halfway: Coordinate, distanceMeters: Double, track: [Coordinate] = []) {
            self.start = start
            self.halfway = halfway
            self.distanceMeters = distanceMeters
            self.track = track
        }
    }

    /// The stored recording of an `Input`, still encoded.
    nonisolated public enum Recording: Sendable {
        /// An imported ride's `ActivitySeries` blob.
        case activity(Data)
        /// A Capybara ride's `RideSamples` blob.
        case trainer(Data)
        case none
    }

    /// One ride as gathered from the store, before decoding.
    nonisolated public struct Input: Sendable {
        public var id: UUID
        public var date: Date
        public var movingSeconds: Double?
        public var distanceMeters: Double?
        public var averagePower: Double?
        public var recording: Recording

        public init(
            id: UUID, date: Date, movingSeconds: Double? = nil, distanceMeters: Double? = nil,
            averagePower: Double? = nil, recording: Recording = .none
        ) {
            self.id = id
            self.date = date
            self.movingSeconds = movingSeconds
            self.distanceMeters = distanceMeters
            self.averagePower = averagePower
            self.recording = recording
        }
    }

    /// One ride, measured.
    nonisolated public struct Ride: Equatable, Sendable {
        public var id: UUID
        public var date: Date
        public var movingSeconds: Double?
        public var distanceMeters: Double?
        public var averagePower: Double?
        public var bests: RideBests.Bests
        /// nil without a route on the map.
        public var route: RouteKey?

        public init(
            id: UUID, date: Date, movingSeconds: Double? = nil, distanceMeters: Double? = nil,
            averagePower: Double? = nil, bests: RideBests.Bests = RideBests.Bests(), route: RouteKey? = nil
        ) {
            self.id = id
            self.date = date
            self.movingSeconds = movingSeconds
            self.distanceMeters = distanceMeters
            self.averagePower = averagePower
            self.bests = bests
            self.route = route
        }
    }

    // MARK: - Gathering

    /// The rides of `entries` with their stored recordings.
    @MainActor
    public static func inputs(_ entries: [RideEntry]) -> [Input] {
        entries.map { entry in
            switch entry {
            case .imported(let activity):
                let elapsed = activity.elapsedSeconds > 0 ? activity.elapsedSeconds : nil
                return Input(
                    id: activity.id, date: activity.startDate,
                    movingSeconds: activity.movingSeconds ?? elapsed,
                    distanceMeters: activity.distanceMeters,
                    averagePower: activity.averagePower.map(Double.init),
                    recording: activity.seriesData.map(Recording.activity) ?? .none
                )
            case .trained(let day):
                let result = day.rideResult
                return Input(
                    id: day.id, date: RideHistory.riddenAt(day),
                    movingSeconds: result?.durationSeconds, distanceMeters: nil, averagePower: result?.avgPower,
                    recording: day.rideSamplesData.map(Recording.trainer) ?? .none
                )
            }
        }
    }

    /// Decodes and measures one ride.
    public static func evaluate(_ input: Input) -> Ride {
        var ride = Ride(
            id: input.id, date: input.date, movingSeconds: input.movingSeconds,
            distanceMeters: input.distanceMeters, averagePower: input.averagePower
        )
        switch input.recording {
        case .activity(let data):
            guard let series = ActivitySeries(data: data) else { break }
            ride.bests = ActivityAnalysis.bests(series)
            let distance = input.distanceMeters ?? ActivityAnalysis.lastDistance(series)
            ride.distanceMeters = distance
            ride.route = routeKey(series, distanceMeters: distance)
        case .trainer(let data):
            guard let samples = RideSamples(data: data) else { break }
            ride.bests = RideBests.bests(samples)
        case .none:
            break
        }
        return ride
    }

    // MARK: - Same route

    /// The route of `series`: its first position, the position where it reaches half of
    /// `distanceMeters` (else the middle position), and the distance. nil without a route or
    /// a distance.
    public static func routeKey(_ series: ActivitySeries, distanceMeters: Double?) -> RouteKey? {
        // Issue #891: an absurd stored distance (from a file read before the limits) has no route.
        guard let distanceMeters, distanceMeters > 0, distanceMeters <= Plausible.maxDistanceMeters else {
            return nil
        }
        let positioned = (0..<series.count).filter { series.coordinate(at: $0) != nil }
        guard let first = positioned.first, let start = series.coordinate(at: first) else { return nil }
        let halfDecimeters = Int(clampingRounded: distanceMeters * 10 / 2)
        let halfwaySecond = positioned.first { second in
            series.distance.indices.contains(second) && (series.distance[second] ?? Int.min) >= halfDecimeters
        } ?? positioned[positioned.count / 2]
        guard let halfway = series.coordinate(at: halfwaySecond) else { return nil }
        return RouteKey(
            start: Coordinate(latitude: start.latitude, longitude: start.longitude),
            halfway: Coordinate(latitude: halfway.latitude, longitude: halfway.longitude),
            distanceMeters: distanceMeters,
            track: track(series)
        )
    }

    /// Meters between two positions on the earth's surface (haversine).
    public static func meters(_ first: Coordinate, _ second: Coordinate) -> Double {
        let radius = 6_371_000.0
        let lat1 = first.latitude * .pi / 180
        let lat2 = second.latitude * .pi / 180
        let dLat = lat2 - lat1
        let dLon = (second.longitude - first.longitude) * .pi / 180
        let chord = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * radius * atan2(sqrt(chord), sqrt(max(0, 1 - chord)))
    }

    /// Whether two routes are the same: the same start, a similar distance, the same way round,
    /// and tracks that lie on each other (issue #861). A key without a track is the same as none.
    public static func isSameRoute(_ first: RouteKey, _ second: RouteKey) -> Bool {
        let longer = max(first.distanceMeters, second.distanceMeters)
        guard longer > 0, abs(first.distanceMeters - second.distanceMeters) <= longer * distanceTolerance else {
            return false
        }
        guard meters(first.start, second.start) <= sameStartMeters else { return false }
        guard first.track.count > 1, second.track.count > 1 else { return false }
        // The same way round: a quarter and three quarters along, both rides are in the same place.
        let tolerance = max(halfwayMinimumMeters, halfwayShare * longer)
        for share in [0.25, 0.75] {
            let apart = meters(point(first.track, at: share), point(second.track, at: share))
            guard apart <= tolerance else { return false }
        }
        return liesOn(first.track, second.track) && liesOn(second.track, first.track)
    }

    /// The other rides of `rides` on the same route as `ride`, newest first; empty when `ride`
    /// has no route.
    public static func sameRoute(as ride: Ride, among rides: [Ride]) -> [Ride] {
        guard let route = ride.route else { return [] }
        return rides
            .filter { other in other.id != ride.id && other.route.map { isSameRoute(route, $0) } == true }
            .sorted { $0.date > $1.date }
    }

    // MARK: - Best notes

    nonisolated public enum BestNote: Equatable, Sendable {
        /// No earlier ride reached it.
        case bestSoFar
        /// The best since the ride on that day, which was at least as good.
        case bestSince(Date)
    }

    /// The notes per window (`RideBests.windows`) for `bests` of a ride at `riddenAt`, against
    /// the rides before it in `rides` (later ones and the ride itself are ignored). A window
    /// no earlier ride has gets no note.
    public static func bestNotes(_ bests: RideBests.Bests, riddenAt: Date, rides: [Ride]) -> [Int: BestNote] {
        let earlier = rides.filter { $0.date < riddenAt }
        var notes: [Int: BestNote] = [:]
        for window in RideBests.windows {
            guard let value = bests.power(window: window) else { continue }
            let efforts = earlier.compactMap { ride in ride.bests.power(window: window).map { (ride.date, $0) } }
            guard !efforts.isEmpty else { continue }
            guard let lastAsGood = efforts.filter({ $0.1 >= value }).map(\.0).max() else {
                notes[window] = .bestSoFar
                continue
            }
            if riddenAt.timeIntervalSince(lastAsGood) >= Double(bestSinceDays) * 86_400 {
                notes[window] = .bestSince(lastAsGood)
            }
        }
        return notes
    }
}
