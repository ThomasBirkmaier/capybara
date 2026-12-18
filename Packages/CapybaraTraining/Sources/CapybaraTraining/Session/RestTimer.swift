import Foundation

/// The rest between two sets (issue #514): it starts when a set is logged and runs for
/// `duration` seconds from `startedAt`. Pure value math like `HoldCountdown`; the app's
/// controller drives the clock, the signal, the notification and the Live Activity from it.
nonisolated public struct RestTimer: Codable, Equatable, Sendable {
    /// The longest rest ±15 s can reach.
    public static let maximumDuration: TimeInterval = 15 * 60
    /// The step of the −15 s / +15 s buttons.
    public static let adjustmentStep: TimeInterval = 15

    public let dayID: UUID
    /// The logged set that started this rest. Reopening that set cancels the rest.
    public let setID: UUID
    /// The exercise (catalog `Exercise.id`) whose remembered rest this one uses and updates.
    public let exerciseID: UUID?
    public let startedAt: Date
    public private(set) var duration: TimeInterval

    public init(dayID: UUID, setID: UUID, exerciseID: UUID?, startedAt: Date, duration: TimeInterval) {
        self.dayID = dayID
        self.setID = setID
        self.exerciseID = exerciseID
        self.startedAt = startedAt
        self.duration = min(Self.maximumDuration, max(0, duration))
    }

    public var endsAt: Date { startedAt.addingTimeInterval(duration) }

    public func remaining(at now: Date) -> TimeInterval {
        max(0, endsAt.timeIntervalSince(now))
    }

    public func isFinished(at now: Date) -> Bool {
        now >= endsAt
    }

    /// Fraction of the rest already gone, `0...1` — for a progress ring or bar.
    public func progress(at now: Date) -> Double {
        guard duration > 0 else { return 1 }
        return min(1, max(0, now.timeIntervalSince(startedAt) / duration))
    }

    /// The rest lengthened or shortened by `delta`. It can't end before `now` (a −15 s with
    /// 10 s left ends it right away) and stays under `maximumDuration`.
    public func adjusted(by delta: TimeInterval, now: Date) -> RestTimer {
        var copy = self
        let elapsed = max(0, now.timeIntervalSince(startedAt))
        copy.duration = min(Self.maximumDuration, max(elapsed, duration + delta))
        return copy
    }

    /// The rest ended right now (Skip).
    public func skipped(at now: Date) -> RestTimer {
        var copy = self
        copy.duration = min(duration, max(0, now.timeIntervalSince(startedAt)))
        return copy
    }

    // MARK: - Last 10 seconds (design language §7)

    /// How much is left when a running rest gives its one light tap.
    public static let finalStretch: TimeInterval = 10

    /// One rest, whatever its length: the set that started it and when. ±15 s and a new "next"
    /// keep it; the next logged set starts another.
    nonisolated public struct Identity: Equatable, Sendable {
        public let setID: UUID
        public let startedAt: Date
    }

    public var identity: Identity { Identity(setID: setID, startedAt: startedAt) }

    /// When the "10 s left" tap is due: the moment the time left runs down to `finalStretch`.
    /// Nil when that moment is not ahead of `now` (a rest of 10 s or less, a −15 s that jumped
    /// past it, a relaunch inside the last 10 s), and when `cuedRest` is this rest, which already
    /// had its tap, so a +15 s after it never brings a second one.
    public func finalStretchCue(at now: Date, cuedRest: Identity?) -> Date? {
        guard cuedRest != identity else { return nil }
        let cueAt = endsAt.addingTimeInterval(-Self.finalStretch)
        return cueAt > now ? cueAt : nil
    }

    public func encoded() -> String {
        guard let data = try? JSONEncoder().encode(self) else { return "" }
        return String(bytes: data, encoding: .utf8) ?? ""
    }

    public static func decode(_ raw: String) -> RestTimer? {
        guard !raw.isEmpty else { return nil }
        return try? JSONDecoder().decode(RestTimer.self, from: Data(raw.utf8))
    }
}

/// How long a rest lasts (issue #514): the rest the athlete last chose for this exercise,
/// otherwise 3 minutes after a main lift and 90 seconds after everything else.
nonisolated public struct RestDurationMemory: Codable, Equatable, Sendable {
    public static let mainLiftDefault: TimeInterval = 180
    public static let otherDefault: TimeInterval = 90

    /// Seconds per catalog exercise id (as a string, so the JSON stays a plain object).
    public private(set) var seconds: [String: Int]

    public init(seconds: [String: Int] = [:]) {
        self.seconds = seconds
    }

    public static func defaultDuration(for kind: ExerciseKind?) -> TimeInterval {
        kind == .mainLift ? mainLiftDefault : otherDefault
    }

    public func duration(for exerciseID: UUID?, kind: ExerciseKind?) -> TimeInterval {
        if let exerciseID, let remembered = seconds[exerciseID.uuidString], remembered > 0 {
            return TimeInterval(remembered)
        }
        return Self.defaultDuration(for: kind)
    }

    /// Remembers `duration` as this exercise's rest. A nil exercise has nothing to remember on.
    public func remembering(_ duration: TimeInterval, for exerciseID: UUID?) -> RestDurationMemory {
        guard let exerciseID, duration > 0 else { return self }
        var copy = self
        copy.seconds[exerciseID.uuidString] = Int(duration.rounded())
        return copy
    }

    public func encoded() -> String {
        guard let data = try? JSONEncoder().encode(self) else { return "" }
        return String(bytes: data, encoding: .utf8) ?? ""
    }

    public static func decode(_ raw: String) -> RestDurationMemory {
        guard !raw.isEmpty,
              let memory = try? JSONDecoder().decode(RestDurationMemory.self, from: Data(raw.utf8)) else {
            return RestDurationMemory()
        }
        return memory
    }
}

/// What comes after the rest (issue #514), for the rest bar, the Live Activity and the
/// notification: the next open set of the exercise just logged, else the first open set of the
/// exercise the session moves on to, else the first open set anywhere in the day (an exercise
/// left out earlier).
public enum RestNextSet {
    public struct Target: Equatable {
        public let exercise: PlannedExercise
        public let set: LoggedSet
        /// 1-based position of `set` in its exercise, and the exercise's set count.
        public let position: Int
        public let count: Int
    }

    public static func target(
        after loggedExercise: PlannedExercise, advanceTo nextExerciseID: UUID?, in day: TrainingDay
    ) -> Target? {
        if let target = firstOpen(in: loggedExercise) { return target }
        if let nextExerciseID,
           let next = day.sortedExercises.first(where: { $0.id == nextExerciseID }),
           let target = firstOpen(in: next) {
            return target
        }
        return day.sortedExercises.lazy.compactMap { firstOpen(in: $0) }.first
    }

    private static func firstOpen(in exercise: PlannedExercise) -> Target? {
        guard exercise.status != .skipped else { return nil }
        let sets = exercise.sortedLoggedSets
        // The same "open" rule as `TrainingSessionModel.activeSet`. (An open row never carries a
        // value, so also requiring `!isSkipped` matched no row at all.)
        guard let index = sets.firstIndex(where: { !TrainingSessionModel.isCompleted($0) }) else { return nil }
        return Target(exercise: exercise, set: sets[index], position: index + 1, count: sets.count)
    }
}
