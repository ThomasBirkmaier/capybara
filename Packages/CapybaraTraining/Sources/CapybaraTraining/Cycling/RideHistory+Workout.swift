import Foundation

/// Issue #627: imported rides in the history of a unit. A ride on the trainer imported from a
/// file (Wahoo SYSTM, Zwift, a bike computer) has no plan and no route, only its name, so two
/// such rides are the same workout when their names match — ignoring case, accents and
/// punctuation, so "Zone 2 1H" is "Zone 2 - 1H" — and their durations differ by at most
/// `workoutDurationTolerance`. The duration keeps apart rides under a generic name such as
/// "Radfahren - Indoor" that were once one hour, once two.
///
/// An imported ride's unit is keyed `workout:<normalized name>|<seconds>`: its own name and
/// duration are the anchor the others are measured against. Rides trained in Capybara join a
/// workout by the same rule (their name and ridden time); imported rides join a Capybara unit
/// (`template:`/`plan:` keys) by the name and ridden time of its newest ride.
extension RideHistory {

    /// The share two durations of the same workout may differ by, of the longer one.
    nonisolated public static let workoutDurationTolerance = 0.2

    private nonisolated static let workoutPrefix = "workout:"

    /// `name` lowercased without accents, with every run of characters other than letters and
    /// digits turned into one space, trimmed.
    nonisolated public static func normalizedWorkoutName(_ name: String) -> String {
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
        var words: [String] = []
        var word = ""
        for character in folded {
            if character.isLetter || character.isNumber {
                word.append(character)
            } else if !word.isEmpty {
                words.append(word)
                word = ""
            }
        }
        if !word.isEmpty { words.append(word) }
        return words.joined(separator: " ")
    }

    /// Whether two rides are the same workout: the same non-empty normalized name and
    /// durations within `workoutDurationTolerance` of the longer one.
    nonisolated public static func isSameWorkout(
        name: String, seconds: Double, as otherName: String, seconds otherSeconds: Double
    ) -> Bool {
        let normalized = normalizedWorkoutName(name)
        guard !normalized.isEmpty, normalized == normalizedWorkoutName(otherName) else { return false }
        let longer = max(seconds, otherSeconds)
        guard longer > 0, seconds > 0, otherSeconds > 0 else { return false }
        return abs(seconds - otherSeconds) <= longer * workoutDurationTolerance
    }

    /// The key of the workout named `name` that took `seconds`; nil without a name or a duration.
    nonisolated public static func workoutKey(name: String, seconds: Double) -> String? {
        let normalized = normalizedWorkoutName(name)
        let whole = Int(clampingRounded: seconds)
        guard !normalized.isEmpty, whole > 0 else { return nil }
        return "\(workoutPrefix)\(normalized)|\(whole)"
    }

    /// The name and duration a `workoutKey` was made of; nil for any other key.
    nonisolated public static func workout(ofKey key: String) -> (name: String, seconds: Double)? {
        guard key.hasPrefix(workoutPrefix) else { return nil }
        let body = key.dropFirst(workoutPrefix.count)
        guard let bar = body.lastIndex(of: "|"), let seconds = Int(body[body.index(after: bar)...]), seconds > 0 else {
            return nil
        }
        let name = String(body[..<bar])
        return name.isEmpty ? nil : (name, Double(seconds))
    }

    /// The longest note shown under a ride's date, in characters.
    nonisolated public static let noteLineLength = 24

    /// The first non-empty line of an imported ride's description, cut to `noteLineLength`
    /// with an ellipsis; nil when there is none.
    nonisolated public static func noteLine(_ note: String) -> String? {
        let line = note.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        guard let line else { return nil }
        return line.count <= noteLineLength ? line : String(line.prefix(noteLineLength - 1)) + "…"
    }

    // MARK: - Imported rides

    /// The duration an imported ride is compared by: its moving time, else its elapsed time.
    public static func workoutSeconds(_ activity: ExternalActivity) -> Double {
        activity.movingSeconds ?? activity.elapsedSeconds
    }

    /// Whether `activity` can be a workout: a ride without a route on the map, so indoors or
    /// outdoors without GPS. A ride with a route is compared by its route instead.
    public static func isWorkoutRide(_ activity: ExternalActivity) -> Bool {
        guard activity.sport.isCycling else { return false }
        if activity.sport == .indoorRide { return true }
        if let fingerprint = activity.fingerprint { return !fingerprint.hasRoute }
        return activity.series?.hasRoute != true
    }

    /// The key of an imported ride's unit; nil for another sport, a ride with a route, or a ride
    /// without a name.
    public static func key(of activity: ExternalActivity) -> String? {
        guard isWorkoutRide(activity) else { return nil }
        return workoutKey(name: activity.name, seconds: workoutSeconds(activity))
    }

    /// The rides of the unit `key`: the ridden own Capybara days and the imported rides, each
    /// list oldest first. A `routeKey` gives the rides of that route (issue #858).
    public static func rides(
        ofKey key: String, days: [TrainingDay], activities: [ExternalActivity]
    ) -> (days: [TrainingDay], activities: [ExternalActivity]) {
        // Issue #858: a route's history holds exactly the rides its key names.
        if let ids = rideIDs(ofRouteKey: key) {
            return rides(ofRoute: ids, days: days, activities: activities)
        }
        let ridden = days.filter { $0.status == .completed && $0.rideResult != nil && isOwnTraining($0) }
        let anchor = workout(ofKey: key)
        let trained = ridden
            .filter { day in
                if Self.key(of: day) == key { return true }
                guard let anchor, day.isCycling, let result = day.rideResult else { return false }
                return isSameWorkout(
                    name: day.rideName, seconds: result.durationSeconds, as: anchor.name, seconds: anchor.seconds
                )
            }
            .sorted { riddenAt($0) < riddenAt($1) }
        // A Capybara unit takes in imported rides by its newest ride's name and ridden time.
        let match = anchor ?? trained.last.flatMap { day in
            day.rideResult.map { (name: day.rideName, seconds: $0.durationSeconds) }
        }
        guard let match else { return (trained, []) }
        let imported = activities
            .filter { activity in
                // The name first: telling a ride's route decodes its series.
                activity.sport.isCycling && isSameWorkout(
                    name: activity.name, seconds: workoutSeconds(activity), as: match.name, seconds: match.seconds
                ) && isWorkoutRide(activity)
            }
            .sorted { $0.startDate < $1.startDate }
        return (trained, imported)
    }
}

extension RideMetrics.Span {
    /// One span over a whole recording of `seconds`, for a ride without planned segments.
    nonisolated public static func whole(_ seconds: Int) -> RideMetrics.Span {
        RideMetrics.Span(index: 0, start: 0, end: TimeInterval(max(0, seconds)))
    }
}

extension RideAnalysis {
    /// Issue #627: the overview of an imported ride, measured like a Capybara ride without
    /// intervals: the whole recording is the work. nil without a series.
    @MainActor
    public static func summarize(_ activity: ExternalActivity, profile: PowerProfile?) -> Summary? {
        guard let series = activity.series else { return nil }
        return summarize(activity: activity.figures, series: series, startDate: activity.startDate, profile: profile)
    }

    /// The pure part of `summarize(_:profile:)`.
    nonisolated public static func summarize(
        activity figures: ActivityAnalysis.Figures, series: ActivitySeries, startDate: Date, profile: PowerProfile?
    ) -> Summary {
        let samples = RideSamples(activitySeries: series)
        let segment = RideResult.Segment(
            index: 0, seconds: samples.count, skipped: false,
            avgPower: figures.averagePower.map(Double.init),
            avgCadence: figures.averageCadence.map(Double.init),
            avgHeartRate: figures.averageHeartRate.map(Double.init)
        )
        let duration = figures.movingSeconds ?? figures.elapsedSeconds
        var result = RideResult(
            source: .trainer, startedAt: startDate, finishedAt: startDate.addingTimeInterval(figures.elapsedSeconds),
            durationSeconds: duration,
            avgPower: figures.averagePower.map(Double.init),
            avgHeartRate: figures.averageHeartRate.map(Double.init),
            segments: [segment]
        )
        result.maxPower = figures.maxPower.map(Double.init)
        result.maxHeartRate = figures.maxHeartRate.map(Double.init)
        result.avgCadence = figures.averageCadence.map(Double.init)
        return summarize(result: result, planned: [], samples: samples, profile: profile)
    }
}

extension RideTrend {
    /// The history points of imported rides, oldest first; a ride without a series is left out.
    @MainActor
    public static func points(_ activities: [ExternalActivity], profile: PowerProfile?) -> [Point] {
        activities.compactMap { activity in
            guard let summary = RideAnalysis.summarize(activity, profile: profile) else { return nil }
            return Point(
                dayID: activity.id, date: activity.startDate, formPercent: 0, thresholdWatts: nil,
                summary: summary, rpe: nil, note: activity.notes
            )
        }
    }
}
