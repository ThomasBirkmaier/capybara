import Foundation

/// The RPO 1-12 test (issue #946): a free 1-minute all-out effort ("RPO 1"), an easy recovery,
/// then a free 12-minute all-out effort ("RPO 12"). The FTP is the 12-minute power minus 5 % of
/// the 1-minute power (Brambilla, GCN Italia 2019; Gotti et al., Int J Sports Med 2026,
/// doi 10.1055/a-2974-4845). The 5 % are empirical, and the limits of the checks below are the
/// coach's heuristics, not the study's.
///
/// A finished, recorded ride is a test when its segments hold exactly one free 60 s segment named
/// "RPO 1" and after it exactly one free 720 s segment named "RPO 12" (letter case and surrounding
/// spaces ignored), whatever template it came from. Nothing is stored: a ride is evaluated again
/// whenever it is shown, and nothing changes the profile until the athlete applies the FTP.
///
/// Each effort runs from its ridden start to its ridden end (`RideAnalysis.spans`, the segments'
/// real seconds, so an effort skipped early (#828) shows its real length). Its power is the mean
/// over those seconds with a second without power counting as 0 W, never a weighted power.
nonisolated public enum RecordPowerTest {

    static let oneMinuteName = "rpo 1"
    static let twelveMinuteName = "rpo 12"
    static let oneMinuteSeconds = 60
    static let twelveMinuteSeconds = 720
    /// FTP = RPO 12 − this share of RPO 1.
    public static let oneMinuteDeduction = 0.05

    /// Hard checks (no FTP). An effort must reach this share of its planned seconds.
    static let minimumRiddenShare = 0.95
    /// An effort may lack power in at most this share of its seconds.
    static let maximumMissingShare = 0.05
    /// Seconds at each end of an effort whose ERG flag doesn't count: as long as a reading stays
    /// fresh (`RideLiveReadings.staleAfter`), the span a late tick can fill.
    static let ergEdgeSeconds = 3
    /// "RPO 12" may stand still at 0 W for at most this many seconds in a row.
    static let maximumStopSeconds = 10
    /// RPO 1 must be more than this multiple of RPO 12, or the minute wasn't all-out.
    static let minimumAllOutRatio = 1.2
    /// The ride between the efforts may average at most this share of the start FTP.
    static let maximumRecoveryShare = 0.7

    /// Hints (FTP still offered).
    static let overpacingStartShare = 1.15
    static let overpacingEndShare = 0.95
    static let underpacingEndShare = 1.10
    static let underpacingLastMinuteLead = 1.05
    static let farFromFTPShare = 0.08
    static let fittingRatios = 1.4...3.0
    /// The days before the test whose rides tell the usual power source.
    public static let usualSourceDays = 84
    /// The last seconds of "RPO 12" whose heart rate is shown.
    static let heartRateSeconds = 480

    /// One of the two efforts.
    nonisolated public enum Effort: Sendable, Equatable {
        case oneMinute, twelveMinutes
    }

    /// Why a test gets no FTP.
    nonisolated public enum Failure: Sendable, Equatable {
        /// The effort was ridden shorter than 95 % of its planned seconds.
        case tooShort(Effort, seconds: Int)
        /// The effort lacks power in more than 5 % of its seconds.
        case missingPower(Effort)
        /// The trainer held an ERG target in at least one of the effort's seconds.
        case erg(Effort)
        /// The ride was paused inside the effort.
        case paused(Effort)
        /// "RPO 12" stood at 0 W for more than 10 seconds in a row.
        case stopped(seconds: Int)
        /// RPO 1 is at most 1.2 × RPO 12.
        case notAllOut
        /// The ride between the efforts averaged more than 70 % of the start FTP.
        case hardRecovery(watts: Int, startFTP: Int)
    }

    /// A doubt about a valid test, in the order they are shown.
    nonisolated public enum Hint: Sendable, Equatable {
        /// "RPO 12" started too hard and faded: the FTP is probably a little higher.
        case startedTooHard
        /// "RPO 12" ended strongest: power was left over.
        case powerLeftOver
        /// The last 15 s of "RPO 1" were stronger than its first 15 s.
        case minuteNotFromStart
        /// The FTP is more than 8 % off the FTP the ride started with.
        case farFromFTP(percent: Int, startFTP: Int)
        /// RPO 1 / RPO 12 lies outside 1.4–3.0.
        case effortsDontFit
        /// The power came from another source than most rides of the 84 days before.
        case otherPowerSource(RideSensorSource)
    }

    nonisolated public struct Evaluation: Sendable, Equatable {
        /// Mean power of each effort, W, rounded.
        public var oneMinute: Int
        public var twelveMinutes: Int
        /// The FTP; nil when `failure` says why not.
        public var ftp: Int?
        public var failure: Failure?
        public var hints: [Hint]
        /// "RPO 12" minute by minute, W; a minute not ridden to its end is left out.
        public var minutes: [Int]
        /// Mean heart rate over the last 480 s of "RPO 12"; nil without heart rate.
        public var lastMinutesHeartRate: Int?
        /// Two-point critical power, W, and W′, J, from the two efforts: information only.
        public var criticalPower: Int
        public var wPrime: Int
        /// The FTP the ride started with, what the checks compare against; nil without one.
        public var startFTP: Int?

        /// The FTP's change against `startFTP` in whole percent; nil without either.
        public var changePercent: Int? {
            guard let ftp, let startFTP, startFTP > 0 else { return nil }
            return Int((Double(ftp - startFTP) / Double(startFTP) * 100).rounded())
        }
    }

    // MARK: - Recognising a test

    /// The indices of "RPO 1" and "RPO 12" in `planned`; nil when the segments are no test.
    public static func efforts(in planned: [RideSegment]) -> (oneMinute: Int, twelveMinutes: Int)? {
        let names = planned.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let ones = names.indices.filter { names[$0] == oneMinuteName }
        let twelves = names.indices.filter { names[$0] == twelveMinuteName }
        guard ones.count == 1, twelves.count == 1, let one = ones.first, let twelve = twelves.first,
              one < twelve,
              planned[one].mode == .free, planned[one].seconds == oneMinuteSeconds,
              planned[twelve].mode == .free, planned[twelve].seconds == twelveMinuteSeconds
        else { return nil }
        return (one, twelve)
    }

    // MARK: - Evaluating a day

    /// The evaluation of a finished, recorded test ride; nil for any other day. `history` gives
    /// the start FTP when the ride kept no profile of its own; `days` the usual power source.
    @MainActor
    public static func evaluate(
        _ day: TrainingDay, history: PowerProfileHistory?, days: [TrainingDay], calendar: Calendar = .current
    ) -> Evaluation? {
        guard day.status == .completed, let result = day.rideResult, let samples = day.rideSamples,
              samples.hasValues
        else { return nil }
        let riddenAt = RideHistory.riddenAt(day)
        let startFTP = day.rideScaling?.profile?.watts(for: .threshold)
            ?? history.flatMap { thresholdBefore(riddenAt, in: $0, calendar: calendar) }
        let usual = usualPowerSource(
            before: riddenAt,
            rides: days.filter { $0.id != day.id && RideHistory.sameAthlete(day, $0) && $0.status == .completed }
                .compactMap { other in
                    other.rideResult.map { (date: RideHistory.riddenAt(other), source: $0.powerSource) }
                },
            calendar: calendar
        )
        return evaluate(
            planned: day.effectiveRideSegments, result: result, samples: samples, startFTP: startFTP,
            usualPowerSource: usual
        )
    }

    /// The FTP of the newest history entry that began before `date`'s day. Applying a value merges it
    /// into an entry of the same day (`PowerProfileHistory.adding`), so no entry of the ride's day
    /// counts: the checks keep comparing against the FTP before the test, not the one it applied.
    public static func thresholdBefore(
        _ date: Date, in history: PowerProfileHistory, calendar: Calendar = .current
    ) -> Int? {
        let dayStart = calendar.startOfDay(for: date)
        return history.entries.last { $0.validFrom < dayStart && $0.values.watts(for: .threshold) != nil }?
            .values.watts(for: .threshold)
    }

    /// The power source most recorded rides of the `usualSourceDays` before `date` used; nil
    /// without one or on a tie.
    public static func usualPowerSource(
        before date: Date, rides: [(date: Date, source: RideSensorSource?)], calendar: Calendar = .current
    ) -> RideSensorSource? {
        guard let start = calendar.date(byAdding: .day, value: -usualSourceDays, to: date) else { return nil }
        var counts: [RideSensorSource: Int] = [:]
        for ride in rides where ride.date >= start && ride.date < date {
            if let source = ride.source { counts[source, default: 0] += 1 }
        }
        let sorted = counts.sorted { $0.value > $1.value }
        guard let first = sorted.first else { return nil }
        if sorted.count > 1, sorted[1].value == first.value { return nil }
        return first.key
    }

    // MARK: - Evaluating a recording

    /// One effort as ridden: its seconds on the ride's clock and its index in the plan.
    nonisolated struct RiddenEffort {
        var effort: Effort
        var range: Range<Int>
        var index: Int
        var plannedSeconds: Int
    }

    /// The evaluation of a ride with `planned` segments, its `result` and its 1 Hz `samples`; nil
    /// when the segments are no test or neither effort was reached.
    public static func evaluate(
        planned: [RideSegment], result: RideResult, samples: RideSamples, startFTP: Int?,
        usualPowerSource: RideSensorSource?
    ) -> Evaluation? {
        guard let indices = efforts(in: planned) else { return nil }
        let spans = RideAnalysis.spans(result)
        let range = { (index: Int) -> Range<Int> in
            spans.first { $0.index == index }.map { Int($0.start)..<Int($0.end) } ?? 0..<0
        }
        let one = RiddenEffort(
            effort: .oneMinute, range: range(indices.oneMinute), index: indices.oneMinute,
            plannedSeconds: oneMinuteSeconds
        )
        let twelve = RiddenEffort(
            effort: .twelveMinutes, range: range(indices.twelveMinutes), index: indices.twelveMinutes,
            plannedSeconds: twelveMinuteSeconds
        )
        guard !one.range.isEmpty || !twelve.range.isEmpty else { return nil }

        let watts = { (second: Int) -> Int in samples.power.indices.contains(second) ? samples.power[second] ?? 0 : 0 }
        let twelveMean = mean(twelve.range, watts)
        var evaluation = measure(one: one, twelve: twelve, twelveMean: twelveMean, samples: samples, watts: watts)
        evaluation.startFTP = startFTP
        evaluation.failure = recordingFailure([one, twelve], result: result, samples: samples, watts: watts)
            ?? effortFailure(
                evaluation, recovery: one.range.upperBound..<max(one.range.upperBound, twelve.range.lowerBound),
                watts: watts
            )
        guard evaluation.failure == nil else { return evaluation }
        let ftp = Int((Double(evaluation.twelveMinutes) - oneMinuteDeduction * Double(evaluation.oneMinute)).rounded())
        evaluation.ftp = ftp
        let pacing = pacingHints(twelve: twelve.range, mean: twelveMean, minutes: evaluation.minutes, watts: watts)
        let values = valueHints(
            evaluation, oneMinute: one.range, watts: watts, source: result.powerSource, usualSource: usualPowerSource
        )
        evaluation.hints = pacing + values
        return evaluation
    }

    /// The figures of the two efforts, before any check.
    private static func measure(
        one: RiddenEffort, twelve: RiddenEffort, twelveMean: Double, samples: RideSamples, watts: (Int) -> Int
    ) -> Evaluation {
        let oneMinute = Int(mean(one.range, watts).rounded())
        let twelveMinutes = Int(twelveMean.rounded())
        let shortSeconds = Double(oneMinuteSeconds)
        let longSeconds = Double(twelveMinuteSeconds)
        let wPrime = Double(oneMinute - twelveMinutes) * shortSeconds * longSeconds / (longSeconds - shortSeconds)
        let criticalPower = (Double(twelveMinutes) * longSeconds - Double(oneMinute) * shortSeconds)
            / (longSeconds - shortSeconds)
        let end = twelve.range.upperBound
        let lastMinutes = max(twelve.range.lowerBound, end - heartRateSeconds)..<end
        return Evaluation(
            oneMinute: oneMinute, twelveMinutes: twelveMinutes, ftp: nil, failure: nil, hints: [],
            minutes: minuteMeans(twelve.range, watts), lastMinutesHeartRate: heartRate(lastMinutes, samples),
            criticalPower: Int(criticalPower.rounded()), wPrime: Int(wPrime.rounded()), startFTP: nil
        )
    }

    /// A failure of how the efforts were recorded: too short, without power, in ERG, paused, stopped.
    private static func recordingFailure(
        _ efforts: [RiddenEffort], result: RideResult, samples: RideSamples, watts: (Int) -> Int
    ) -> Failure? {
        for ridden in efforts where Double(ridden.range.count) < minimumRiddenShare * Double(ridden.plannedSeconds) {
            return .tooShort(ridden.effort, seconds: ridden.range.count)
        }
        for ridden in efforts {
            let missing = ridden.range.filter { !samples.power.indices.contains($0) || samples.power[$0] == nil }.count
            if Double(missing) > maximumMissingShare * Double(ridden.range.count) {
                return .missingPower(ridden.effort)
            }
        }
        for ridden in efforts where ranInERG(ridden, result: result, samples: samples) {
            return .erg(ridden.effort)
        }
        for ridden in efforts {
            let range = ridden.range
            let paused = (result.pauses ?? []).contains { pause in
                pause.start > Double(range.lowerBound) && pause.start < Double(range.upperBound)
            }
            if paused { return .paused(ridden.effort) }
        }
        let stop = efforts.last.map { longestZeroRun($0.range, watts) } ?? 0
        return stop > maximumStopSeconds ? .stopped(seconds: stop) : nil
    }

    /// Whether the trainer held an ERG target inside the effort. The recorder fills seconds a late
    /// tick skipped with the trainer's state at that tick, so the `ergEdgeSeconds` at each end of
    /// the effort, where the ERG segment before or after it may show, don't count. A recording
    /// without ERG flags (from before #450) falls back to the segment's `modeUsed`.
    private static func ranInERG(_ ridden: RiddenEffort, result: RideResult, samples: RideSamples) -> Bool {
        let range = ridden.range
        let flags = range.compactMap { samples.erg.indices.contains($0) ? samples.erg[$0] : nil }
        guard !flags.isEmpty else {
            let mode = result.segments.first { $0.index == ridden.index }?.modeUsed
            return mode == .erg || mode == .mixed
        }
        let first = range.lowerBound + ergEdgeSeconds
        let inner = first..<max(first, range.upperBound - ergEdgeSeconds)
        return inner.contains { samples.erg.indices.contains($0) && samples.erg[$0] == true }
    }

    /// A failure of the efforts themselves: the minute wasn't all-out, or the recovery too hard.
    private static func effortFailure(_ evaluation: Evaluation, recovery: Range<Int>, watts: (Int) -> Int) -> Failure? {
        if Double(evaluation.oneMinute) <= minimumAllOutRatio * Double(evaluation.twelveMinutes) { return .notAllOut }
        guard let startFTP = evaluation.startFTP, startFTP > 0, !recovery.isEmpty else { return nil }
        let recoveryMean = mean(recovery, watts)
        guard recoveryMean > maximumRecoveryShare * Double(startFTP) else { return nil }
        return .hardRecovery(watts: Int(recoveryMean.rounded()), startFTP: startFTP)
    }

    /// Over- or underpacing of "RPO 12", never both.
    private static func pacingHints(
        twelve: Range<Int>, mean twelveMean: Double, minutes: [Int], watts: (Int) -> Int
    ) -> [Hint] {
        guard twelveMean > 0 else { return [] }
        let first = mean(twelve.lowerBound..<min(twelve.upperBound, twelve.lowerBound + 120), watts)
        let lastFour = mean(max(twelve.lowerBound, twelve.upperBound - 240)..<twelve.upperBound, watts)
        if first > overpacingStartShare * twelveMean, lastFour < overpacingEndShare * twelveMean {
            return [.startedTooHard]
        }
        let lastTwo = mean(max(twelve.lowerBound, twelve.upperBound - 120)..<twelve.upperBound, watts)
        var lastMinuteLeads = false
        if minutes.count >= 2, let last = minutes.last, let best = minutes.dropLast().max() {
            lastMinuteLeads = Double(last) >= underpacingLastMinuteLead * Double(best)
        }
        return lastTwo > underpacingEndShare * twelveMean || lastMinuteLeads ? [.powerLeftOver] : []
    }

    /// The hints about the minute's start, the FTP's distance, the ratio and the power source.
    private static func valueHints(
        _ evaluation: Evaluation, oneMinute one: Range<Int>, watts: (Int) -> Int, source: RideSensorSource?,
        usualSource: RideSensorSource?
    ) -> [Hint] {
        var hints: [Hint] = []
        let opening = mean(one.lowerBound..<min(one.upperBound, one.lowerBound + 15), watts)
        let closing = mean(max(one.lowerBound, one.upperBound - 15)..<one.upperBound, watts)
        if closing > opening { hints.append(.minuteNotFromStart) }
        if let ftp = evaluation.ftp, let startFTP = evaluation.startFTP, startFTP > 0 {
            let change = Double(ftp - startFTP) / Double(startFTP)
            if abs(change) > farFromFTPShare {
                hints.append(.farFromFTP(percent: Int((change * 100).rounded()), startFTP: startFTP))
            }
        }
        if evaluation.twelveMinutes > 0,
           !fittingRatios.contains(Double(evaluation.oneMinute) / Double(evaluation.twelveMinutes)) {
            hints.append(.effortsDontFit)
        }
        if let source, let usualSource, source != usualSource { hints.append(.otherPowerSource(source)) }
        return hints
    }

    // MARK: - Applying

    /// Whether the athlete can apply `evaluation`'s FTP: a valid test on the own training, while the
    /// profile's test date isn't later than the ride and the FTP isn't applied yet.
    public static func canApply(
        _ evaluation: Evaluation, isOwnTraining: Bool, profile: PowerProfile?, riddenAt: Date
    ) -> Bool {
        guard isOwnTraining, evaluation.ftp != nil, let profile else { return false }
        if let testedAt = profile.testedAt, testedAt > riddenAt { return false }
        return !isApplied(evaluation, profile: profile, riddenAt: riddenAt)
    }

    /// The profile holds the test's FTP from the ride on.
    public static func isApplied(_ evaluation: Evaluation, profile: PowerProfile?, riddenAt: Date) -> Bool {
        guard let ftp = evaluation.ftp, let profile, profile.watts(for: .threshold) == ftp,
              let testedAt = profile.testedAt
        else { return false }
        return testedAt >= riddenAt
    }

    /// `profile` with the test's FTP, also a lower one; the test date moves to the ride's start
    /// (never back), as an applied best's does (`RideBests.apply`).
    public static func apply(_ evaluation: Evaluation, to profile: PowerProfile, riddenAt: Date) -> PowerProfile {
        var updated = profile
        guard let ftp = evaluation.ftp else { return updated }
        updated.thresholdWatts = ftp
        updated.testedAt = max(profile.testedAt ?? riddenAt, riddenAt)
        return updated
    }

    // MARK: - Helpers

    private static func mean(_ range: Range<Int>, _ watts: (Int) -> Int) -> Double {
        guard !range.isEmpty else { return 0 }
        return Double(range.reduce(0) { $0 + watts($1) }) / Double(range.count)
    }

    private static func minuteMeans(_ range: Range<Int>, _ watts: (Int) -> Int) -> [Int] {
        stride(from: range.lowerBound, to: range.upperBound, by: 60).compactMap { start in
            let end = start + 60
            guard end <= range.upperBound else { return nil }
            return Int(mean(start..<end, watts).rounded())
        }
    }

    private static func longestZeroRun(_ range: Range<Int>, _ watts: (Int) -> Int) -> Int {
        var longest = 0
        var run = 0
        for second in range {
            run = watts(second) == 0 ? run + 1 : 0
            longest = max(longest, run)
        }
        return longest
    }

    private static func heartRate(_ range: Range<Int>, _ samples: RideSamples) -> Int? {
        let values = range.compactMap { samples.heartRate.indices.contains($0) ? samples.heartRate[$0] : nil }
        guard !values.isEmpty else { return nil }
        return Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
    }
}
