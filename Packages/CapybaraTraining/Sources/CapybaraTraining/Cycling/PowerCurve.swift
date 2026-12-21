import Foundation

/// Issue #726: the best power per duration, from 15 s to 60 min, of a week, month or year
/// against all time, for the Progress tab's "Power curve" radar and its curve (issue #987: both on the
/// bike page).
///
/// - **Per ride.** The best mean power over each of `durations`, by the rules of `RideBests`: a
///   second without power counts as 0 W, so a gap never makes an effort look better; a ride
///   shorter than a duration has no value for it. An imported ride's power is first filled over
///   short gaps (`ActivityAnalysis.filled`), as on its activity page; a ride trained in Capybara
///   uses its recording as it is.
/// - **Per period.** The highest of each duration over the rides in it, with the day it was
///   ridden (`Envelope`). The periods are those of "Training time" (`TrainingTime.period`), so
///   both cards page alike.
/// - **On the radar.** Period and all time share one scale in watts that is compressed outwards
///   (square root, `radarRadius`): linear, a sprint of 900 W shrinks every duration from two
///   minutes on to a dot in the middle.
nonisolated public enum PowerCurve {

    /// The durations in seconds, the radar's spokes clockwise from the top.
    public static let durations = [15, 30, 60, 120, 180, 300, 600, 900, 1_200, 1_800, 2_700, 3_600]

    /// The three areas on the radar's rim, as ranges of `durations`' indices.
    public enum Area: CaseIterable, Sendable {
        case sprint, vo2max, endurance

        public var spokes: ClosedRange<Int> {
            switch self {
            case .sprint: 0...2
            case .vo2max: 3...6
            case .endurance: 7...11
            }
        }
    }

    /// The best mean power over each of `durations`; nil where the ride is shorter or never above
    /// 0 W. Empty when `power` holds no value at all.
    public static func curve(power: [Int?]) -> [Int?] {
        guard power.contains(where: { $0 != nil }) else { return [] }
        let watts = power.map { $0 ?? 0 }
        return durations.map { RideBests.bestMean(watts, window: $0) }
    }

    /// One ride's curve and when it was ridden.
    public struct RideCurve: Equatable, Sendable {
        public var date: Date
        /// One value per `durations`, nil where the ride has none.
        public var watts: [Int?]

        public init(date: Date, watts: [Int?]) {
            self.date = date
            self.watts = watts
        }
    }

    /// The best of each duration over some rides.
    public struct Envelope: Equatable, Sendable {
        /// One value per `durations`, nil where no ride has one.
        public var watts: [Int?]
        /// When each was ridden.
        public var dates: [Date?]
        /// The rides with a curve.
        public var rides: Int

        public init(watts: [Int?], dates: [Date?], rides: Int) {
            self.watts = watts
            self.dates = dates
            self.rides = rides
        }

        public static let empty = Envelope(
            watts: Array(repeating: nil, count: durations.count),
            dates: Array(repeating: nil, count: durations.count), rides: 0
        )

        public var isEmpty: Bool { watts.allSatisfy { $0 == nil } }

        /// Each duration as a share of `best`'s; nil where either has none.
        public func shares(of best: Envelope) -> [Double?] {
            zip(watts, best.watts).map { value, best in
                guard let value, let best, best > 0 else { return nil }
                return Double(value) / Double(best)
            }
        }
    }

    /// The best of each duration over `rides` inside `interval` (all of them for nil). An equal
    /// value later on keeps the first day it was ridden.
    public static func envelope(_ rides: [RideCurve], in interval: DateInterval? = nil) -> Envelope {
        var result = Envelope.empty
        for ride in rides.sorted(by: { $0.date < $1.date }) {
            if let interval, ride.date < interval.start || ride.date >= interval.end { continue }
            guard ride.watts.contains(where: { $0 != nil }) else { continue }
            result.rides += 1
            for (index, value) in ride.watts.enumerated() where index < durations.count {
                guard let value, value > (result.watts[index] ?? 0) else { continue }
                result.watts[index] = value
                result.dates[index] = ride.date
            }
        }
        return result
    }

    /// One period on screen.
    public struct Overview: Equatable, Sendable {
        public var scale: TrainingTime.Scale
        public var interval: DateInterval
        public var period: Envelope
        /// The period before, whole (the curve's dashed line).
        public var previous: Envelope
        public var previousInterval: DateInterval
        public var allTime: Envelope
        public var canGoBack: Bool
        public var canGoForward: Bool
        /// The lowest and highest watts any period of this scale shows, the same on every page
        /// (issue #871); nil without a ride. See `axisWatts(_:scale:calendar:)`.
        public var axisWatts: ClosedRange<Int>?

        /// What the curve shows under the finger at duration `index` (issue #987): the period's
        /// watts and their share of the best, the best of all time with its first day, and the
        /// period before's watts. Each is nil where it has no value.
        public func reading(at index: Int) -> Reading {
            let safe = min(max(index, 0), durations.count - 1)
            func value<T>(_ values: [T?]) -> T? { values.indices.contains(safe) ? values[safe] : nil }
            let periodWatts = value(period.watts)
            let best = value(allTime.watts)
            var share: Double?
            if let periodWatts, let best, best > 0 { share = Double(periodWatts) / Double(best) }
            return Reading(
                index: safe, periodWatts: periodWatts, share: share, bestWatts: best,
                bestDate: value(allTime.dates), previousWatts: value(previous.watts)
            )
        }
    }

    /// One duration of an `Overview`, read off the curve.
    public struct Reading: Equatable, Sendable {
        /// The index into `durations`.
        public var index: Int
        public var periodWatts: Int?
        /// `periodWatts` as a share of `bestWatts`.
        public var share: Double?
        public var bestWatts: Int?
        /// The first day `bestWatts` was ridden.
        public var bestDate: Date?
        public var previousWatts: Int?
    }

    /// The period of `scale` holding `anchor`, against all of `rides` up to `now`.
    public static func overview(
        rides: [RideCurve], scale: TrainingTime.Scale, anchor: Date, now: Date = Date(),
        calendar: Calendar = TrainingLoad.weekCalendar
    ) -> Overview {
        let past = rides.filter { $0.date <= now && $0.watts.contains { $0 != nil } }
        let interval = TrainingTime.period(scale, containing: anchor, calendar: calendar)
        let before = TrainingTime.period(
            scale, containing: TrainingTime.step(scale, from: anchor, by: -1, calendar: calendar), calendar: calendar
        )
        let earliest = past.map(\.date).min()
        return Overview(
            scale: scale, interval: interval,
            period: envelope(past, in: interval),
            previous: envelope(past, in: before), previousInterval: before,
            allTime: envelope(past),
            canGoBack: earliest.map { $0 < interval.start } ?? false,
            canGoForward: interval.end <= now,
            axisWatts: axisWatts(past, scale: scale, calendar: calendar)
        )
    }

    /// The watts the curve's axis spans for every period of `scale` (issue #871): from the
    /// lowest value of any period's curve to the highest of all time. One range for all periods,
    /// so paging never moves the axis; any shown curve, the dashed one before included, fits.
    /// nil without a ride with power.
    public static func axisWatts(
        _ rides: [RideCurve], scale: TrainingTime.Scale, calendar: Calendar = TrainingLoad.weekCalendar
    ) -> ClosedRange<Int>? {
        var periods: [Date: [RideCurve]] = [:]
        for ride in rides where ride.watts.contains(where: { $0 != nil }) {
            let start = TrainingTime.period(scale, containing: ride.date, calendar: calendar).start
            periods[start, default: []].append(ride)
        }
        let lows = periods.values.compactMap { envelope($0).watts.compactMap { $0 }.min() }
        guard let low = lows.min(), let high = envelope(rides).watts.compactMap({ $0 }).max() else { return nil }
        return low...max(high, low)
    }

    /// The curve's y-axis for `axisWatts`: 15 % below the lowest value, but not below 10 W,
    /// to 8 % above the highest, and always at least 1 W tall. 100–1,000 W without a ride. Issue
    /// #893: with every best below 10 W the floor of 10 W once lay above the top and the page
    /// stopped the app.
    public static func axisDomain(_ axisWatts: ClosedRange<Int>?) -> ClosedRange<Double> {
        let low = Double(axisWatts?.lowerBound ?? 100)
        let high = Double(axisWatts?.upperBound ?? 1_000)
        let lower = max(10, low * 0.85)
        return lower...max(high * 1.08, lower + 1)
    }

    /// The anchor `count` periods of `scale` away from `anchor` (today for nil); nil again once
    /// that period holds `now`, so a page left open follows today.
    public static func anchor(
        _ scale: TrainingTime.Scale, from anchor: Date?, by count: Int, now: Date = Date(),
        calendar: Calendar = TrainingLoad.weekCalendar
    ) -> Date? {
        let next = TrainingTime.step(scale, from: anchor ?? now, by: count, calendar: calendar)
        return TrainingTime.period(scale, containing: next, calendar: calendar).contains(now) ? nil : next
    }

    /// The index of the duration nearest `seconds` on a logarithmic axis.
    public static func nearestIndex(seconds: Double) -> Int {
        let target = log(max(seconds, 1))
        let distances = durations.map { abs(log(Double($0)) - target) }
        return distances.indices.min { distances[$0] < distances[$1] } ?? 0
    }

    /// A value's distance from the radar's centre, 0...1 of the radius: the square root of its
    /// share of `scaleMax`, clamped.
    public static func radarRadius(watts: Int, scaleMax: Int) -> Double {
        guard scaleMax > 0, watts > 0 else { return 0 }
        return min(1, (Double(watts) / Double(scaleMax)).squareRoot())
    }

    /// The radar's outer ring: the highest value of all time, rounded up to 50 W.
    public static func radarScaleMax(_ allTime: Envelope) -> Int {
        let highest = allTime.watts.compactMap { $0 }.max() ?? 0
        return max(50, Int((Double(highest) / 50).rounded(.up)) * 50)
    }
}

// MARK: - From the models

/// Reads every ride's curve. Main-actor, since it reads `@Model` objects.
@MainActor public extension PowerCurve {

    /// The curves of `blocks`' ridden days and of the imported rides among `activities`. An
    /// imported ride reads its stored fingerprint; until `RideFingerprints` has made one with the
    /// curve (version 3), its series is decoded once per app run instead.
    static func rideCurves(blocks: [TrainingBlock], activities: [ExternalActivity]) -> [RideCurve] {
        let trained = blocks.flatMap(\.allDays)
            .filter { $0.isCycling && $0.status == .completed && $0.rideResult != nil }
            .compactMap { day -> RideCurve? in
                let watts = RideCurveCache.curve(of: day)
                return watts.isEmpty ? nil : RideCurve(date: RideHistory.riddenAt(day), watts: watts)
            }
        let imported = activities.filter(\.sport.isCycling).compactMap { activity -> RideCurve? in
            let watts = RideCurveCache.curve(of: activity)
            return watts.isEmpty ? nil : RideCurve(date: activity.startDate, watts: watts)
        }
        return trained + imported
    }
}

/// A ride's curve, kept for the app's run like `RideFigureCache`: an imported ride's from its
/// stored fingerprint (or its series while it has none), a ridden day's by its result's start,
/// end and duration, since a reopened ride can be recorded again.
@MainActor enum RideCurveCache {
    private struct DayKey: Hashable {
        var id: UUID
        var startedAt: Date?
        var finishedAt: Date?
        var seconds: Double?
    }

    private static var activities: [UUID: [Int?]] = [:]
    private static var days: [DayKey: [Int?]] = [:]

    static func curve(of activity: ExternalActivity) -> [Int?] {
        if let curve = activity.fingerprint?.curve {
            return curve
        }
        // No fingerprint yet, or one made before version 3: from the series until it's made again.
        if let cached = activities[activity.id] { return cached }
        // Decoded here and dropped, not through `activity.series`, which would keep every
        // activity's series in memory.
        let result = activity.seriesData.flatMap(ActivitySeries.init(data:))
            .map { PowerCurve.curve(power: ActivityAnalysis.filled($0.power)) } ?? []
        activities[activity.id] = result
        return result
    }

    static func curve(of day: TrainingDay) -> [Int?] {
        let result = day.rideResult
        let key = DayKey(
            id: day.id, startedAt: result?.startedAt, finishedAt: result?.finishedAt, seconds: result?.durationSeconds
        )
        if let cached = days[key] { return cached }
        let computed = day.rideSamples.map { PowerCurve.curve(power: $0.power) } ?? []
        days[key] = computed
        return computed
    }
}
