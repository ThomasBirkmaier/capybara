import Foundation

/// A ride's best efforts and what they suggest for the power profile (issue #469).
///
/// - **Bests.** From the 1 Hz recording: the best mean power over 5 s, 1 min, 5 min and 20 min,
///   and the highest heart rate held for 5 s (the highest value five seconds in a row reach, so
///   a single spike from the strap doesn't count). A second without power counts as 0 W, so a
///   gap never makes an effort look better than it was. A ride shorter than a window has no
///   best for it.
/// - **Suggestions.** A best above the entered profile value: sprint from 5 s, anaerobic
///   capacity from 1 min, MAP from 5 min, FTP from 95 % of the best 20 min, the maximum heart
///   rate from the held value. Only for values the athlete entered, only from a ride after the
///   profile's test date, and never lower. Nothing changes until the athlete applies one.
nonisolated public enum RideBests {

    /// The windows, in seconds, in the order of `PowerProfile.Reference.sprint...map` and 20 min.
    public static let windows = [5, 60, 300, 1_200]
    /// Seconds a heart rate must be held to count.
    public static let heartRateHold = 5
    /// FTP is this share of the best 20 minutes.
    public static let thresholdShareOfTwentyMinutes = 0.95

    nonisolated public struct Bests: Equatable, Sendable {
        /// Best mean power in W over 5 s, 1 min, 5 min and 20 min; nil when the ride was shorter
        /// or recorded no power.
        public var fiveSeconds: Int?
        public var oneMinute: Int?
        public var fiveMinutes: Int?
        public var twentyMinutes: Int?
        /// The highest heart rate held for `heartRateHold` seconds.
        public var maxHeartRate: Int?

        public init(
            fiveSeconds: Int? = nil, oneMinute: Int? = nil, fiveMinutes: Int? = nil,
            twentyMinutes: Int? = nil, maxHeartRate: Int? = nil
        ) {
            self.fiveSeconds = fiveSeconds
            self.oneMinute = oneMinute
            self.fiveMinutes = fiveMinutes
            self.twentyMinutes = twentyMinutes
            self.maxHeartRate = maxHeartRate
        }

        public var isEmpty: Bool {
            fiveSeconds == nil && oneMinute == nil && fiveMinutes == nil && twentyMinutes == nil
                && maxHeartRate == nil
        }

        /// The best mean power over `window` seconds, one of `RideBests.windows`; nil for
        /// another window.
        public func power(window: Int) -> Int? {
            switch window {
            case 5: fiveSeconds
            case 60: oneMinute
            case 300: fiveMinutes
            case 1_200: twentyMinutes
            default: nil
            }
        }
    }

    /// The bests of a recording.
    public static func bests(_ samples: RideSamples) -> Bests {
        bests(power: samples.power, heartRate: samples.heartRate)
    }

    /// The bests of 1 Hz series (issue #593: an imported ride's too); a gap counts as 0 W.
    public static func bests(power: [Int?], heartRate: [Int?]) -> Bests {
        let watts = power.map { $0 ?? 0 }
        let means = windows.map { bestMean(watts, window: $0) }
        return Bests(
            fiveSeconds: means[0], oneMinute: means[1], fiveMinutes: means[2], twentyMinutes: means[3],
            maxHeartRate: heldMaximum(heartRate, seconds: heartRateHold)
        )
    }

    /// The best rolling mean over `window` seconds, rounded; nil when the series is shorter or
    /// never above 0 W.
    static func bestMean(_ series: [Int], window: Int) -> Int? {
        guard window > 0, series.count >= window else { return nil }
        var sum = series[0..<window].reduce(0, +)
        var best = sum
        for end in window..<series.count {
            sum += series[end] - series[end - window]
            best = max(best, sum)
        }
        guard best > 0 else { return nil }
        return Int((Double(best) / Double(window)).rounded())
    }

    /// The highest value that `seconds` consecutive recorded seconds all reach; a gap breaks
    /// the run.
    ///
    /// One pass with a sliding-window minimum (performance review N7): `candidates` holds the
    /// indices of the current gap-free run whose values rise, so its head is the window's minimum.
    static func heldMaximum(_ series: [Int?], seconds: Int) -> Int? {
        guard seconds > 0, series.count >= seconds else { return nil }
        var best: Int?
        var candidates: [Int] = []
        candidates.reserveCapacity(seconds)
        var head = 0
        var runStart = 0
        for index in series.indices {
            guard let value = series[index] else {
                candidates.removeAll(keepingCapacity: true)
                head = 0
                runStart = index + 1
                continue
            }
            while candidates.count > head, let last = candidates.last,
                  let lastValue = series[last], lastValue >= value {
                candidates.removeLast()
            }
            candidates.append(index)
            if candidates[head] <= index - seconds { head += 1 }
            guard index - runStart + 1 >= seconds, let low = series[candidates[head]] else { continue }
            best = max(best ?? low, low)
            if head > seconds {
                candidates.removeFirst(head)
                head = 0
            }
        }
        return best
    }

    // MARK: - Suggestions

    /// A profile value a suggestion would change.
    nonisolated public enum Value: Hashable, Sendable {
        case power(PowerProfile.Reference)
        case maxHeartRate

        /// The profile value it changes (issue #631: what the history records).
        public var profileValue: PowerProfile.Value {
            switch self {
            case .power(.sprint): return .sprint
            case .power(.anaerobic): return .anaerobic
            case .power(.map): return .map
            case .power(.threshold): return .threshold
            case .maxHeartRate: return .maxHeartRate
            }
        }
    }

    nonisolated public struct Suggestion: Equatable, Sendable {
        public var value: Value
        /// The entered value.
        public var current: Int
        public var suggested: Int
    }

    /// The suggestions of a ride ridden at `riddenAt`; empty without a profile, for a ride from
    /// before the profile's test date, or when no best beats an entered value. An RPO 1-12 test
    /// ride (`isThresholdTest`, issue #946) offers its own FTP, so none comes from its 20 minutes.
    public static func suggestions(
        _ bests: Bests, profile: PowerProfile?, riddenAt: Date, isThresholdTest: Bool = false
    ) -> [Suggestion] {
        guard let profile else { return [] }
        if let testedAt = profile.testedAt, riddenAt < testedAt { return [] }
        let thresholdBest = isThresholdTest
            ? nil
            : bests.twentyMinutes.map { Int((Double($0) * thresholdShareOfTwentyMinutes).rounded()) }
        let candidates: [Suggestion?] = [
            suggestion(.power(.sprint), current: profile.watts(for: .sprint), best: bests.fiveSeconds),
            suggestion(.power(.anaerobic), current: profile.watts(for: .anaerobic), best: bests.oneMinute),
            suggestion(.power(.map), current: profile.watts(for: .map), best: bests.fiveMinutes),
            suggestion(.power(.threshold), current: profile.watts(for: .threshold), best: thresholdBest),
            suggestion(
                .maxHeartRate, current: profile.maxHeartRate.flatMap { $0 > 0 ? $0 : nil }, best: bests.maxHeartRate
            )
        ]
        return candidates.compactMap { $0 }
    }

    /// A suggestion when `best` beats the entered `current` value.
    private static func suggestion(_ value: Value, current: Int?, best: Int?) -> Suggestion? {
        guard let current, let best, best > current else { return nil }
        return Suggestion(value: value, current: current, suggested: best)
    }

    /// The profile with `suggestion` applied. The test date moves to the ride's start
    /// (`riddenAt`, never back), the day the value was ridden — so the ride's other suggestions
    /// stay, while rides from before it no longer suggest anything.
    public static func apply(_ suggestion: Suggestion, to profile: PowerProfile, riddenAt: Date) -> PowerProfile {
        var updated = profile
        switch suggestion.value {
        case .power(let reference): updated.setWatts(suggestion.suggested, for: reference)
        case .maxHeartRate: updated.maxHeartRate = suggestion.suggested
        }
        updated.testedAt = max(profile.testedAt ?? riddenAt, riddenAt)
        return updated
    }
}
