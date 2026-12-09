import Foundation

/// The power profile as it was on a given day (issue #631): what every evaluation of a past ride
/// uses (zones, IF, training load), so a ride is measured with the values of its time.
///
/// Per value, for a day:
/// 1. **Known:** the newest of the history entries (`PowerProfileHistory`) and the values rides
///    trained in Capybara started with (`AppliedRideScaling`, the values the app used then) on or
///    before the day that holds the value. Today's profile counts as known from its test day
///    (else the athlete's creation); when it is the newest and no longer holds a value that an
///    older point had (a cleared maximum heart rate), the value is gone from then on.
/// 2. **Estimated** from the rides of that time, marked as such: FTP as
///    `thresholdShareOfTwentyMinutes` of the best 20 minutes and MAP as the best 5 minutes of the
///    `estimateLookbackDays` up to the day, each ride's figure faded by its age (`fade(ageDays:)`:
///    full for `estimateWindowDays`, then down to a floor, then on; issues #746, #758, so neither
///    an easy phase nor a ride leaving the window pulls them down faster than form can fall), each
///    from at least `minimumRides` rides with such a value; the LTHR from the hard rides, fading
///    by a beat a year after the first (`hardRideThresholdHeartRate`, issues #743, #756, #758),
///    the maximum heart rate as the highest held one of the rides from `maxHeartRateLookbackDays`
///    before the day through its calendar year, fading the same way (at least
///    `TrainingLoad.minimumMaxHeartRate`).
///    Sprint and anaerobic capacity aren't estimated: no evaluation of a past ride reads them.
/// 3. **Borrowed** otherwise: the oldest known value (an entry, a ride's start, else today's
///    profile), marked as estimated and as borrowed.
///
/// A ride trained in Capybara keeps the values it started with (`profile(startedWith:at:)`);
/// only what it didn't have yet is filled in. The LTHR counts only while today's profile has one:
/// whether the heart-rate zones come from the LTHR or the maximum is one choice for all rides, so
/// zone times stay comparable across the years.
nonisolated public struct PowerProfileTimeline: Sendable {
    public typealias Value = PowerProfile.Value

    /// Issue #746: an FTP or MAP estimate holds a ride's figure in full for this many days, then
    /// lets it fade by `estimateFadePerWeek` of it per week. Issue #758: not below
    /// `estimateFloorShare` until `estimatePlateauDays`, then on from there by the same rate until
    /// the ride leaves after `estimateLookbackDays`. Even a full stop levels off within two to three
    /// months (Coyle 1984), so a ride leaving a window may not drop the estimate overnight.
    public static let estimateWindowDays = 90
    public static let estimateFadePerWeek = 0.005
    public static let estimateFloorShare = 0.9
    public static let estimatePlateauDays = 365
    public static let estimateLookbackDays = 730
    /// Issue #746: the maximum heart rate estimate reads the rides of this many days before the day
    /// (and at least its calendar year); issue #758: each fading like a hard ride's LTHR
    /// (`thresholdHeartRateFade(ageDays:)`), so a maximum not reached again sinks by about a beat
    /// a year instead of dropping out after two.
    public static let maxHeartRateLookbackDays = 1_826
    public static let minimumRides = 3
    public static let thresholdShareOfTwentyMinutes = RideBests.thresholdShareOfTwentyMinutes
    /// LTHR from a 20-minute effort's mean heart rate, as in the common 20-minute field test.
    public static let thresholdHeartRateShareOfTwentyMinutes = 0.95

    /// Values known from a moment on: a history entry or a ride's start.
    nonisolated public struct Point: Equatable, Sendable {
        public var date: Date
        public var values: PowerProfile

        public init(date: Date, values: PowerProfile) {
            self.date = date
            self.values = values
        }
    }

    /// What one ride shows of the athlete's form.
    nonisolated public struct Evidence: Equatable, Sendable {
        public var date: Date
        /// The best mean power over 20 minutes, W.
        public var twentyMinutePower: Int?
        /// The best mean power over 5 minutes, W.
        public var fiveMinutePower: Int?
        /// The highest mean heart rate over 20 minutes, bpm.
        public var twentyMinuteHeartRate: Int?
        /// The highest heart rate held for `RideBests.heartRateHold` seconds, bpm.
        public var maxHeartRate: Int?

        public init(
            date: Date, twentyMinutePower: Int? = nil, twentyMinuteHeartRate: Int? = nil, maxHeartRate: Int? = nil,
            fiveMinutePower: Int? = nil
        ) {
            self.date = date
            self.twentyMinutePower = twentyMinutePower
            self.fiveMinutePower = fiveMinutePower
            self.twentyMinuteHeartRate = twentyMinuteHeartRate
            self.maxHeartRate = maxHeartRate
        }
    }

    /// The profile of a day and which of its values aren't known for it: `estimated` from the
    /// rides of the time, or `borrowed` from another time (a subset of `estimated`).
    nonisolated public struct Resolved: Equatable, Sendable {
        public var profile: PowerProfile
        public var estimated: Set<Value>
        public var borrowed: Set<Value>

        public init(profile: PowerProfile, estimated: Set<Value> = [], borrowed: Set<Value> = []) {
            self.profile = profile
            self.estimated = estimated
            self.borrowed = borrowed
        }

        /// Not known for the day: estimated or borrowed.
        public func isEstimated(_ value: Value) -> Bool { estimated.contains(value) }

        /// Taken from another time, for want of rides to estimate it from.
        public func isBorrowed(_ value: Value) -> Bool { borrowed.contains(value) }

        /// The value the heart-rate zones come from: the LTHR when there is one, else the maximum.
        public var heartRateZoneValue: Value {
            profile.value(.thresholdHeartRate) != nil ? .thresholdHeartRate : .maxHeartRate
        }
    }

    /// Oldest first.
    private let entries: [Point]
    private let rideStarts: [Point]
    private let evidence: [Evidence]
    /// `evidence`'s dates, for the binary searches of the windows (performance review N5).
    private let evidenceDates: [Date]
    /// Per value, every entry and ride start holding it, ordered for `knownAmount`: by date, and
    /// on one date the point that wins (an entry over a ride's start) last.
    private let knownPoints: [Value: [Known]]
    /// Per value, the oldest point holding it.
    private let oldestAmounts: [Value: Int]
    private let current: PowerProfile?
    private let currentSince: Date?
    private let calendar: Calendar
    /// Per ride of `evidence`, its 20-minute heart rate when the ride counts as hard
    /// (`hardRideThresholdHeartRate`), else nil: judged once, not for every day that reads it.
    /// A `var` only so the initializer can fill it through `hardHeartRate(of:)` once everything
    /// else is set; nothing changes it afterwards.
    private var hardRideHeartRates: [Int?] = []

    /// Whether the LTHR counts: today's profile has one.
    public var usesThresholdHeartRate: Bool { current?.value(.thresholdHeartRate) != nil }

    /// `current` is today's profile, known from `currentSince` (its test day) on and the last
    /// resort for a value nothing else knows.
    public init(
        history: PowerProfileHistory, rideStarts: [Point], evidence: [Evidence], current: PowerProfile?,
        currentSince: Date? = nil, calendar: Calendar = .current
    ) {
        let entries = history.entries.map { Point(date: $0.validFrom, values: $0.values) }
        let rideStarts = rideStarts.sorted { $0.date < $1.date }
        let evidence = evidence.sorted { $0.date < $1.date }
        self.entries = entries
        self.rideStarts = rideStarts
        self.evidence = evidence
        evidenceDates = evidence.map(\.date)
        // Worked out once instead of filtering every point for every value of every ride
        // (performance review N5). The order of `entries + rideStarts` breaks ties as before:
        // the first point of the newest date wins, the first of the oldest date is the oldest.
        let points = entries + rideStarts
        var knownPoints: [Value: [Known]] = [:]
        var oldestAmounts: [Value: Int] = [:]
        for value in Value.allCases {
            let holding = points.enumerated().compactMap { index, point -> (index: Int, known: Known)? in
                point.values.value(value).map { (index, Known(date: point.date, amount: $0)) }
            }
            oldestAmounts[value] = holding.min { $0.known.date < $1.known.date }?.known.amount
            knownPoints[value] = holding
                .sorted { ($0.known.date, -$0.index) < ($1.known.date, -$1.index) }
                .map(\.known)
        }
        self.knownPoints = knownPoints
        self.oldestAmounts = oldestAmounts
        self.current = current
        self.currentSince = currentSince
        self.calendar = calendar
        var hard: [Int?] = []
        for ride in evidence { hard.append(hardHeartRate(of: ride)) }
        hardRideHeartRates = hard
    }

    /// The ride's 20-minute heart rate when its best 20 minutes reach `hardRideShareOfThreshold`
    /// of the FTP of its day (as `profile(at:)` resolves it: entered, else estimated).
    private func hardHeartRate(of ride: Evidence) -> Int? {
        guard let heartRate = ride.twentyMinuteHeartRate, heartRate > 0,
              let power = ride.twentyMinutePower, power > 0,
              let threshold = value(.threshold, at: ride.date)?.amount, threshold > 0,
              Double(power) >= Self.hardRideShareOfThreshold * Double(threshold)
        else { return nil }
        return heartRate
    }

    /// The profile on `date`.
    public func profile(at date: Date) -> Resolved {
        var resolved = Resolved(profile: PowerProfile())
        for value in Value.allCases {
            guard let found = self.value(value, at: date) else { continue }
            resolved.profile.setValue(found.amount, for: value)
            switch found.source {
            case .known: break
            case .estimated: resolved.estimated.insert(value)
            case .borrowed:
                resolved.estimated.insert(value)
                resolved.borrowed.insert(value)
            }
        }
        return resolved
    }

    /// The profile of a ride that started with `start` (a ride trained in Capybara) on `date`:
    /// its own values, and for what it didn't have, the values of its day.
    public func profile(startedWith start: PowerProfile?, at date: Date) -> Resolved {
        var resolved = profile(at: date)
        guard let start else { return resolved }
        for value in Value.allCases {
            guard let amount = start.value(value) else { continue }
            if value == .thresholdHeartRate, !usesThresholdHeartRate { continue }
            resolved.profile.setValue(amount, for: value)
            resolved.estimated.remove(value)
            resolved.borrowed.remove(value)
        }
        return resolved
    }

    // MARK: - One value

    private enum Source { case known, estimated, borrowed }

    /// A value an entry or a ride's start holds from `date` on.
    private struct Known: Sendable {
        let date: Date
        let amount: Int
    }

    private func value(_ value: Value, at date: Date) -> (amount: Int, source: Source)? {
        if value == .thresholdHeartRate, !usesThresholdHeartRate { return nil }
        // The newest point holding the value; on a tie an entry wins over a ride's start.
        let known = knownPoints[value].flatMap { points in
            let end = Self.partition(points.count) { points[$0].date > date }
            return end > 0 ? points[end - 1] : nil
        }
        if let since = currentSince, since <= date, known.map({ $0.date <= since }) ?? true {
            if let amount = current?.value(value) { return (amount: amount, source: .known) }
            // Cleared in today's profile: gone from its test day on.
            if known != nil { return nil }
        } else if let amount = known?.amount {
            return (amount: amount, source: .known)
        }
        if let estimate = estimate(value, at: date) {
            return (amount: estimate, source: .estimated)
        }
        if let amount = oldestAmounts[value] ?? current?.value(value) {
            return (amount: amount, source: .borrowed)
        }
        return nil
    }

    /// The first index in `0..<count` for which `isAfter` holds, given that it holds for a
    /// suffix of the range.
    private static func partition(_ count: Int, _ isAfter: (Int) -> Bool) -> Int {
        var low = 0
        var high = count
        while low < high {
            let middle = (low + high) / 2
            if isAfter(middle) { high = middle } else { low = middle + 1 }
        }
        return low
    }

    /// The rides with `lower < date <= upper`, by binary search over the sorted evidence.
    private func rides(after lower: Date, through upper: Date) -> ArraySlice<Evidence> {
        let dates = evidenceDates
        let start = Self.partition(dates.count) { dates[$0] > lower }
        let end = Self.partition(dates.count) { dates[$0] > upper }
        return evidence[start..<max(start, end)]
    }

    /// The rides with `lower <= date < upper`.
    private func rides(from lower: Date, before upper: Date) -> ArraySlice<Evidence> {
        let dates = evidenceDates
        let start = Self.partition(dates.count) { dates[$0] >= lower }
        let end = Self.partition(dates.count) { dates[$0] >= upper }
        return evidence[start..<max(start, end)]
    }

    /// An estimate of `value` on `date` from the rides; nil for a value that isn't estimated or
    /// without enough rides.
    func estimate(_ value: Value, at date: Date) -> Int? {
        switch value {
        case .threshold:
            return heldEstimate(at: date, share: Self.thresholdShareOfTwentyMinutes, \.twentyMinutePower)
        case .map:
            return heldEstimate(at: date, share: 1, \.fiveMinutePower)
        case .thresholdHeartRate:
            // Issue #743: from the hard rides, unless implausibly low against the maximum of the day.
            guard let learned = hardRideThresholdHeartRate(at: date) else { return nil }
            if let maximum = self.value(.maxHeartRate, at: date)?.amount,
               Double(learned.heartRate) < ThresholdEstimate.minimumLearnedShareOfMaxHeartRate * Double(maximum) {
                return nil
            }
            return learned.heartRate
        case .maxHeartRate:
            return heldMaxHeartRate(at: date)
        case .sprint, .anaerobic:
            return nil
        }
    }

    /// The highest maximum heart rate of the rides from `maxHeartRateLookbackDays` before `date`
    /// through its calendar year, each less `thresholdHeartRateFade(ageDays:)` (issue #758), at
    /// least `TrainingLoad.minimumMaxHeartRate`.
    private func heldMaxHeartRate(at date: Date) -> Int? {
        guard let year = calendar.dateInterval(of: .year, for: date) else { return nil }
        let lookback = date.addingTimeInterval(-Double(Self.maxHeartRateLookbackDays) * 86_400)
        var best: Double?
        for ride in rides(from: min(year.start, lookback), before: year.end) {
            guard let maximum = ride.maxHeartRate, maximum > 0 else { continue }
            // A later ride of the same year counts in full.
            let ageDays = max(0, date.timeIntervalSince(ride.date) / 86_400)
            let held = Double(maximum) - Self.thresholdHeartRateFade(ageDays: ageDays)
            best = max(best ?? held, held)
        }
        guard let best else { return nil }
        let highest = Int(clampingRounded: best)
        guard highest >= TrainingLoad.minimumMaxHeartRate else { return nil }
        return highest
    }

    /// Issue #746: the highest `share` × `figure` × `fade(ageDays:)` of the rides of the
    /// `estimateLookbackDays` up to `date`, from at least `minimumRides` rides that have the figure.
    private func heldEstimate(at date: Date, share: Double, _ figure: KeyPath<Evidence, Int?>) -> Int? {
        let start = date.addingTimeInterval(-Double(Self.estimateLookbackDays) * 86_400)
        var count = 0
        var best: Double?
        for ride in rides(after: start, through: date) {
            guard let amount = ride[keyPath: figure], amount > 0 else { continue }
            count += 1
            let ageDays = date.timeIntervalSince(ride.date) / 86_400
            let held = share * Double(amount) * Self.fade(ageDays: ageDays)
            best = max(best ?? held, held)
        }
        guard count >= Self.minimumRides, let best else { return nil }
        return Int(clampingRounded: best)
    }

    /// What share of a ride's figure an estimate still holds `ageDays` after it: all of it for
    /// `estimateWindowDays`, then `estimateFadePerWeek` less per week, but not below
    /// `estimateFloorShare` until `estimatePlateauDays` (issue #758); after that on from the floor
    /// by the same rate, so the curve never jumps.
    public static func fade(ageDays: Double) -> Double {
        let window = Double(estimateWindowDays)
        guard ageDays > window else { return 1 }
        let plateau = Double(estimatePlateauDays)
        guard ageDays > plateau else {
            return max(estimateFloorShare, 1 - estimateFadePerWeek * (ageDays - window) / 7)
        }
        return estimateFloorShare - estimateFadePerWeek * (ageDays - plateau) / 7
    }

    /// The FTP proven in the last `estimateWindowDays` up to `date`: `thresholdShareOfTwentyMinutes`
    /// of the best 20 minutes of that window, from at least `minimumRides` rides that have it. The
    /// floor of the running FTP estimate (`ThresholdEstimate`); unlike the day's estimate, nothing
    /// older holds it up (issue #746).
    func recentThresholdEstimate(at date: Date) -> Int? {
        windowEstimate(at: date, share: Self.thresholdShareOfTwentyMinutes, \.twentyMinutePower)
    }

    /// `share` of the highest `figure` of the rides in the window up to `date`, from at least
    /// `minimumRides` rides that have it.
    private func windowEstimate(at date: Date, share: Double, _ figure: KeyPath<Evidence, Int?>) -> Int? {
        let start = date.addingTimeInterval(-Double(Self.estimateWindowDays) * 86_400)
        let figures = rides(after: start, through: date)
            .compactMap { $0[keyPath: figure] }
            .filter { $0 > 0 }
        guard figures.count >= Self.minimumRides, let best = figures.max() else { return nil }
        return Int(clampingRounded: Double(best) * share)
    }

    // MARK: - LTHR from hard rides

    /// Issue #736: how close to the FTP in force on its day a ride's best 20 minutes must come to
    /// count as hard. Issue #743: the same for the LTHR of a past day.
    public static let hardRideShareOfThreshold = 0.95
    /// Issue #756: a hard ride's LTHR holds in full for `hardRideHoldDays`, then fades by
    /// `thresholdHeartRateFadePerYear` beats a year (pro rata by day) until `hardRideLookbackDays`
    /// (issue #758: five years, not two, so the ride leaving doesn't drop the LTHR by several beats).
    /// The LTHR hardly changes with training; it follows the maximum heart rate, which falls with
    /// age by about 0.7 bpm a year (Gellish 2007). A missing all-out effort is no evidence of a
    /// lower one.
    public static let hardRideHoldDays = 365
    public static let hardRideLookbackDays = 1_826
    public static let thresholdHeartRateFadePerYear = 1.0

    /// An LTHR a hard ride shows, and that ride's date.
    nonisolated public struct HardRideHeartRate: Equatable, Sendable {
        public var heartRate: Int
        public var date: Date
    }

    /// Issue #736: `thresholdHeartRateShareOfTwentyMinutes` of the 20-minute mean heart rate of
    /// the rides of the `hardRideLookbackDays` up to `date` whose best 20 minutes reach
    /// `hardRideShareOfThreshold` of the FTP of their day (as `profile(at:)` resolves it: entered,
    /// else estimated), less `thresholdHeartRateFade(ageDays:)` (issue #756); the highest of them,
    /// nil without such a ride. On a tie the newer ride names the date.
    public func hardRideThresholdHeartRate(at date: Date) -> HardRideHeartRate? {
        let start = date.addingTimeInterval(-Double(Self.hardRideLookbackDays) * 86_400)
        var best: (heartRate: Double, date: Date)?
        for index in rides(after: start, through: date).indices {
            guard let heartRate = hardRideHeartRates[index] else { continue }
            let ride = evidence[index].date
            let held = Double(heartRate) * Self.thresholdHeartRateShareOfTwentyMinutes
                - Self.thresholdHeartRateFade(ageDays: date.timeIntervalSince(ride) / 86_400)
            if held >= best?.heartRate ?? 0 { best = (held, ride) }
        }
        return best.map { HardRideHeartRate(heartRate: Int(clampingRounded: $0.heartRate), date: $0.date) }
    }

    /// Issue #756: how many beats a hard ride's LTHR has lost `ageDays` after it: none for
    /// `hardRideHoldDays`, then `thresholdHeartRateFadePerYear` a year.
    static func thresholdHeartRateFade(ageDays: Double) -> Double {
        let hold = Double(hardRideHoldDays)
        guard ageDays > hold else { return 0 }
        return thresholdHeartRateFadePerYear * (ageDays - hold) / 365
    }

    // MARK: - Over time

    /// One point of a value over time: the estimate on a ride's day, or an entered value.
    nonisolated public struct ChartPoint: Equatable, Sendable {
        public var date: Date
        public var amount: Int

        public init(date: Date, amount: Int) {
            self.date = date
            self.amount = amount
        }
    }

    /// The estimate of `value` (FTP, MAP, LTHR or maximum heart rate) on every day a ride was
    /// ridden, oldest first: the rolling estimate the evaluations use before the first entry, as
    /// the 1RM history shows the estimate of every session.
    public func estimates(of value: Value) -> [ChartPoint] {
        var points: [ChartPoint] = []
        for ride in evidence {
            guard let amount = estimate(value, at: ride.date) else { continue }
            if let last = points.last, calendar.isDate(last.date, inSameDayAs: ride.date) {
                points[points.count - 1] = ChartPoint(date: ride.date, amount: max(last.amount, amount))
            } else {
                points.append(ChartPoint(date: ride.date, amount: amount))
            }
        }
        return points
    }

    /// The entered values of `value`, oldest first: the history's entries that change it, then
    /// today's profile from its test day when it differs from the last of them.
    public func enteredValues(of value: Value) -> [ChartPoint] {
        var points: [ChartPoint] = []
        for entry in entries {
            guard let amount = entry.values.value(value), points.last?.amount != amount else { continue }
            points.append(ChartPoint(date: entry.date, amount: amount))
        }
        if let amount = current?.value(value), let since = currentSince, points.last?.amount != amount {
            points.append(ChartPoint(date: max(since, points.last?.date ?? since), amount: amount))
        }
        return points
    }

    /// The span of rides an estimate for `date` reads: the hard rides of the `hardRideLookbackDays`
    /// before it, the rides each of their FTP estimates holds (`estimateLookbackDays` before each), the
    /// `maxHeartRateLookbackDays` of the maximum heart rate and its calendar year. Gathering only
    /// these rides keeps one ride's page from measuring every ride.
    public static func evidenceSpan(around date: Date, calendar: Calendar = .current) -> DateInterval {
        let lookback = max(hardRideLookbackDays + estimateLookbackDays, maxHeartRateLookbackDays)
        let windowStart = date.addingTimeInterval(-Double(lookback) * 86_400)
        let year = calendar.dateInterval(of: .year, for: date) ?? DateInterval(start: date, duration: 0)
        let start = min(windowStart, year.start)
        return DateInterval(start: start, end: max(year.end, date))
    }
}

// MARK: - From the models

@MainActor public extension PowerProfileTimeline {
    /// The timeline of `profile` (the own one, or a coached athlete's) from its history, the
    /// starts of its rides trained in Capybara among `days` and what those rides and the imported
    /// rides among `activities` show. With `around`, only the rides an estimate for that date
    /// reads are measured (one ride's page); ask it for that date only.
    init(
        profile: AthleteProfile?, days: [TrainingDay], activities: [ExternalActivity], around date: Date? = nil,
        calendar: Calendar = .current
    ) {
        let rideDays = days.filter {
            $0.isCycling && $0.status == .completed && $0.rideResult != nil
                && $0.cycle?.block?.profile?.id == profile?.id
        }
        let rides = activities.filter(\.sport.isCycling)
        let span = date.map { Self.evidenceSpan(around: $0, calendar: calendar) }
        let starts = rideDays.compactMap { day -> Point? in
            guard let start = day.rideScaling?.profile, !start.isEmpty else { return nil }
            return Point(date: RideHistory.riddenAt(day), values: start)
        }
        let trained = rideDays
            .filter { day in span.map { $0.contains(RideHistory.riddenAt(day)) } ?? true }
            .map { day in Self.evidence(RideFigureCache.figures(of: day), at: RideHistory.riddenAt(day)) }
        let imported = rides
            .filter { ride in span.map { $0.contains(ride.startDate) } ?? true }
            .map { ride in Self.evidence(RideFigureCache.figures(of: ride), at: ride.startDate) }
        let since = profile.flatMap { athlete in
            athlete.powerProfile.map { $0.testedAt.map(calendar.startOfDay) ?? athlete.createdAt }
        }
        self.init(
            history: profile?.powerProfileHistory ?? PowerProfileHistory(), rideStarts: starts,
            evidence: trained + imported, current: profile?.powerProfile, currentSince: since, calendar: calendar
        )
    }

    /// The profile a ride trained in Capybara is evaluated with: the values it started with,
    /// filled in from its day.
    func profile(for day: TrainingDay) -> Resolved {
        profile(startedWith: day.rideScaling?.profile, at: RideHistory.riddenAt(day))
    }

    private static func evidence(_ figures: RideFigureCache.Figures, at date: Date) -> Evidence {
        Evidence(
            date: date, twentyMinutePower: figures.twentyMinutes,
            twentyMinuteHeartRate: figures.twentyMinuteHeartRate, maxHeartRate: figures.maxHeartRate,
            fiveMinutePower: figures.fiveMinutes
        )
    }
}
