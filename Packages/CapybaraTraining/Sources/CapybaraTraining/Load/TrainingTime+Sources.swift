import Foundation

/// Reads issue #632's entries from the models: the times of `TrainingLoad`'s sessions, and per
/// ride its intensity from the zones of its day (`PowerProfileTimeline`, issue #631) and its
/// distance. Main-actor, since it reads `@Model` objects.
@MainActor public extension TrainingTime {

    /// One entry per session of `sessions` (`TrainingLoad.Overview.sessions` of `profile`), with
    /// the rides looked up among `blocks`' days and `activities`. Rides trained in Capybara are
    /// indoor, with the distance of the trainer's speed (`RideSamples.distanceMeters`).
    static func entries(
        sessions: [TrainingLoad.Session], profile: AthleteProfile?, blocks: [TrainingBlock],
        activities: [ExternalActivity]
    ) -> [Entry] {
        let rideDays = blocks.filter { $0.profile?.id == profile?.id }.flatMap(\.allDays)
            .filter { $0.isCycling && $0.status == .completed && $0.rideResult != nil }
        let rides = activities.filter(\.sport.isCycling)
        let timeline = PowerProfileTimeline(profile: profile, days: rideDays, activities: rides)
        let daysByID = Dictionary(rideDays.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ridesByID = Dictionary(rides.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        return sessions.map { session in
            switch session.kind {
            case .strength:
                return Entry(date: session.date, kind: .strength, seconds: session.seconds)
            case .ride:
                if let activity = ridesByID[session.id] {
                    let values = timeline.profile(at: activity.startDate).profile
                    let split = RideIntensityCache.split(of: activity, seconds: session.seconds, profile: values)
                    return Entry(
                        date: session.date, kind: .ride, seconds: session.seconds, intensity: split.intensity,
                        distanceMeters: activity.distanceMeters, indoor: activity.sport == .indoorRide
                    )
                }
                if let day = daysByID[session.id] {
                    let values = timeline.profile(for: day).profile
                    let split = RideIntensityCache.split(of: day, seconds: session.seconds, profile: values)
                    return Entry(
                        date: session.date, kind: .ride, seconds: session.seconds, intensity: split.intensity,
                        distanceMeters: split.distanceMeters, indoor: true
                    )
                }
                return Entry(
                    date: session.date, kind: .ride, seconds: session.seconds,
                    intensity: TrainingTime.intensity(
                        seconds: session.seconds, power: [], heartRate: [], powerZones: [], heartRateZones: []
                    )
                )
            }
        }
    }
}

/// A ride's time per intensity (and a ride trained in Capybara's distance), kept for the app's
/// run: reading every ride's series again for each look at the Progress tab would be slow. Keyed
/// by the ride, its recording (a reopened ride can be recorded again), its counted time and the
/// zones it was split with, so a changed FTP, LTHR or maximum heart rate in the profile's history
/// splits it anew.
@MainActor enum RideIntensityCache {
    struct Split: Equatable {
        var intensity: [Double]
        var distanceMeters: Double?
    }

    /// A ride's recorded series, read only when the cache misses.
    private struct Recorded {
        let power: [Int?]
        let heartRate: [Int?]
        let distance: Double?
    }

    private struct Key: Hashable {
        var id: UUID
        var startedAt: Date?
        var finishedAt: Date?
        var seconds: Double
        var powerZones: [Double]
        var heartRateZones: [Double]
    }

    private static var cache: [Key: Split] = [:]

    static func split(of activity: ExternalActivity, seconds: Double, profile: PowerProfile) -> Split {
        if let fingerprint = activity.fingerprint {
            // Performance review H3: the stored seconds per watt and per beat give the same split
            // without the series.
            return Split(
                intensity: TrainingTime.intensity(
                    seconds: seconds, power: fingerprint.power, heartRate: fingerprint.heartRate,
                    powerZones: TrainingZones.powerIntensityZones(profile: profile),
                    heartRateZones: TrainingZones.heartRateIntensityZones(profile: profile)
                ),
                distanceMeters: nil
            )
        }
        return resolve(id: activity.id, recording: (nil, nil), seconds: seconds, profile: profile) {
            // Decoded here and dropped, not through `activity.series`, which would keep every
            // activity's series in memory.
            let series = activity.seriesData.flatMap(ActivitySeries.init(data:))
            return Recorded(power: series?.power ?? [], heartRate: series?.heartRate ?? [], distance: nil)
        }
    }

    static func split(of day: TrainingDay, seconds: Double, profile: PowerProfile) -> Split {
        let result = day.rideResult
        let recording = (startedAt: result?.startedAt, finishedAt: result?.finishedAt)
        return resolve(id: day.id, recording: recording, seconds: seconds, profile: profile) {
            let samples = day.rideSamples
            return Recorded(
                power: samples?.power ?? [], heartRate: samples?.heartRate ?? [], distance: samples?.distanceMeters
            )
        }
    }

    private static func resolve(
        id: UUID, recording: (startedAt: Date?, finishedAt: Date?), seconds: Double, profile: PowerProfile,
        series: () -> Recorded
    ) -> Split {
        let powerZones = TrainingZones.powerIntensityZones(profile: profile)
        let heartRateZones = TrainingZones.heartRateIntensityZones(profile: profile)
        let key = Key(
            id: id, startedAt: recording.startedAt, finishedAt: recording.finishedAt, seconds: seconds,
            powerZones: powerZones.map(\.lower), heartRateZones: heartRateZones.map(\.lower)
        )
        if let cached = cache[key] { return cached }
        let values = series()
        let result = Split(
            intensity: TrainingTime.intensity(
                seconds: seconds, power: values.power, heartRate: values.heartRate,
                powerZones: powerZones, heartRateZones: heartRateZones
            ),
            distanceMeters: values.distance
        )
        cache[key] = result
        return result
    }
}
