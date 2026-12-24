import Foundation

/// Where the athlete stands against the focus (issue #658): the "Focus" card in
/// Progress and the `focus` section of the context file. Pure; the inputs come from the existing
/// building blocks (the estimated 1RMs of `ExerciseHistory` without deload weeks, the rides'
/// 20-minute bests and the weeks of `TrainingLoad`).
///
/// - **Now** of a lift is its running 1RM estimate with its spread (`OneRepMaxEstimate`, issue
///   #708), dated to the last measured day and not recent when that is over six weeks ago.
///   **Now** of the bike is, once the heart rate places it (issue #748), the running FTP estimate
///   (`ThresholdEstimate`) as its 20-minute equivalent with its spread (`RideEstimate`): the best
///   20 minutes of the last six weeks drop whenever no all-out effort was ridden, the form doesn't.
///   Without an estimate (a lift without rated sets, the bike without a line from the heart rate)
///   it is the highest value of the last six weeks (`ProgressTrend.windowDays`), else the newest
///   value at all, marked as not recent, so a lift that hasn't been trained for a while shows its
///   last value with its date instead of nothing.
/// - **Recent** is that highest value of the last six weeks, whatever "now" shows.
/// - **Best** of a lift with a running estimate is the estimate's highest state ever, dated to
///   its day (the earliest of equal ones, issue #745): a single day's form (4–5 %) would otherwise
///   make one lucky day the best for good. Without an estimate, and for the bike, it is the
///   highest value ever.
/// - A **limited** entry gets the same figures, but the card shows it without a verdict: it
///   isn't behind, it's held back on purpose.
/// - A **weekly goal** is looked at over the last `weekCount` weeks, the current one included:
///   a past week met it or missed it, the current week has met it or is still open.
nonisolated public struct FocusStanding: Equatable, Sendable {
    /// Twelve weeks: a quarter, enough to see whether the goal holds.
    public static let weekCount = 12

    nonisolated public enum Subject: Equatable, Hashable, Sendable {
        case lift(UUID)
        case ride

        /// The lift's library id; nil for the bike.
        public var liftID: UUID? {
            if case .lift(let id) = self { return id }
            return nil
        }
    }

    /// One dated value.
    nonisolated public struct Mark: Equatable, Sendable {
        public var value: Double
        public var date: Date

        public init(value: Double, date: Date) {
            self.value = value
            self.date = date
        }
    }

    nonisolated public struct Item: Equatable, Sendable, Identifiable {
        public var subject: Subject
        public var entry: AthleteFocus.Entry
        /// Since when the stance applies: the entry's `since`, else the focus's `from`, else when
        /// the focus was applied.
        public var since: Date
        public var current: Mark?
        /// False when `current` is older than the last six weeks.
        public var currentIsRecent: Bool
        /// Half the width of the estimate's spread (± kg, for the bike ± W) when `current` is a
        /// running estimate.
        public var currentBand: Double?
        /// The measured days of the last six weeks behind that estimate; for the bike the rides
        /// behind the line from the heart rate.
        public var currentSessions: Int?
        /// The highest value of the last six weeks.
        public var recent: Mark?
        public var best: Mark?

        public var id: Subject { subject }
        public var isLimited: Bool { entry.stance == .limited }

        /// How far `current` is from the goal (positive = still to go, 0 = reached); nil without
        /// a goal or a current value.
        public var toGoal: Double? {
            guard let goal = entry.goal?.value, let current else { return nil }
            return max(0, goal - current.value)
        }

        /// The range a bar for this item spans: every value it shows (now, best, goal, floor) with
        /// some room below and a little above; nil without any value.
        public var scale: ClosedRange<Double>? {
            let values = [current?.value, best?.value, entry.goal?.value, entry.floor].compactMap { $0 }
            guard let low = values.min(), let high = values.max() else { return nil }
            let span = max(high - low, high * 0.1, 1)
            return max(0, low - span * 0.25)...(high + span * 0.1)
        }

        /// Where `value` sits on `scale`, 0…1.
        public func position(of value: Double) -> Double {
            guard let scale, scale.upperBound > scale.lowerBound else { return 0 }
            return min(1, max(0, (value - scale.lowerBound) / (scale.upperBound - scale.lowerBound)))
        }

        /// True when the current value is below the floor. Never for a limited entry.
        public var isBelowFloor: Bool {
            guard !isLimited, let floor = entry.floor, let current else { return false }
            return current.value < floor
        }
    }

    nonisolated public enum WeekState: String, Equatable, Sendable {
        case met
        case missed
        /// The current week, not met yet.
        case open
    }

    nonisolated public struct Week: Equatable, Sendable {
        public var start: Date
        public var value: Double
        public var state: WeekState
    }

    nonisolated public struct WeeklyRow: Equatable, Sendable, Identifiable {
        public var goal: AthleteFocus.WeeklyGoal
        /// Oldest first, the current week last.
        public var weeks: [Week]

        public var id: AthleteFocus.WeeklyMeasure { goal.measure }
        public var metCount: Int { weeks.filter { $0.state == .met }.count }
        /// Past weeks only (the current one isn't decided yet).
        public var decidedCount: Int { weeks.filter { $0.state != .open }.count }
    }

    /// The lifts in the focus's order, then the bike.
    public var items: [Item]
    public var weekly: [WeeklyRow]

    public init(items: [Item], weekly: [WeeklyRow]) {
        self.items = items
        self.weekly = weekly
    }

    /// The bike's figures from one ride: the date and its best 20 minutes.
    nonisolated public struct RideMark: Equatable, Sendable {
        public var date: Date
        public var twentyMinutes: Int

        public init(date: Date, twentyMinutes: Int) {
            self.date = date
            self.twentyMinutes = twentyMinutes
        }
    }

    /// A lift's running 1RM estimate as of now (`OneRepMaxEstimate.Current`), reduced to what
    /// the standing shows.
    nonisolated public struct Estimate: Equatable, Sendable {
        public var value: Double
        /// Half the width of the spread, ± kg.
        public var band: Double
        /// The measured days of the last six weeks.
        public var sessions: Int
        public var lastMeasured: Date
        /// The estimate's highest state so far, with its day (issue #745): the lift's best.
        public var best: Mark?

        public init(value: Double, band: Double, sessions: Int, lastMeasured: Date, best: Mark? = nil) {
            self.value = value
            self.band = band
            self.sessions = sessions
            self.lastMeasured = lastMeasured
            self.best = best
        }

        public init(_ current: OneRepMaxEstimate.Current, best: Mark? = nil) {
            self.init(
                value: current.kilograms, band: current.band, sessions: current.supportDays,
                lastMeasured: current.lastMeasured, best: best
            )
        }

        /// The highest of `states` on or before the day of `now` (the earliest of equal ones);
        /// nil without one.
        public static func highest(
            of states: [OneRepMaxEstimate.State], now: Date, calendar: Calendar = .current
        ) -> Mark? {
            let today = calendar.startOfDay(for: now)
            return states
                .filter { $0.date <= today }
                .min { lhs, rhs in
                    lhs.kilograms != rhs.kilograms ? lhs.kilograms > rhs.kilograms : lhs.date < rhs.date
                }
                .map { Mark(value: $0.kilograms, date: $0.date) }
        }
    }

    /// Issue #748: the bike's running FTP estimate (`ThresholdEstimate.Current`) as the standing
    /// shows it, in 20-minute watts like the bike's other focus values.
    nonisolated public struct RideEstimate: Equatable, Sendable {
        /// `watts ÷ RideBests.thresholdShareOfTwentyMinutes`.
        public var value: Double
        /// Half the width of `low`…`high`, in the same 20-minute watts.
        public var band: Double
        /// The rides behind the line from the heart rate.
        public var sessions: Int
        /// The ride day an estimate carried over a gap comes from, else the newest ride with a
        /// counted steady segment.
        public var date: Date
        /// False for an estimate carried over a gap (issue #736).
        public var isRecent: Bool

        public init(value: Double, band: Double, sessions: Int, date: Date, isRecent: Bool) {
            self.value = value
            self.band = band
            self.sessions = sessions
            self.date = date
            self.isRecent = isRecent
        }

        /// The standing's estimate from `current`; `lastRide` is the newest ride with a counted
        /// steady segment on or before now (`ThresholdEstimate.Standing.rides`). nil while the
        /// heart rate doesn't place the FTP (no line, carried or not): the floor alone is only
        /// what was ridden.
        public init?(_ current: ThresholdEstimate.Current?, lastRide: Date?) {
            guard let current, let fromHeartRate = current.fromHeartRate,
                  let date = current.carriedFrom ?? lastRide
            else { return nil }
            let share = RideBests.thresholdShareOfTwentyMinutes
            self.init(
                value: Double(current.watts) / share, band: Double(current.high - current.low) / 2 / share,
                sessions: fromHeartRate.rides, date: date, isRecent: current.carriedFrom == nil
            )
        }
    }

    /// One week's counts (`TrainingLoad.Week` reduced to what the goals read).
    nonisolated public struct WeekCounts: Equatable, Sendable {
        public var start: Date
        public var rideSeconds: Double
        public var rideSessions: Int
        public var strengthSessions: Int

        public init(start: Date, rideSeconds: Double, rideSessions: Int, strengthSessions: Int) {
            self.start = start
            self.rideSeconds = rideSeconds
            self.rideSessions = rideSessions
            self.strengthSessions = strengthSessions
        }

        public func value(_ measure: AthleteFocus.WeeklyMeasure) -> Double {
            switch measure {
            case .rideHours: return rideSeconds / 3_600
            case .rideSessions: return Double(rideSessions)
            case .strengthSessions: return Double(strengthSessions)
            }
        }
    }

    /// The standing of `focus` (applied at `appliedAt`) as of `now`.
    /// - Parameters:
    ///   - liftSamples: per main lift, its estimated 1RMs outside deload weeks
    ///     (`ProgressTrend.samples`).
    ///   - liftEstimates: per main lift, its running estimate as of `now`; a lift without an
    ///     entry keeps the highest sample of the last six weeks as "now" and the highest sample
    ///     ever as "best". With an entry, its `best` (when set) is the lift's best.
    ///   - rides: every ride's best 20 minutes.
    ///   - rideEstimate: the running FTP estimate (issue #748); with it, the bike's "now". Its
    ///     "recent" and "best" stay the rides' best 20 minutes.
    ///   - weeks: the weeks of `TrainingLoad` (any order; missing weeks count as zero).
    ///   - calendar: the week calendar `weeks` were built with (`TrainingLoad.weekCalendar`).
    public static func standing( // swiftlint:disable:this function_parameter_count
        focus: AthleteFocus, appliedAt: Date,
        liftSamples: [UUID: [ProgressTrend.Sample]], liftEstimates: [UUID: Estimate] = [:],
        rides: [RideMark], rideEstimate: RideEstimate? = nil, weeks: [WeekCounts], now: Date, calendar: Calendar
    ) -> FocusStanding {
        // Issue #1146: an entry without its own `since` counts from the focus's start day.
        let start = focus.from ?? appliedAt
        var items = focus.lifts.map { lift -> Item in
            var result = item(
                .lift(lift.exerciseId), entry: lift.entry, appliedAt: start,
                samples: liftSamples[lift.exerciseId] ?? [], now: now
            )
            if let estimate = liftEstimates[lift.exerciseId] {
                result.current = Mark(value: estimate.value, date: estimate.lastMeasured)
                result.currentIsRecent = estimate.sessions > 0
                result.currentBand = estimate.band
                result.currentSessions = estimate.sessions
                if let best = estimate.best {
                    result.best = best
                }
            }
            return result
        }
        if let ride = focus.ride {
            let samples = rides.map { ProgressTrend.Sample(date: $0.date, value: Double($0.twentyMinutes)) }
            var result = item(.ride, entry: ride, appliedAt: start, samples: samples, now: now)
            if let rideEstimate {
                result.current = Mark(value: rideEstimate.value, date: rideEstimate.date)
                result.currentIsRecent = rideEstimate.isRecent
                result.currentBand = rideEstimate.band
                result.currentSessions = rideEstimate.sessions
            }
            items.append(result)
        }
        let window = lastWeeks(now: now, calendar: calendar, weeks: weeks)
        let currentStart = window.last?.start
        let weekly = focus.weekly.map { goal in
            WeeklyRow(goal: goal, weeks: window.map { week in
                let value = week.value(goal.measure)
                let state: WeekState
                if value >= goal.minimum - 1e-9 {
                    state = .met
                } else {
                    state = week.start == currentStart ? .open : .missed
                }
                return Week(start: week.start, value: value, state: state)
            })
        }
        return FocusStanding(items: items, weekly: weekly)
    }

    static func item(
        _ subject: Subject, entry: AthleteFocus.Entry, appliedAt: Date, samples: [ProgressTrend.Sample], now: Date
    ) -> Item {
        let past = samples.filter { $0.date <= now }
        let windowStart = now.addingTimeInterval(-Double(ProgressTrend.windowDays) * 86_400)
        let recent = past.filter { $0.date >= windowStart }
        let current = highest(recent) ?? past.max { $0.date < $1.date }.map { Mark(value: $0.value, date: $0.date) }
        return Item(
            subject: subject, entry: entry, since: entry.since ?? appliedAt,
            current: current, currentIsRecent: !recent.isEmpty, recent: highest(recent), best: highest(past)
        )
    }

    /// The highest sample (the earliest of equal ones, when it was first reached).
    private static func highest(_ samples: [ProgressTrend.Sample]) -> Mark? {
        samples
            .min { lhs, rhs in lhs.value != rhs.value ? lhs.value > rhs.value : lhs.date < rhs.date }
            .map { Mark(value: $0.value, date: $0.date) }
    }

    /// The last `weekCount` weeks up to the one holding `now`, oldest first, with their counts.
    static func lastWeeks(now: Date, calendar: Calendar, weeks: [WeekCounts]) -> [WeekCounts] {
        guard let current = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return [] }
        let byStart = Dictionary(weeks.map { ($0.start, $0) }, uniquingKeysWith: { first, _ in first })
        return (0..<weekCount).reversed().compactMap { back -> WeekCounts? in
            guard let start = calendar.date(byAdding: .weekOfYear, value: -back, to: current) else { return nil }
            return byStart[start] ?? WeekCounts(start: start, rideSeconds: 0, rideSessions: 0, strengthSessions: 0)
        }
    }
}

nonisolated extension FocusStanding.WeekCounts {
    public init(_ week: TrainingLoad.Week) {
        self.init(
            start: week.start, rideSeconds: week.rideSeconds, rideSessions: week.rideSessions,
            strengthSessions: week.strengthSessions
        )
    }
}

extension FocusStanding {
    /// The standing of `version` from the Progress tab's figures: the lifts' samples
    /// (`ProgressTrend.liftSamples`), the training-load overview (its rides' bests and weeks) and
    /// the running FTP estimate (issue #748).
    @MainActor
    public static func standing(
        of version: AthleteFocusHistory.Version, liftSamples: [UUID: [ProgressTrend.Sample]],
        liftEstimates: [UUID: Estimate] = [:], rideEstimate: RideEstimate? = nil,
        load: TrainingLoad.Overview, now: Date = Date(), calendar: Calendar = TrainingLoad.weekCalendar
    ) -> FocusStanding {
        standing(
            focus: version.focus, appliedAt: version.appliedAt, liftSamples: liftSamples,
            liftEstimates: liftEstimates,
            rides: load.rideBests.compactMap { best in
                best.twentyMinutes.map { RideMark(date: best.date, twentyMinutes: $0) }
            },
            rideEstimate: rideEstimate,
            weeks: load.weeks.map(WeekCounts.init), now: now, calendar: calendar
        )
    }
}

extension FocusStanding {
    /// The running estimate of each of `lifts` that has one, as of `now` (issue #708), read with
    /// the athlete's `curves` (issue #734), with its highest state as the best (issue #745).
    @MainActor
    public static func liftEstimates(
        _ lifts: [Exercise], curves: LoadCurves = .standard, now: Date = Date(), calendar: Calendar = .current
    ) -> [UUID: Estimate] {
        liftEstimates(
            states: ProgressTrend.liftStates(lifts: lifts, curves: curves, calendar: calendar),
            now: now, calendar: calendar
        )
    }

    /// The same from the lifts' states already worked out (`ProgressTrend.liftStates`).
    nonisolated public static func liftEstimates(
        states: [UUID: [OneRepMaxEstimate.State]], now: Date = Date(), calendar: Calendar = .current
    ) -> [UUID: Estimate] {
        var result: [UUID: Estimate] = [:]
        for (id, history) in states {
            guard let current = OneRepMaxEstimate.current(history, now: now, calendar: calendar) else { continue }
            result[id] = Estimate(current, best: Estimate.highest(of: history, now: now, calendar: calendar))
        }
        return result
    }
}

extension FocusStanding.RideEstimate {
    /// The bike's estimate from the standing of the running FTP estimate (issue #748).
    @MainActor
    public init?(_ standing: ThresholdEstimate.Standing) {
        self.init(standing.current, lastRide: standing.rides.last?.date)
    }
}
