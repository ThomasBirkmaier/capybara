import Foundation

/// Reads the sessions of issue #594's training load from the models: the own profile's strength
/// days and ridden days, and every imported ride (`ExternalActivity` of a cycling sport). Other
/// imported sports don't count yet. Main-actor, since it reads `@Model` objects.
@MainActor public extension TrainingLoad {

    /// Everything the Progress tab, its detail page and the Claude export show.
    struct Overview {
        public var sessions: [Session]
        public var days: [Day]
        public var weeks: [Week]
        /// The started training blocks, oldest first.
        public var blocks: [BlockWindow]
        public var figures: [BlockFigures]
        /// Issue #658: every ride's 5- and 20-minute bests (own and imported), for the focus card.
        public var rideBests: [RideBest] = []

        /// The curve's last day (today).
        public var today: Day? { days.last }
    }

    /// The overview of the own profile's training up to `now`. `blocks` may hold every profile's
    /// blocks; only the own ones (`profile`) count. `exercises` and `snapshots` are the profile's
    /// library and 1RM snapshots (strain factors and the deload guess).
    static func overview(
        profile: AthleteProfile?, blocks: [TrainingBlock], activities: [ExternalActivity],
        exercises: [Exercise], snapshots: [StrengthSnapshot], now: Date = Date(),
        calendar: Calendar = TrainingLoad.weekCalendar
    ) -> Overview {
        let ownBlocks = blocks.filter { $0.profile?.id == profile?.id }
        let rides = activities.filter(\.sport.isCycling)
        let sessions = self.sessions(profile: profile, blocks: ownBlocks, rides: rides, exercises: exercises)
            .filter { $0.date <= now }
        let days = self.days(sessions, now: now, calendar: calendar)
        let weeks = self.weeks(days: days, sessions: sessions, calendar: calendar)
        let windows = blockWindows(ownBlocks, exercises: exercises, snapshots: snapshots, now: now, calendar: calendar)
        let bests = rideBests(blocks: ownBlocks, rides: rides).filter { $0.date <= now }
        let figures = blockFigures(windows, sessions: sessions, bests: bests)
        return Overview(
            sessions: sessions, days: days, weeks: weeks, blocks: windows, figures: figures,
            rideBests: bests
        )
    }

    // MARK: - Sessions

    /// Every session of `blocks` (one profile's) and `rides`, oldest first.
    static func sessions(
        profile: AthleteProfile?, blocks: [TrainingBlock], rides: [ExternalActivity], exercises: [Exercise]
    ) -> [Session] {
        let days = blocks.flatMap(\.allDays)
        let rideDays = days.filter { $0.isCycling && $0.status == .completed && $0.rideResult != nil }
        // Issue #631: every ride with the FTP, LTHR and maximum heart rate of its day.
        let timeline = PowerProfileTimeline(profile: profile, days: rideDays, activities: rides)
        // Issue #1116 (review F5): a ride logged by hand whose recording was imported counts once,
        // as the import, which holds what was measured.
        let logs = rideDays.filter(\.isHandLoggedRide).compactMap { day in
            day.rideResult.map { HandLoggedRide.Log(id: day.id, start: $0.startedAt, seconds: $0.durationSeconds) }
        }
        let imported = logs.isEmpty ? [] : rides.map {
            HandLoggedRide.Import(id: $0.id, start: $0.startDate, seconds: $0.elapsedSeconds, sport: $0.sport)
        }
        let counted = HandLoggedRide.coveredLogs(logs, imports: imported)
        var sessions: [Session] = []
        for day in days {
            if day.isCycling {
                if !counted.contains(day.id), let session = rideSession(day, timeline: timeline) {
                    sessions.append(session)
                }
            } else if let session = strengthSession(day, exercises: exercises) {
                sessions.append(session)
            }
        }
        sessions += rides.compactMap { rideSession($0, timeline: timeline) }
        return sessions.sorted { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }
    }

    /// A strength day with at least one performed set of a lifting exercise: mean RPE of its rated
    /// working sets × its stopwatch minutes ÷ 6. Without a rated set RPE `defaultStrengthRPE`,
    /// without stopwatch time `fallbackSecondsPerSet` per performed set; so does a day whose
    /// stopwatch ran less than `minimumStopwatchSecondsPerSet` per set, since its sets were entered
    /// afterwards and the stopwatch only timed the typing. A skipped day doesn't
    /// count, whatever was logged on it, like everywhere else in the statistics; a day still
    /// being trained (planned, with sets) does.
    static func strengthSession(_ day: TrainingDay, exercises: [Exercise]) -> Session? {
        guard day.status != .skipped else { return nil }
        var setCount = 0
        var rpes: [Double] = []
        var strain = 0.0
        for slot in day.sortedExercises {
            guard let metric = slot.effectiveExercise, Strain.bearsStrain(metric.kind) else { continue }
            let sets = slot.performedSets
            setCount += sets.count
            rpes += sets.compactMap(\.rpe)
            if metric.target == .reps, let factor = Strain.effectiveFactor(for: metric, allMetrics: exercises) {
                strain += sets.reduce(0) { sum, set in
                    sum + Strain.setStrain(factor: factor, reps: set.reps, rpe: set.rpe ?? defaultStrengthRPE)
                }
            }
        }
        guard setCount > 0 else { return nil }
        let rpe = rpes.isEmpty ? defaultStrengthRPE : rpes.reduce(0, +) / Double(rpes.count)
        let stopwatch = day.durationSeconds ?? 0
        let timed = stopwatch >= Double(setCount) * minimumStopwatchSecondsPerSet
        let seconds = min(timed ? stopwatch : Double(setCount) * fallbackSecondsPerSet, maxStrengthSeconds)
        return Session(
            id: day.id, date: day.startedAt ?? day.date, kind: .strength, method: .sessionRPE,
            seconds: seconds, load: rpeLoad(seconds: seconds, rpe: rpe), strain: strain
        )
    }

    /// A ridden day, with the values it was ridden with, the rest from its day.
    internal static func rideSession(_ day: TrainingDay, timeline: PowerProfileTimeline) -> Session? {
        guard day.status == .completed, let result = day.rideResult, result.durationSeconds > 0 else { return nil }
        let date = RideHistory.riddenAt(day)
        let values = timeline.profile(for: day).profile
        let figures = rideLoad(
            seconds: result.durationSeconds,
            normalizedPower: result.normalizedPower ?? result.avgPower,
            thresholdWatts: values.value(.threshold),
            averageHeartRate: result.avgHeartRate,
            maxHeartRate: values.value(.maxHeartRate),
            thresholdHeartRate: values.value(.thresholdHeartRate),
            rpe: result.rpe
        )
        return Session(
            id: day.id, date: date, kind: .ride, method: figures.method, seconds: result.durationSeconds,
            load: figures.load
        )
    }

    /// An imported ride, with the values of its day.
    internal static func rideSession(_ activity: ExternalActivity, timeline: PowerProfileTimeline) -> Session? {
        let seconds = activity.movingSeconds ?? activity.elapsedSeconds
        guard seconds > 0 else { return nil }
        let power = RideFigureCache.figures(of: activity).normalizedPower ?? activity.averagePower.map(Double.init)
        let values = timeline.profile(at: activity.startDate).profile
        let figures = rideLoad(
            seconds: seconds,
            normalizedPower: power,
            thresholdWatts: values.value(.threshold),
            averageHeartRate: activity.averageHeartRate.map(Double.init),
            maxHeartRate: values.value(.maxHeartRate),
            thresholdHeartRate: values.value(.thresholdHeartRate),
            rpe: nil
        )
        return Session(
            id: activity.id, date: activity.startDate, kind: .ride, method: figures.method, seconds: seconds,
            load: figures.load, imported: true
        )
    }

    // MARK: - Blocks

    /// The own training blocks that have started, oldest first: from the first day to the end of
    /// the last one, or `now` while it runs, with their deload weeks. A block that has ended
    /// (closed, or left open when a later block started) ends after its last trained or skipped
    /// day, as its ring counts it (`BlockOutcome`), so the days it never reached don't take in the
    /// next block's sessions (review 54); its deload weeks are cut there too. The hidden container
    /// for the Ride tab's free rides isn't a block.
    /// A block that has begun, with the start of its first day and its last day's date.
    private struct StartedBlock {
        let block: TrainingBlock
        let start: Date
        let last: Date
    }

    static func blockWindows(
        _ blocks: [TrainingBlock], exercises: [Exercise], snapshots: [StrengthSnapshot], now: Date,
        calendar: Calendar
    ) -> [BlockWindow] {
        let inputs = InterchangeWeeklySeries.Inputs(exercises: exercises, snapshots: snapshots)
        let started = blocks
            .filter { !$0.holdsFreeRides }
            .compactMap { block -> StartedBlock? in
                let dates = block.allDays.map(\.date)
                guard let first = dates.min(), let last = dates.max() else { return nil }
                let start = calendar.startOfDay(for: first)
                guard start <= now else { return nil }
                return StartedBlock(block: block, start: start, last: last)
            }
        return started
            .map { entry -> BlockWindow in
                let block = entry.block, start = entry.start, last = entry.last
                let superseded = started.contains { $0.start > start && $0.block.id != block.id }
                let hasEnded = superseded || BlockLifecycle.isClosed(block.lifecycleCandidate)
                let reached = hasEnded
                    ? block.allDays.filter { $0.status != .planned }.map(\.date).max() ?? start
                    : last
                let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: reached)) ?? reached
                let weeks = InterchangeWeeklySeries.markDeloads(
                    InterchangeWeeklySeries.cycleWeeks(of: block), inputs: inputs
                )
                let deloads = weeks.filter(\.isDeload).compactMap { week -> DateInterval? in
                    guard let lastDay = week.days.map(\.date).max() else { return nil }
                    let weekStart = calendar.startOfDay(for: week.start)
                    guard weekStart < end else { return nil }
                    let weekEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: lastDay))
                        ?? lastDay
                    return DateInterval(start: weekStart, end: min(end, max(weekStart, weekEnd)))
                }
                return BlockWindow(
                    id: block.id, name: block.name, start: start, end: min(end, max(now, start)),
                    deloads: deloads
                )
            }
            .sorted { ($0.start, $0.id.uuidString) < ($1.start, $1.id.uuidString) }
    }

    /// The 5- and 20-minute bests of every ridden day of `blocks` and every imported ride.
    static func rideBests(blocks: [TrainingBlock], rides: [ExternalActivity]) -> [RideBest] {
        let trained = blocks.flatMap(\.allDays)
            .filter { $0.isCycling && $0.status == .completed && $0.rideResult != nil }
            .compactMap { day -> RideBest? in
                let figures = RideFigureCache.figures(of: day)
                guard figures.fiveMinutes != nil || figures.twentyMinutes != nil else { return nil }
                return RideBest(
                    date: RideHistory.riddenAt(day), fiveMinutes: figures.fiveMinutes,
                    twentyMinutes: figures.twentyMinutes
                )
            }
        let imported = rides.compactMap { activity -> RideBest? in
            let figures = RideFigureCache.figures(of: activity)
            guard figures.fiveMinutes != nil || figures.twentyMinutes != nil else { return nil }
            return RideBest(
                date: activity.startDate, fiveMinutes: figures.fiveMinutes, twentyMinutes: figures.twentyMinutes
            )
        }
        return trained + imported
    }
}

// MARK: - Figures from the per-second series

/// Normalized power, the 5- and 20-minute bests and, for estimating the profile of the ride's time
/// (issue #631), the best 20-minute heart rate and the held maximum of a ride, from its
/// per-second series. Decoding
/// a series is the expensive part, and an imported activity never changes, so the figures are kept
/// per activity for the app's lifetime; a ridden day's are kept by its result's start, end and
/// duration (read without touching the recording), since a reopened ride can be recorded again.
@MainActor enum RideFigureCache {
    struct Figures: Equatable {
        var normalizedPower: Double?
        var fiveMinutes: Int?
        var twentyMinutes: Int?
        /// The highest mean heart rate over 20 minutes.
        var twentyMinuteHeartRate: Int?
        /// The highest heart rate held for `RideBests.heartRateHold` seconds.
        var maxHeartRate: Int?
        /// Issue #712: the stretches at an even power with their heart rate.
        var steady: [SteadySegment] = []
    }

    private struct DayKey: Hashable {
        var id: UUID
        var startedAt: Date?
        var finishedAt: Date?
        var seconds: Double?
    }

    private static var days: [DayKey: Figures] = [:]

    static func figures(of activity: ExternalActivity) -> Figures {
        // Performance review H3: worked out once and stored, the same rules as below. Without a
        // stored one yet, the fingerprint made once for all three caches (code review E7).
        let fingerprint = activity.fingerprint ?? RideFingerprintMemo.fingerprint(of: activity)
        return Figures(
            normalizedPower: fingerprint.normalizedPower, fiveMinutes: fingerprint.fiveMinutes,
            twentyMinutes: fingerprint.twentyMinutes, twentyMinuteHeartRate: fingerprint.twentyMinuteHeartRate,
            maxHeartRate: fingerprint.maxHeartRate, steady: fingerprint.steady ?? []
        )
    }

    static func figures(of day: TrainingDay) -> Figures {
        let result = day.rideResult
        let key = DayKey(
            id: day.id, startedAt: result?.startedAt, finishedAt: result?.finishedAt, seconds: result?.durationSeconds
        )
        if let cached = days[key] { return cached }
        let computed = day.rideSamplesReadOnce.map { figures(power: $0.power, heartRate: $0.heartRate) } ?? Figures()
        days[key] = computed
        return computed
    }

    /// A second without power counts as 0 W for the bests (like `RideBests`); normalized power
    /// leaves the gaps out (like `RideMetrics`). A second without heart rate counts as 0 bpm for
    /// the 20-minute heart rate, so a strap that drops out never makes it higher.
    static func figures(power: [Int?], heartRate: [Int?] = []) -> Figures {
        var result = Figures()
        if power.contains(where: { $0 != nil }) {
            let filled = power.map { $0 ?? 0 }
            result.normalizedPower = RideMetrics.normalizedPower(power.compactMap { $0 })
            result.fiveMinutes = RideBests.bestMean(filled, window: 300)
            result.twentyMinutes = RideBests.bestMean(filled, window: 1_200)
        }
        if heartRate.contains(where: { $0 != nil }) {
            result.twentyMinuteHeartRate = RideBests.bestMean(heartRate.map { $0 ?? 0 }, window: 1_200)
            result.maxHeartRate = RideBests.heldMaximum(heartRate, seconds: RideBests.heartRateHold)
            result.steady = SteadySegments.find(power: power, heartRate: heartRate)
        }
        return result
    }
}
