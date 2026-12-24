import CapybaraTraining
import Foundation

extension ExchangeData {

    /// The medians of the latest completed strength days (`profile` › `sessionTiming`): session
    /// length, time to the first set, gap between sets and performed sets per session.
    struct SessionTiming {
        var days = 0
        var durationSeconds: Double?
        var firstSetSeconds: Double?
        var setGapSeconds: Double?
        var setsPerSession: Double?

        /// Issue #1075: a planned strength day's minutes: time to the first set + sets × set gap,
        /// the medians; without them `TrainingLoad.fallbackSecondsPerSet` per set, as
        /// `training_load` counts a session without stopwatch time. At most
        /// `TrainingLoad.maxStrengthSeconds`.
        func minutes(sets: Int) -> Double {
            let seconds: Double
            if let firstSetSeconds, let setGapSeconds {
                seconds = firstSetSeconds + Double(max(0, sets)) * setGapSeconds
            } else {
                seconds = Double(max(0, sets)) * TrainingLoad.fallbackSecondsPerSet
            }
            return min(seconds, TrainingLoad.maxStrengthSeconds) / 60
        }
    }

    /// How many of the latest completed strength days the session timing is taken from.
    static let timingDays = 12

    /// The timing of the latest `timingDays` completed strength days with a stopwatch time; nil
    /// without one.
    var sessionTiming: SessionTiming? {
        let days = blocks.flatMap(\.cycles).flatMap(\.days)
            .sorted { $0.date < $1.date }
            .filter { $0.status == .completed && !Self.isRide($0) && $0.durationSeconds != nil }
            .suffix(Self.timingDays)
        guard !days.isEmpty else { return nil }
        let sets = days.map { day in
            Double((day.exercises ?? []).flatMap { loggedSets($0) }.filter { Self.isPerformed($0) }.count)
        }
        return SessionTiming(
            days: days.count,
            durationSeconds: ExchangeQueries.median(days.compactMap(\.durationSeconds)),
            firstSetSeconds: ExchangeQueries.median(days.compactMap(\.timeToFirstSetSeconds)),
            setGapSeconds: ExchangeQueries.median(days.compactMap(\.averageSetGapSeconds)),
            setsPerSession: ExchangeQueries.median(sets)
        )
    }
}
