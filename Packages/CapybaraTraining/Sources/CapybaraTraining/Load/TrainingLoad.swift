import Foundation

/// One training load for strength and the bike (issue #594): every session gets a number on the
/// same scale, and the daily sum feeds a fitness, fatigue and form curve. Only computed, never
/// stored; `TrainingLoad+Sources.swift` reads the sessions from the models.
///
/// The scale: one hour at threshold counts 100, and so does an hour of strength at RPE 10.
///
/// - **Ride with power:** hours × (NP ÷ FTP)² × 100, with the FTP the ride was ridden with.
/// - **Ride without power, with heart rate:** the same with heart rate: hours × (Ø HR ÷ threshold
///   HR)² × 100, the threshold heart rate being the LTHR when entered (issue #631), else
///   `thresholdHeartRateShare` of the maximum. FTP, LTHR and maximum are the ones of the ride's
///   day (`PowerProfileTimeline`).
/// - **Everything else (strength, rides without power and heart rate):** session RPE × minutes ÷
///   `minutesPerLoadPoint`. A strength session's RPE is the mean RPE of its rated working sets.
///
/// Fitness is the exponentially weighted mean of the daily load over `fitnessDays`, fatigue over
/// `fatigueDays`, form the difference (fitness − fatigue). Both start at the mean daily load of
/// the first `fitnessDays` days (days not reached yet counting 0) rather than at 0, so the first
/// weeks of data don't read as fresh form the athlete never had. The constants are documented
/// in `docs/interchange/export-v2.md` and can be changed here.
///
/// Assumptions worth knowing: the heart-rate load has no resting heart rate, so an easy ride
/// without a power meter counts higher than the same ride with one; and every day is keyed by
/// its start in the calendar's time zone.
nonisolated public enum TrainingLoad {

    // MARK: - Constants

    public static let fitnessDays = 42
    public static let fatigueDays = 7
    /// RPE × minutes ÷ 6: 60 minutes at RPE 10 = 100, like an hour at threshold.
    public static let minutesPerLoadPoint = 6.0
    /// The threshold heart rate as a share of the maximum heart rate.
    public static let thresholdHeartRateShare = 0.9
    /// A ride's maximum heart rate below this isn't trusted as the athlete's maximum.
    public static let minimumMaxHeartRate = 150
    /// RPE assumed for a strength session without a single rated set.
    public static let defaultStrengthRPE = 7.0
    /// RPE assumed for a ride with neither power, heart rate nor RPE.
    public static let defaultRideRPE = 5.0
    /// Minutes per performed set for a strength session without stopwatch time.
    public static let fallbackSecondsPerSet = 180.0
    /// A stopwatch time under this per performed set isn't the session's time: the sets were
    /// entered afterwards, so the session counts `fallbackSecondsPerSet` per set instead.
    public static let minimumStopwatchSecondsPerSet = 30.0
    /// A strength session's time is capped here: a stopwatch left running isn't training.
    public static let maxStrengthSeconds = 4.0 * 3_600
    /// Intensity (NP ÷ FTP or HR ÷ threshold HR) is capped here, so a wrong FTP can't explode a ride.
    public static let maxIntensity = 1.5

    // MARK: - Sessions

    public enum Kind: String, Codable, CaseIterable, Sendable {
        case strength
        case ride
    }

    /// How a session's load was worked out.
    public enum Method: String, Codable, CaseIterable, Sendable {
        case power
        case heartRate
        case sessionRPE
    }

    /// One session with its load.
    public struct Session: Equatable, Sendable, Identifiable {
        /// The `TrainingDay` or `ExternalActivity` it comes from.
        public var id: UUID
        public var date: Date
        public var kind: Kind
        public var method: Method
        /// Counted time in seconds.
        public var seconds: Double
        public var load: Double
        /// True for an activity imported from a file (issue #592).
        public var imported: Bool
        /// A strength session's strain (`Strain`) over its performed sets, as a cross-check.
        public var strain: Double?

        public init(
            id: UUID, date: Date, kind: Kind, method: Method, seconds: Double, load: Double,
            imported: Bool = false, strain: Double? = nil
        ) {
            self.id = id
            self.date = date
            self.kind = kind
            self.method = method
            self.seconds = seconds
            self.load = load
            self.imported = imported
            self.strain = strain
        }
    }

    /// hours × (NP ÷ FTP)² × 100; nil without both values.
    public static func powerLoad(seconds: Double, normalizedPower: Double?, thresholdWatts: Int?) -> Double? {
        guard let normalizedPower, normalizedPower > 0, let thresholdWatts, thresholdWatts > 0, seconds > 0
        else { return nil }
        return intensityLoad(seconds: seconds, intensity: normalizedPower / Double(thresholdWatts))
    }

    /// hours × (Ø HR ÷ threshold HR)² × 100, the threshold being the LTHR (`thresholdHeartRate`)
    /// when given, else `thresholdHeartRateShare` of the maximum; nil without the values.
    public static func heartRateLoad(
        seconds: Double, averageHeartRate: Double?, maxHeartRate: Int?, thresholdHeartRate: Int? = nil
    ) -> Double? {
        guard let averageHeartRate, averageHeartRate > 0, seconds > 0 else { return nil }
        let threshold: Double
        if let thresholdHeartRate, thresholdHeartRate > 0 {
            threshold = Double(thresholdHeartRate)
        } else if let maxHeartRate, maxHeartRate > 0 {
            threshold = Double(maxHeartRate) * thresholdHeartRateShare
        } else {
            return nil
        }
        return intensityLoad(seconds: seconds, intensity: averageHeartRate / threshold)
    }

    /// RPE × minutes ÷ `minutesPerLoadPoint`.
    public static func rpeLoad(seconds: Double, rpe: Double) -> Double {
        max(0, seconds) / 60 * min(max(rpe, 0), 10) / minutesPerLoadPoint
    }

    private static func intensityLoad(seconds: Double, intensity: Double) -> Double {
        let capped = min(intensity, maxIntensity)
        return seconds / 3_600 * capped * capped * 100
    }

    /// A ride's load by the best method its values allow.
    public static func rideLoad( // swiftlint:disable:this function_parameter_count
        seconds: Double, normalizedPower: Double?, thresholdWatts: Int?, averageHeartRate: Double?,
        maxHeartRate: Int?, thresholdHeartRate: Int? = nil, rpe: Double?
    ) -> (load: Double, method: Method) {
        if let load = powerLoad(seconds: seconds, normalizedPower: normalizedPower, thresholdWatts: thresholdWatts) {
            return (load, .power)
        }
        if let load = heartRateLoad(
            seconds: seconds, averageHeartRate: averageHeartRate, maxHeartRate: maxHeartRate,
            thresholdHeartRate: thresholdHeartRate
        ) {
            return (load, .heartRate)
        }
        return (rpeLoad(seconds: seconds, rpe: rpe ?? defaultRideRPE), .sessionRPE)
    }

    // MARK: - Daily series

    /// One calendar day of the curve.
    public struct Day: Equatable, Sendable {
        /// The day's start.
        public var date: Date
        public var strength: Double
        public var ride: Double
        public var fitness: Double
        public var fatigue: Double

        public var total: Double { strength + ride }
        /// Fitness − fatigue.
        public var form: Double { fitness - fatigue }
    }

    /// Every day from the first session's day to `now`'s day, with the loads of that day and the
    /// curve after it, which starts from the mean daily load of the first `fitnessDays` days.
    /// Empty without a session on or before `now`.
    public static func days(_ sessions: [Session], now: Date, calendar: Calendar) -> [Day] {
        // Issue #891: a session dated before 1990 is a typo; it would stretch the curve over
        // centuries of empty days.
        let past = sessions.filter { $0.date <= now && $0.date >= Plausible.earliestDate }
        guard let first = past.map(\.date).min() else { return [] }
        var strength: [Date: Double] = [:]
        var ride: [Date: Double] = [:]
        for session in past {
            let day = calendar.startOfDay(for: session.date)
            switch session.kind {
            case .strength: strength[day, default: 0] += session.load
            case .ride: ride[day, default: 0] += session.load
            }
        }
        let last = calendar.startOfDay(for: now)
        var dates: [Date] = []
        var cursor = calendar.startOfDay(for: first)
        while cursor <= last {
            dates.append(cursor)
            // Back to the day's start each time: where a clock change skips midnight, the day
            // starts at 01:00, and adding a day to that would miss the next day's start.
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = calendar.startOfDay(for: next)
        }
        let totals = dates.map { (strength[$0] ?? 0) + (ride[$0] ?? 0) }
        // Over the full window even while fewer days exist (those count as 0), so a first
        // session doesn't read as six weeks at that load.
        let start = totals.prefix(fitnessDays).reduce(0, +) / Double(fitnessDays)
        var fitness = start
        var fatigue = start
        var result: [Day] = []
        for (date, total) in zip(dates, totals) {
            fitness += (total - fitness) / Double(fitnessDays)
            fatigue += (total - fatigue) / Double(fatigueDays)
            result.append(Day(
                date: date, strength: strength[date] ?? 0, ride: ride[date] ?? 0, fitness: fitness, fatigue: fatigue
            ))
        }
        return result
    }

    // MARK: - Weeks

    /// One calendar week (the calendar's weeks; the app passes Monday-first ones).
    public struct Week: Equatable, Sendable, Identifiable {
        public var start: Date
        public var strength: Double
        public var ride: Double
        public var strengthSessions: Int
        public var rideSessions: Int
        public var rideSeconds: Double
        /// The curve at the week's last day (or today, for the running week).
        public var fitness: Double
        public var fatigue: Double

        public var id: Date { start }
        public var total: Double { strength + ride }
        public var form: Double { fitness - fatigue }
    }

    /// The weeks of `days` (oldest first), with the sessions' counts and ride time.
    public static func weeks(days: [Day], sessions: [Session], calendar: Calendar) -> [Week] {
        func weekStart(_ date: Date) -> Date {
            calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
        }
        guard let lastDay = days.last?.date else { return [] }
        var weeks: [Week] = []
        for day in days {
            let start = weekStart(day.date)
            if let index = weeks.indices.last, weeks[index].start == start {
                weeks[index].strength += day.strength
                weeks[index].ride += day.ride
                weeks[index].fitness = day.fitness
                weeks[index].fatigue = day.fatigue
            } else {
                weeks.append(Week(
                    start: start, strength: day.strength, ride: day.ride, strengthSessions: 0, rideSessions: 0,
                    rideSeconds: 0, fitness: day.fitness, fatigue: day.fatigue
                ))
            }
        }
        let indexByStart = Dictionary(
            weeks.enumerated().map { ($0.element.start, $0.offset) }, uniquingKeysWith: { first, _ in first }
        )
        let end = calendar.date(byAdding: .day, value: 1, to: lastDay) ?? lastDay
        for session in sessions where session.date < end {
            guard let index = indexByStart[weekStart(session.date)] else { continue }
            switch session.kind {
            case .strength:
                weeks[index].strengthSessions += 1
            case .ride:
                weeks[index].rideSessions += 1
                weeks[index].rideSeconds += session.seconds
            }
        }
        return weeks
    }

    // MARK: - Blocks

    /// A training block on the time axis: from its first to its last day (or now, while it runs),
    /// with its deload weeks.
    public struct BlockWindow: Equatable, Sendable, Identifiable {
        public var id: UUID
        public var name: String
        public var start: Date
        /// Exclusive.
        public var end: Date
        public var deloads: [DateInterval]

        public init(id: UUID, name: String, start: Date, end: Date, deloads: [DateInterval] = []) {
            self.id = id
            self.name = name
            self.start = start
            self.end = end
            self.deloads = deloads
        }

        public var interval: DateInterval { DateInterval(start: start, end: max(start, end)) }
    }

    /// A ride's best mean power over 5 and 20 minutes.
    public struct RideBest: Equatable, Sendable {
        public var date: Date
        public var fiveMinutes: Int?
        public var twentyMinutes: Int?

        public init(date: Date, fiveMinutes: Int?, twentyMinutes: Int?) {
            self.date = date
            self.fiveMinutes = fiveMinutes
            self.twentyMinutes = twentyMinutes
        }
    }

    /// What happened on the bike and under the bar during one block.
    public struct BlockFigures: Equatable, Sendable, Identifiable {
        public var window: BlockWindow
        /// The block's length in weeks (at least one).
        public var weeks: Double
        public var rideHoursPerWeek: Double
        public var rideLoadPerWeek: Double
        public var strengthLoadPerWeek: Double
        /// The block's best 5- and 20-minute power over every ride in it.
        public var bestFiveMinutes: Int?
        public var bestTwentyMinutes: Int?

        public var id: UUID { window.id }
        public var totalLoadPerWeek: Double { rideLoadPerWeek + strengthLoadPerWeek }
        /// The strength share of the block's load, 0–1; nil without any load.
        public var strengthShare: Double? {
            totalLoadPerWeek > 0 ? strengthLoadPerWeek / totalLoadPerWeek : nil
        }
    }

    /// Each window's figures, in the order of `windows`.
    public static func blockFigures(
        _ windows: [BlockWindow], sessions: [Session], bests: [RideBest]
    ) -> [BlockFigures] {
        windows.map { window in
            let interval = window.interval
            let inside = sessions.filter { $0.date >= interval.start && $0.date < interval.end }
            let weeks = max(1, interval.duration / (7 * 86_400))
            let rides = inside.filter { $0.kind == .ride }
            let rideLoad = rides.reduce(0) { $0 + $1.load }
            let strengthLoad = inside.filter { $0.kind == .strength }.reduce(0) { $0 + $1.load }
            let rideSeconds = rides.reduce(0) { $0 + $1.seconds }
            let blockBests = bests.filter { $0.date >= interval.start && $0.date < interval.end }
            return BlockFigures(
                window: window,
                weeks: weeks,
                rideHoursPerWeek: rideSeconds / 3_600 / weeks,
                rideLoadPerWeek: rideLoad / weeks,
                strengthLoadPerWeek: strengthLoad / weeks,
                bestFiveMinutes: blockBests.compactMap(\.fiveMinutes).max(),
                bestTwentyMinutes: blockBests.compactMap(\.twentyMinutes).max()
            )
        }
    }

    /// The newest block against the one before it: relative changes (+0.1 = 10 % more), nil where
    /// either side has no value.
    public struct Comparison: Equatable, Sendable {
        public var current: BlockFigures
        public var previous: BlockFigures
        public var rideTimeChange: Double?
        public var rideLoadChange: Double?
        public var fiveMinuteChange: Double?
        public var twentyMinuteChange: Double?
    }

    /// The last of `figures` (by start) against the one before it; nil with fewer than two.
    public static func comparison(_ figures: [BlockFigures]) -> Comparison? {
        let sorted = figures.sorted { $0.window.start < $1.window.start }
        guard sorted.count >= 2 else { return nil }
        let current = sorted[sorted.count - 1]
        let previous = sorted[sorted.count - 2]
        func change(_ now: Double?, _ before: Double?) -> Double? {
            guard let now, let before, before > 0 else { return nil }
            return now / before - 1
        }
        return Comparison(
            current: current,
            previous: previous,
            rideTimeChange: change(current.rideHoursPerWeek, previous.rideHoursPerWeek),
            rideLoadChange: change(current.rideLoadPerWeek, previous.rideLoadPerWeek),
            fiveMinuteChange: change(
                current.bestFiveMinutes.map(Double.init), previous.bestFiveMinutes.map(Double.init)
            ),
            twentyMinuteChange: change(
                current.bestTwentyMinutes.map(Double.init), previous.bestTwentyMinutes.map(Double.init)
            )
        )
    }

    // MARK: - Calendar

    /// Monday-first weeks in the device's time zone, like ISO 8601.
    public static var weekCalendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        calendar.locale = .current
        return calendar
    }
}
