import Foundation

nonisolated extension ActivitySeries {
    /// A ride trained in Capybara as the series of an imported ride, so both open on the same
    /// activity page (issue #628). Power, heart rate, cadence and the left/right balance carry
    /// over second by second; the trainer's speed (0.01 km/h) becomes mm/s, and the distance is
    /// the speed summed up to each second, so a ride with the trainer's speed gets a distance
    /// axis. There is no position, altitude or lap: an indoor ride has no route.
    ///
    /// `RideSamples` holds the ridden seconds only (a paused stopwatch records nothing), so the
    /// series has no pauses either; its second `n` is the `n`-th ridden second.
    public init(rideSamples samples: RideSamples) {
        let count = min(samples.count, Self.maxSeconds)
        let empty = [Int?](repeating: nil, count: count)
        power = Array(samples.power.prefix(count))
        heartRate = Array(samples.heartRate.prefix(count))
        cadence = Array(samples.cadence.prefix(count))
        balance = Self.column(samples.balance, count: count)
        let trainerSpeed = Self.column(samples.speed, count: count)
        // 0.01 km/h → mm/s: × 10 / 3.6.
        speed = trainerSpeed.map { value in value.map { Int((Double($0) * 10 / 3.6).rounded()) } }
        if trainerSpeed.contains(where: { $0 != nil }) {
            var meters = 0.0
            distance = trainerSpeed.map { value in
                guard let value else { return nil }
                meters += Double(value) / 100 / 3.6
                return Int((meters * 10).rounded())
            }
        } else {
            distance = empty
        }
        altitude = empty
        latitude = empty
        longitude = empty
        lapStarts = []
    }

    /// `values` cut or padded with gaps to `count` seconds: recordings from before a column
    /// existed hold it empty.
    private static func column(_ values: [Int?], count: Int) -> [Int?] {
        let cut = Array(values.prefix(count))
        return cut + [Int?](repeating: nil, count: count - cut.count)
    }
}

extension TrainingDay {
    /// The ridden day's recording as an activity series (issue #628); nil for a manual log or
    /// a recording without any value.
    public var rideActivitySeries: ActivitySeries? {
        guard let samples = rideSamples, samples.hasValues else { return nil }
        return ActivitySeries(rideSamples: samples)
    }

    /// The ridden day's result as an activity file's summary (issue #628), so a manual log
    /// shows its typed-in values and a recorded ride the values the ride measured. The ridden
    /// time is both the elapsed and the moving time: the stopwatch leaves pauses out.
    public var rideFigures: ActivityAnalysis.Figures {
        guard let result = rideResult else { return ActivityAnalysis.Figures() }
        func whole(_ value: Double?) -> Int? {
            value.flatMap { $0.isFinite && $0 > 0 ? Int($0.rounded()) : nil }
        }
        return ActivityAnalysis.Figures(
            elapsedSeconds: result.durationSeconds,
            movingSeconds: result.durationSeconds > 0 ? result.durationSeconds : nil,
            averagePower: whole(result.avgPower), maxPower: whole(result.maxPower),
            averageHeartRate: whole(result.avgHeartRate), maxHeartRate: whole(result.maxHeartRate),
            averageCadence: whole(result.avgCadence)
        )
    }
}

extension ActivityAnalysis {
    /// The activity page's figures of a ridden day (issue #628): measured from its recording
    /// like an imported ride's, then the values its result and `RideAnalysis` (`ride`) already
    /// stored replace the page's own, so the page, "New bests" and its unit's history show one
    /// number each. Those are measured on the raw seconds, without `filledGap`: weighted power,
    /// work, maximum power, the bests and the decoupling (over the intervals when the plan has
    /// some). The intensity follows the weighted power.
    public static func summarize(
        ridden day: TrainingDay, ride: RideAnalysis.Summary?, profile: PowerProfile?
    ) -> Summary {
        var summary = summarize(figures: day.rideFigures, series: day.rideActivitySeries, profile: profile)
        guard let ride, ride.isRecorded else { return summary }
        if let weighted = ride.weightedPower {
            summary.normalizedPower = weighted
        }
        if let work = ride.kilojoules {
            summary.kilojoules = work
        }
        if let maximum = ride.maxPower {
            summary.maxPower = maximum
        }
        summary.bests = ride.bests
        summary.decouplingPercent = ride.decouplingPercent
        let threshold = profile?.watts(for: .threshold)
        summary.intensityFactor = summary.normalizedPower.flatMap { weighted in
            threshold.flatMap { $0 > 0 ? weighted / Double($0) : nil }
        }
        return summary
    }
}
