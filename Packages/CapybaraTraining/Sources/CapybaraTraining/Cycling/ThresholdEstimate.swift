import Foundation

/// The running FTP estimate for an athlete who doesn't ride tests (issue #712), as a value with a
/// range, from two sources:
///
/// - **A floor from what was ridden:** `PowerProfileTimeline.recentThresholdEstimate`, 95 % of the
///   best 20 minutes of the last 90 days. Rides held below the limit make it too low, never too high.
///   Unlike a past day's estimate (issue #746), nothing older holds it up.
/// - **An estimate from the heart rate at steady power:** a straight line of heart rate against
///   power through the steady segments (`SteadySegments`) of the last `windowDays`, read at the
///   lactate threshold heart rate. It reaches beyond the powers ridden, so it comes with a band
///   that widens with the distance, and only counts while that band is narrow enough.
///
/// Without a line that counts (too few steady rides, or a band too wide) the last estimate from the
/// heart rate is carried forward for up to `maximumCarryDays`, its band growing by
/// `carriedGrowthPerWeek` of it per week (issue #736) and its watts fading like a past day's
/// estimate (`PowerProfileTimeline.fade`, issue #758), so it never falls faster than fitness can.
///
/// The same line read at an easy heart rate gives the "aerobic power", a curve of the base that
/// needs no hard ride at all. Nothing is stored and nothing changes the profile: the athlete
/// adopts a proposal or not. The rules are written down in `docs/interchange/calculation-rules.md`.
nonisolated public enum ThresholdEstimate {
    public static let windowDays = 84
    /// Rides with a counted steady segment the line needs.
    public static let minimumRides = 5
    /// The lightest and the hardest segment must be this far apart, W.
    public static let minimumSpanWatts = 40.0
    /// Beats per watt a line may have; outside it the segments don't describe one athlete's day.
    public static let slopeRange = 0.25...1.0
    /// The band is this many standard errors, an 80 % range like the 1RM estimate's.
    public static let bandFactor = 1.28
    /// A wider band than this, W, says the heart rate can't place the FTP.
    public static let maximumBand = 30.0
    /// Without an entered LTHR it is taken as this share of the maximum heart rate.
    public static let thresholdShareOfMaxHeartRate = 0.89
    /// The aerobic power is read at this share of the LTHR.
    public static let aerobicShareOfThresholdHeartRate = 0.8
    /// Proposals move the FTP in steps of this, W, and need the range to clear the entered value
    /// by one step, today and `proposalLookbackDays` ago.
    public static let proposalStep = 5
    public static let proposalLookbackDays = 14
    /// Issue #736: without a counted estimate from the heart rate, the last one counts for this
    /// many days after its day, its band widened by this share of it per full week since. Issue
    /// #758: two years, its watts fading meanwhile, so the estimate never drops off a cliff.
    public static let maximumCarryDays = 730
    public static let carriedGrowthPerWeek = 0.01
    /// Issue #736: a learned LTHR below this share of the entered maximum heart rate isn't one
    /// (rides held easy against an FTP that was itself only estimated from them).
    public static let minimumLearnedShareOfMaxHeartRate = 0.85

    /// One ride's counted steady segments (`SteadySegments.counted`).
    nonisolated public struct Ride: Equatable, Sendable {
        public var date: Date
        public var segments: [SteadySegment]

        public init(date: Date, segments: [SteadySegment]) {
            self.date = date
            self.segments = segments
        }
    }

    /// Heart rate against power through the segments of one window, weighted by their seconds.
    nonisolated public struct Line: Equatable, Sendable {
        /// Beats per watt.
        public var slope: Double
        /// Beats at 0 W.
        public var intercept: Double
        public var rides: Int
        /// The segments' weighted mean power and variance of power.
        var meanWatts: Double
        var varianceWatts: Double
        /// The variance of the heart rate around the line, with the rides as the sample size.
        var residualVariance: Double

        /// The power the line reaches `heartRate` at, W.
        public func watts(atHeartRate heartRate: Double) -> Double {
            (heartRate - intercept) / slope
        }

        /// The band of `watts(atHeartRate:)`, W: `bandFactor` standard errors of the line read
        /// backwards, wider the further the answer lies from the powers ridden.
        public func band(atHeartRate heartRate: Double) -> Double {
            let distance = watts(atHeartRate: heartRate) - meanWatts
            let count = Double(rides)
            let variance = residualVariance / (slope * slope)
                * (1 / count + distance * distance / (varianceWatts * count))
            return ThresholdEstimate.bandFactor * variance.squareRoot()
        }
    }

    /// The estimate from the heart rate, when it is narrow enough to count.
    nonisolated public struct FromHeartRate: Equatable, Sendable {
        public var watts: Double
        public var band: Double
        public var rides: Int
        /// The LTHR the line was read at.
        public var thresholdHeartRate: Int
    }

    /// The FTP as far as the rides show it on one day.
    nonisolated public struct Current: Equatable, Sendable {
        public var watts: Int
        public var low: Int
        public var high: Int
        public var floorWatts: Int?
        /// The estimate from the heart rate; when `carriedFrom` is set, the one of that day with
        /// its band already widened for the time since.
        public var fromHeartRate: FromHeartRate?
        /// Issue #736: the ride day whose estimate from the heart rate is carried forward; nil for
        /// one from the current window.
        public var carriedFrom: Date?

        public init(
            watts: Int, low: Int, high: Int, floorWatts: Int?, fromHeartRate: FromHeartRate? = nil,
            carriedFrom: Date? = nil
        ) {
            self.watts = watts
            self.low = low
            self.high = high
            self.floorWatts = floorWatts
            self.fromHeartRate = fromHeartRate
            self.carriedFrom = carriedFrom
        }
    }

    /// A step the athlete may adopt.
    nonisolated public struct Proposal: Equatable, Sendable {
        public var entered: Int
        public var proposed: Int
        public var current: Current

        public var isLower: Bool { proposed < entered }
    }

    // MARK: - Heart rates

    /// Where the LTHR the line is read at comes from (issue #736).
    nonisolated public enum HeartRateSource: Equatable, Sendable {
        /// Entered in the power profile.
        case entered
        /// Learned from the hard ride of that day (`PowerProfileTimeline.hardRideThresholdHeartRate`).
        case learned(Date)
        /// `thresholdShareOfMaxHeartRate` of the maximum heart rate.
        case assumed
    }

    /// The LTHR the estimate reads the line at: the entered one, else a share of the maximum.
    public static func thresholdHeartRate(_ profile: PowerProfile?) -> Int? {
        thresholdHeartRate(profile, learned: nil)?.heartRate
    }

    /// The LTHR the estimate reads the line at and where it comes from: the entered one, else the
    /// one `learned` from a hard ride (unless below `minimumLearnedShareOfMaxHeartRate` of the
    /// maximum), else a share of the maximum (issue #736).
    public static func thresholdHeartRate(
        _ profile: PowerProfile?, learned: PowerProfileTimeline.HardRideHeartRate?
    ) -> (heartRate: Int, source: HeartRateSource)? {
        if let entered = profile?.value(.thresholdHeartRate) { return (entered, .entered) }
        let maximum = profile?.value(.maxHeartRate)
        if let learned,
           Double(learned.heartRate) >= minimumLearnedShareOfMaxHeartRate * Double(maximum ?? 0) {
            return (learned.heartRate, .learned(learned.date))
        }
        return maximum.map { (Int((Double($0) * thresholdShareOfMaxHeartRate).rounded()), .assumed) }
    }

    /// The heart rate the aerobic power is read at.
    public static func aerobicHeartRate(thresholdHeartRate: Int) -> Int {
        Int((Double(thresholdHeartRate) * aerobicShareOfThresholdHeartRate).rounded())
    }

    // MARK: - The line

    /// The line through the segments of the rides with `date − windowDays < ride ≤ date`; nil
    /// without enough rides, without enough spread of power, or with a slope out of range.
    public static func line(_ rides: [Ride], at date: Date) -> Line? {
        let start = date.addingTimeInterval(-Double(windowDays) * 86_400)
        let window = rides.filter { $0.date > start && $0.date <= date && !$0.segments.isEmpty }
        let segments = window.flatMap(\.segments)
        guard window.count >= minimumRides,
              let lightest = segments.map(\.watts).min(), let hardest = segments.map(\.watts).max(),
              hardest - lightest >= minimumSpanWatts else { return nil }
        let weight = segments.reduce(0.0) { $0 + Double($1.seconds) }
        let meanWatts = segments.reduce(0.0) { $0 + Double($1.seconds) * $1.watts } / weight
        let meanHeartRate = segments.reduce(0.0) { $0 + Double($1.seconds) * $1.heartRate } / weight
        var variance = 0.0
        var covariance = 0.0
        for segment in segments {
            let offset = segment.watts - meanWatts
            variance += Double(segment.seconds) * offset * offset / weight
            covariance += Double(segment.seconds) * offset * (segment.heartRate - meanHeartRate) / weight
        }
        let slope = covariance / variance
        guard slopeRange.contains(slope) else { return nil }
        let intercept = meanHeartRate - slope * meanWatts
        let residual = segments.reduce(0.0) { sum, segment in
            let miss = segment.heartRate - intercept - slope * segment.watts
            return sum + Double(segment.seconds) * miss * miss / weight
        }
        let count = Double(window.count)
        return Line(
            slope: slope, intercept: intercept, rides: window.count, meanWatts: meanWatts,
            varianceWatts: variance, residualVariance: residual * count / (count - 2)
        )
    }

    // MARK: - The estimate

    /// The estimate from the heart rate on `date`, when its band is narrow enough to count.
    static func fromHeartRate(_ rides: [Ride], thresholdHeartRate: Int, at date: Date) -> FromHeartRate? {
        guard let fitted = line(rides, at: date) else { return nil }
        let band = fitted.band(atHeartRate: Double(thresholdHeartRate))
        guard band <= maximumBand else { return nil }
        return FromHeartRate(
            watts: fitted.watts(atHeartRate: Double(thresholdHeartRate)), band: band, rides: fitted.rides,
            thresholdHeartRate: thresholdHeartRate
        )
    }

    /// Issue #736: for a day without a counted estimate, the newest estimate from the heart rate on a
    /// ride day of the `maximumCarryDays` before `date`, its watts faded by its age
    /// (`PowerProfileTimeline.fade`, issue #758), its band widened by `carriedGrowthPerWeek` of them
    /// per full week since, and that day; nil without one.
    static func carried(
        _ rides: [Ride], thresholdHeartRate: Int, at date: Date
    ) -> (estimate: FromHeartRate, day: Date)? {
        let start = date.addingTimeInterval(-Double(maximumCarryDays) * 86_400)
        for ride in rides.reversed() where ride.date < date && ride.date >= start {
            guard var estimate = fromHeartRate(rides, thresholdHeartRate: thresholdHeartRate, at: ride.date)
            else { continue }
            let age = date.timeIntervalSince(ride.date)
            estimate.watts *= PowerProfileTimeline.fade(ageDays: age / 86_400)
            let weeks = (age / (7 * 86_400)).rounded(.down)
            estimate.band += carriedGrowthPerWeek * estimate.watts * weeks
            return (estimate, ride.date)
        }
        return nil
    }

    /// The FTP on `date` from the floor and, with an LTHR, the heart rate, carried forward over a
    /// gap without a counted estimate (`carried`), also when the line's band is too wide (issue #758).
    /// nil without either. `rides` are oldest first.
    public static func current(
        rides: [Ride], floorWatts: Int?, thresholdHeartRate: Int?, at date: Date
    ) -> Current? {
        var estimate: FromHeartRate?
        var carriedFrom: Date?
        if let thresholdHeartRate {
            estimate = fromHeartRate(rides, thresholdHeartRate: thresholdHeartRate, at: date)
            if estimate == nil,
               let found = carried(rides, thresholdHeartRate: thresholdHeartRate, at: date) {
                estimate = found.estimate
                carriedFrom = found.day
            }
        }
        guard let estimate else {
            return floorWatts.map { Current(watts: $0, low: $0, high: $0, floorWatts: $0) }
        }
        let low = max(Double(floorWatts ?? 0), estimate.watts - estimate.band)
        let high = max(low, estimate.watts + estimate.band)
        return Current(
            watts: Int(min(max(estimate.watts, low), high).rounded()), low: Int(low.rounded()),
            high: Int(high.rounded()), floorWatts: floorWatts, fromHeartRate: estimate, carriedFrom: carriedFrom
        )
    }

    /// A step for an FTP of `entered`: up, when the range's lower end cleared it by a step now and
    /// `proposalLookbackDays` ago (`earlier`); down, when the heart rate's upper end stayed a step
    /// below it both times. The floor alone never lowers anything. An estimate carried over a gap
    /// (issue #736) moves nothing itself: up, only its floor counts.
    public static func proposal(entered: Int, now: Current?, earlier: Current?) -> Proposal? {
        guard let now, let earlier else { return nil }
        let step = proposalStep
        func low(_ current: Current) -> Int { current.carriedFrom == nil ? current.low : current.floorWatts ?? 0 }
        let lowest = min(low(now), low(earlier))
        if lowest >= entered + step {
            return Proposal(entered: entered, proposed: lowest / step * step, current: now)
        }
        let fresh = now.fromHeartRate != nil && now.carriedFrom == nil
            && earlier.fromHeartRate != nil && earlier.carriedFrom == nil
        if fresh, max(now.high, earlier.high) <= entered - step {
            let high = max(now.high, earlier.high)
            return Proposal(entered: entered, proposed: (high + step - 1) / step * step, current: now)
        }
        return nil
    }

    // MARK: - Over time

    /// One ride day of the curves: the aerobic power, and the heart rate's FTP when it counts.
    nonisolated public struct Point: Equatable, Sendable {
        public var date: Date
        public var aerobicWatts: Int
        public var thresholdWatts: Int?
    }

    /// The line on every day a ride with a counted segment was ridden, oldest first, read at
    /// today's `thresholdHeartRate` throughout, so the curve compares like with like.
    public static func series(
        _ rides: [Ride], thresholdHeartRate: Int, calendar: Calendar = .current
    ) -> [Point] {
        let aerobic = Double(aerobicHeartRate(thresholdHeartRate: thresholdHeartRate))
        var points: [Point] = []
        for ride in rides.sorted(by: { $0.date < $1.date }) where !ride.segments.isEmpty {
            guard let fitted = line(rides, at: ride.date) else { continue }
            let band = fitted.band(atHeartRate: Double(thresholdHeartRate))
            let point = Point(
                date: ride.date, aerobicWatts: Int(fitted.watts(atHeartRate: aerobic).rounded()),
                thresholdWatts: band <= maximumBand
                    ? Int(fitted.watts(atHeartRate: Double(thresholdHeartRate)).rounded()) : nil
            )
            if let last = points.last, calendar.isDate(last.date, inSameDayAs: ride.date) {
                points[points.count - 1] = point
            } else {
                points.append(point)
            }
        }
        return points
    }
}

// MARK: - From the models

@MainActor public extension ThresholdEstimate {
    /// What the power profile shows of the estimate.
    struct Standing {
        public var current: Current?
        public var proposal: Proposal?
        /// Issue #978: the estimate `ProgressTrend.windowDays` before now, which the bike's
        /// six-week light compares `current` with.
        public var sixWeeksAgo: Current?
        /// The LTHR the line is read at, and whether it is a share of the maximum heart rate
        /// (`thresholdHeartRateSource` says whether it is entered, learned or assumed).
        public var thresholdHeartRate: Int?
        public var assumesThresholdHeartRate = false
        /// Issue #736: where `thresholdHeartRate` comes from.
        public var thresholdHeartRateSource: HeartRateSource?
        public var aerobicHeartRate: Int?
        public var aerobicWatts: Int?
        public var series: [Point] = []
        /// The rides with a counted steady segment up to now, oldest first.
        public var rides: [Ride] = []
        /// Imported rides still wait for their steady segments (`isReady`): nothing is estimated
        /// from a part of the rides.
        public var isPending = false
    }

    /// Whether every imported ride's steady segments can be read. A fingerprint from before they
    /// existed has none until the background pass (`RideFingerprints`) has made it again; an
    /// estimate from the remaining rides would be a different one.
    static func isReady(_ activities: [ExternalActivity]) -> Bool {
        !activities.contains { activity in
            activity.sport.isCycling && activity.hasSeries
                && activity.fingerprint.map { $0.steady == nil } == true
        }
    }

    /// The counted steady segments of `profile`'s rides: its ridden days among `days` and the
    /// imported rides among `activities`.
    static func rides(profile: AthleteProfile?, days: [TrainingDay], activities: [ExternalActivity]) -> [Ride] {
        let trained = days
            .filter {
                $0.isCycling && $0.status == .completed && $0.rideResult != nil
                    && $0.cycle?.block?.profile?.id == profile?.id
            }
            .map { Ride(date: RideHistory.riddenAt($0), segments: RideFigureCache.figures(of: $0).steady) }
        let imported = activities
            .filter(\.sport.isCycling)
            .map { Ride(date: $0.startDate, segments: RideFigureCache.figures(of: $0).steady) }
        return (trained + imported)
            .map { Ride(date: $0.date, segments: SteadySegments.counted($0.segments)) }
            .filter { !$0.segments.isEmpty }
            .sorted { $0.date < $1.date }
    }

    /// The estimate for `profile` at `now`, its proposal against the entered FTP and, with
    /// `withSeries`, the curves (the export leaves them out).
    static func standing(
        profile: AthleteProfile?, days: [TrainingDay], activities: [ExternalActivity], now: Date = Date(),
        withSeries: Bool = true
    ) -> Standing {
        guard isReady(activities) else { return Standing(isPending: true) }
        let calendar = Calendar.current
        let timeline = PowerProfileTimeline(profile: profile, days: days, activities: activities, calendar: calendar)
        let counted = rides(profile: profile, days: days, activities: activities).filter { $0.date <= now }
        let entered = profile?.powerProfile
        let reading = thresholdHeartRate(entered, learned: timeline.hardRideThresholdHeartRate(at: now))
        let heartRate = reading?.heartRate
        func estimate(at date: Date) -> Current? {
            current(
                rides: counted, floorWatts: timeline.recentThresholdEstimate(at: date), thresholdHeartRate: heartRate,
                at: date
            )
        }
        var standing = Standing(current: estimate(at: now), thresholdHeartRate: heartRate)
        standing.sixWeeksAgo = estimate(at: now.addingTimeInterval(-Double(ProgressTrend.windowDays) * 86_400))
        standing.rides = counted
        standing.assumesThresholdHeartRate = reading?.source == .assumed
        standing.thresholdHeartRateSource = reading?.source
        if let watts = entered?.value(.threshold) {
            let earlier = now.addingTimeInterval(-Double(proposalLookbackDays) * 86_400)
            standing.proposal = proposal(entered: watts, now: standing.current, earlier: estimate(at: earlier))
        }
        if let heartRate {
            let aerobic = aerobicHeartRate(thresholdHeartRate: heartRate)
            standing.aerobicHeartRate = aerobic
            standing.aerobicWatts = line(counted, at: now).map { Int($0.watts(atHeartRate: Double(aerobic)).rounded()) }
            if withSeries {
                standing.series = series(counted, thresholdHeartRate: heartRate, calendar: calendar)
            }
        }
        return standing
    }
}
