import Foundation

/// Turns a ridden cycling day into the `FitWorkout` the FIT export writes (issue #451), so the
/// ride lands on Strava as an indoor ride with its power, cadence and heart-rate curves and one
/// lap per segment.
///
/// - **Window.** Start and end are the result's `startedAt`/`finishedAt`; moving time is its
///   `durationSeconds` (pauses excluded).
/// - **Samples.** The 1 Hz recording, one record per ridden second at `start + n`, with the
///   trainer's speed and the distance summed up to that second (issue #479), and the pedals'
///   left/right balance while pedaling (issue #495). The recording runs on ridden time; the
///   result's pauses (review FIT-1) put every record back on its real time, so a pause sits
///   where it happened. A ride saved before pauses were kept has its records back to back from
///   the start and the pauses after the last one. A manual log has no records.
/// - **Laps.** Every segment that was ridden for at least a second, on ridden time shifted by the
///   pauses before it; the last lap runs on to the end so the laps cover the whole activity. The encoder derives the
///   lap averages from the records.
/// - **Summary.** The session's averages come from the records; where they have none (a manual
///   log, a ride without a strap) the logged average power and heart rate stand in. Energy in kcal
///   equals the work in kJ (the usual cycling rule: the body's ~24 % efficiency and the 4.184 kJ
///   per kcal cancel out), summed over the records within the ridden time, else from the average
///   power × time.
nonisolated public enum RideFitBuilder {

    /// The ride as a workout; nil unless the day is a completed ride with a result.
    @MainActor
    public static func workout(for day: TrainingDay) -> FitWorkout? {
        guard day.isCycling, day.status == .completed, let result = day.rideResult else { return nil }
        return workout(result: result, samples: result.source == .trainer ? day.rideSamples : nil)
    }

    /// The workout of `result` with its recording.
    public static func workout(result: RideResult, samples: RideSamples?) -> FitWorkout? {
        guard let window = window(of: result) else { return nil }
        let pauses = result.pauses ?? []
        // Not named `records`: a local of that name shadows the static `records(of:…)` inside its
        // own initialiser, which newer Swift compilers (Xcode 26.6) reject.
        let fitSamples = samples.map {
            records(of: $0, from: window.start, seconds: Int(window.duration.rounded()), pauses: pauses)
        } ?? []
        return FitWorkout(
            activity: .indoorCycling,
            start: window.start,
            end: window.end,
            timerSeconds: window.duration,
            calories: calories(result, records: fitSamples),
            avgPower: result.avgPower.map { Int($0.rounded()) },
            avgHeartRate: result.avgHeartRate.map { Int($0.rounded()) },
            laps: laps(
                result.segments, from: window.start, end: window.end, ridden: window.duration, pauses: pauses
            ),
            samples: fitSamples
        )
    }

    /// The activity's start, end and moving time.
    struct Window: Equatable {
        let start: Date
        let end: Date
        let duration: TimeInterval
    }

    /// The activity's window; nil when it spans no time. Shared with
    /// `FitExportSource.isAvailable`, so the button and the file never disagree.
    static func window(of result: RideResult) -> Window? {
        let start = result.startedAt
        let duration = max(0, result.durationSeconds)
        let end = max(result.finishedAt, start.addingTimeInterval(duration))
        guard end > start else { return nil }
        return Window(start: start, end: end, duration: duration)
    }

    /// The share file name: the ride's name (issue #479, e.g. `Endurance 60 min.fit`), so an
    /// uploader that names the activity after the file needs no renaming; an unnamed ride falls
    /// back to `archiveFileName`.
    @MainActor
    public static func fileName(for day: TrainingDay, calendar: Calendar = .current) -> String {
        let name = safeFileName(day.rideName)
        return name.isEmpty ? archiveFileName(for: day, calendar: calendar) : name + ".fit"
    }

    /// A name that can't collide with another day's file, e.g. `capybara-ride-2026-11-22.fit`,
    /// by the ride's start in `calendar`'s time zone (the planned date without a result) — for
    /// the copy in the Claude exchange folder.
    @MainActor
    public static func archiveFileName(for day: TrainingDay, calendar: Calendar = .current) -> String {
        let ridden = day.rideResult?.startedAt ?? day.date
        let parts = calendar.dateComponents([.year, .month, .day], from: ridden)
        let date = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        return "capybara-ride-\(date).fit"
    }

    /// `name` without the characters a file name can't hold (path separators, colons, control
    /// characters), trimmed and at most 80 characters.
    public static func safeFileName(_ name: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.controlCharacters)
        let cleaned = String(name.unicodeScalars.map { forbidden.contains($0) ? "-" : Character($0) })
        return String(cleaned.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// One record per recorded second within the ridden time; seconds without any value are left
    /// out, as a reader would treat them anyway.
    static func records(
        of samples: RideSamples, from start: Date, seconds: Int, pauses: [RideResult.Pause] = []
    ) -> [FitWorkout.Sample] {
        let hasSpeed = samples.speed.contains { $0 != nil }
        var distance = 0.0
        return (0..<min(samples.count, max(0, seconds))).compactMap { second in
            let power = samples.power[second]
            let cadence = samples.cadence[second]
            let heartRate = samples.heartRate[second]
            // 0.01 km/h → m/s; at 1 Hz each second adds its speed in meters.
            let speed = samples.speed[second].map { Double($0) / 360 }
            distance += speed ?? 0
            guard power != nil || cadence != nil || heartRate != nil || speed != nil else { return nil }
            // A balance while coasting says nothing (issue #495).
            let balance = (power ?? 0) > 0 ? samples.balance[second].map { Double($0) / 10 } : nil
            return FitWorkout.Sample(
                time: start.addingTimeInterval(
                    TimeInterval(second) + RideResult.Pause.total(pauses, before: TimeInterval(second), including: true)
                ),
                heartRate: heartRate, power: power, cadence: cadence,
                speed: speed, distance: hasSpeed ? distance : nil, balanceLeft: balance
            )
        }
    }

    /// The ridden segments back to back, none beyond the `ridden` seconds (a duration corrected
    /// shorter after the ride keeps the segment times it was recorded with).
    static func laps(
        _ segments: [RideResult.Segment], from start: Date, end: Date, ridden: TimeInterval,
        pauses: [RideResult.Pause] = []
    ) -> [FitWorkout.Lap] {
        var offset: TimeInterval = 0
        var laps: [FitWorkout.Lap] = []
        for segment in segments.sorted(by: { $0.index < $1.index }) where segment.seconds > 0 {
            let seconds = min(TimeInterval(segment.seconds), ridden - offset)
            guard seconds > 0 else { break }
            let lapStart = start.addingTimeInterval(
                offset + RideResult.Pause.total(pauses, before: offset, including: true)
            )
            offset += seconds
            let lapEnd = start.addingTimeInterval(
                offset + RideResult.Pause.total(pauses, before: offset, including: false)
            )
            laps.append(FitWorkout.Lap(start: lapStart, end: min(lapEnd, end), timerSeconds: seconds))
        }
        if let last = laps.last, last.end < end {
            laps[laps.count - 1] = FitWorkout.Lap(start: last.start, end: end, timerSeconds: last.timerSeconds)
        }
        return laps
    }

    /// kcal from the work in the records (1 Hz, so watts sum to joules), else from the logged
    /// average power; nil without either.
    static func calories(_ result: RideResult, records: [FitWorkout.Sample]) -> Int? {
        let power = records.compactMap(\.power)
        let kilojoules = power.isEmpty
            ? result.avgPower.map { $0 * max(0, result.durationSeconds) / 1_000 }
            : Double(power.reduce(0, +)) / 1_000
        guard let kilojoules, kilojoules > 0 else { return nil }
        return Int(kilojoules.rounded())
    }
}
