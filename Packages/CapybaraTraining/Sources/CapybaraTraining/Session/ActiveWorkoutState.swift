import Foundation

/// Persisted running-workout state (JSON in `@AppStorage(storageKey)`): which day is being
/// trained and the stopwatch's elapsed time, split into a frozen `accumulated` total (every
/// finished segment) plus an optional `runningSince` anchor for the segment in progress (`nil`
/// = paused). Survives backgrounding, app kills, and the minimize/restore peek (issue #178) —
/// pausing on minimize and resuming on reopen never loses time.
///
/// Decoding also accepts the pre-#178 shape `{ dayId, startedAt }` (a single running segment,
/// no pause) so an already-running workout keeps ticking across an app update: it decodes to
/// `accumulated = 0, runningSince = startedAt`, identical elapsed time as before.
nonisolated public struct ActiveWorkoutState: Codable, Equatable, Sendable {
    /// One pause span (minimize → resume): issue #269 records these so `RestTimeAnalytics` can
    /// exclude any between-set gap that spans a pause (the athlete stepping away, not resting).
    /// `end == nil` means still paused (the open span at time of encoding).
    public struct PauseSpan: Codable, Equatable, Sendable {
        public var start: Date
        public var end: Date?
        /// `true` when `IdleSessionNormalizer` opened this span (the idle cap), not a minimize.
        /// Optional so payloads from before the marker decode unchanged (nil = not known).
        public var isIdleCap: Bool?

        public init(start: Date, end: Date? = nil, isIdleCap: Bool? = nil) {
            self.start = start
            self.end = end
            self.isIdleCap = isIdleCap
        }
    }

    public var dayId: UUID
    /// Frozen elapsed time from every segment that already ended (a completed run, or a run
    /// folded in by `paused(at:)`).
    public var accumulated: TimeInterval
    /// Anchor of the segment currently in progress; `nil` means the stopwatch is paused.
    public var runningSince: Date?
    /// Issue #268: hidden pause-aware "time to first working set" marker — the elapsed time
    /// (via `elapsed(at:)`) at the moment the first non-skipped set was logged. `nil` until then,
    /// written once via `markingFirstSet(at:)` and never cleared for the rest of the session. Not
    /// surfaced in any UI today; a follow-up (#269) persists it at finish for later analytics.
    public var firstSetElapsed: TimeInterval?
    /// Issue #269: every pause span recorded this session (minimize → resume), oldest first.
    /// Feeds `RestTimeAnalytics`, which drops any completion-to-completion gap that overlaps one
    /// of these spans — a pause is time away from the gym, not rest between sets. Defaults to
    /// `[]` for every pre-#269 call site and decodes to `[]` for legacy/pre-#269 payloads.
    public var pauses: [PauseSpan]
    /// Review R-3: the current pause was the rider's own (Pause, or the end of the plan), not
    /// the screen going away — coming back to the screen then leaves the stopwatch paused.
    /// Cleared by `resumed(at:)`; absent from older payloads (= false).
    public var pausedByHand: Bool

    public init(
        dayId: UUID, accumulated: TimeInterval = 0, runningSince: Date? = nil,
        firstSetElapsed: TimeInterval? = nil, pauses: [PauseSpan] = [], pausedByHand: Bool = false
    ) {
        self.dayId = dayId
        self.accumulated = accumulated
        self.runningSince = runningSince
        self.firstSetElapsed = firstSetElapsed
        self.pauses = pauses
        self.pausedByHand = pausedByHand
    }

    /// A freshly started, running stopwatch for `dayId` — the shape `startStopwatch()` writes.
    public static func running(dayId: UUID, startedAt: Date) -> ActiveWorkoutState {
        ActiveWorkoutState(dayId: dayId, accumulated: 0, runningSince: startedAt)
    }

    public var isRunning: Bool { runningSince != nil }

    /// Total elapsed time at `now`: the frozen total plus the live segment, if any.
    public func elapsed(at now: Date) -> TimeInterval {
        accumulated + (runningSince.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }

    /// Folds the live segment into `accumulated` and clears `runningSince` — the minimize-time
    /// snapshot the peek bar displays. A no-op (returns `self`) when already paused. Issue #269:
    /// also opens a new `PauseSpan(start: now)` — only on an actual running → paused transition,
    /// never duplicated by a redundant call. `byHand` marks a pause the athlete chose (review
    /// R-3); a pause that is already running keeps its mark. `isIdleCap` marks the span as the
    /// idle cap's own (review K-2).
    public func paused(at now: Date, byHand: Bool = false, isIdleCap: Bool = false) -> ActiveWorkoutState {
        guard let runningSince else { return self }
        return ActiveWorkoutState(
            dayId: dayId,
            accumulated: accumulated + max(0, now.timeIntervalSince(runningSince)),
            runningSince: nil,
            firstSetElapsed: firstSetElapsed,
            pauses: pauses + [PauseSpan(start: now, isIdleCap: isIdleCap ? true : nil)],
            pausedByHand: byHand
        )
    }

    /// Re-anchors a new running segment at `now`, keeping `accumulated` as-is — restoring from
    /// the peek bar. A no-op (returns `self`) when already running. Issue #269: also closes the
    /// still-open pause span (the last one with `end == nil`), if any.
    public func resumed(at now: Date) -> ActiveWorkoutState {
        guard runningSince == nil else { return self }
        var closedPauses = pauses
        if let lastOpenIndex = closedPauses.lastIndex(where: { $0.end == nil }) {
            closedPauses[lastOpenIndex].end = now
        }
        return ActiveWorkoutState(
            dayId: dayId, accumulated: accumulated, runningSince: now,
            firstSetElapsed: firstSetElapsed, pauses: closedPauses
        )
    }

    /// Every pause span as a `DateInterval`, for `RestTimeAnalytics` to test gap overlap against.
    /// An open span (still paused) is defensively closed at `now`. Degenerate spans (`end < start`
    /// — shouldn't happen, but never trust persisted/decoded data blindly) are skipped.
    public func closedPauseIntervals(at now: Date) -> [DateInterval] {
        pauses.compactMap { span in
            let end = span.end ?? now
            guard end >= span.start else { return nil }
            return DateInterval(start: span.start, end: end)
        }
    }

    /// Stamps the hidden "time to first working set" marker (issue #268) as the pause-aware
    /// elapsed time at `now`. Idempotent — a state that already carries a marker is returned
    /// unchanged, so a later call (e.g. a second set logged) never overwrites the first.
    public func markingFirstSet(at now: Date) -> ActiveWorkoutState {
        guard firstSetElapsed == nil else { return self }
        var copy = self
        copy.firstSetElapsed = elapsed(at: now)
        return copy
    }

    public static let storageKey = "activeWorkoutSession"

    public static func decode(_ raw: String) -> ActiveWorkoutState? {
        guard !raw.isEmpty, let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ActiveWorkoutState.self, from: data)
    }

    public func encoded() -> String {
        guard let data = try? JSONEncoder().encode(self),
              let string = String(data: data, encoding: .utf8) else { return "" }
        return string
    }

    // MARK: - Backward-compatible Codable

    private enum CodingKeys: String, CodingKey {
        case dayId, accumulated, runningSince, firstSetElapsed, pauses, pausedByHand
        /// Legacy-only key: the pre-#178 shape's single running anchor.
        case startedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        dayId = try container.decode(UUID.self, forKey: .dayId)
        if let accumulated = try container.decodeIfPresent(TimeInterval.self, forKey: .accumulated) {
            self.accumulated = accumulated
            runningSince = try container.decodeIfPresent(Date.self, forKey: .runningSince)
        } else {
            // Legacy shape: `{ dayId, startedAt }` — always running, nothing accumulated yet.
            runningSince = try container.decode(Date.self, forKey: .startedAt)
            accumulated = 0
        }
        // Issue #268: absent from both the legacy shape and any pre-#268 current-shape payload —
        // `decodeIfPresent` keeps both decoding, with the marker simply unset (nil).
        firstSetElapsed = try container.decodeIfPresent(TimeInterval.self, forKey: .firstSetElapsed)
        // Issue #269: absent from the legacy shape and any pre-#269 current-shape payload —
        // `decodeIfPresent` keeps both decoding, defaulting to no recorded pauses.
        pauses = try container.decodeIfPresent([PauseSpan].self, forKey: .pauses) ?? []
        pausedByHand = try container.decodeIfPresent(Bool.self, forKey: .pausedByHand) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(dayId, forKey: .dayId)
        try container.encode(accumulated, forKey: .accumulated)
        try container.encodeIfPresent(runningSince, forKey: .runningSince)
        try container.encodeIfPresent(firstSetElapsed, forKey: .firstSetElapsed)
        try container.encode(pauses, forKey: .pauses)
        // Only written when set, so every other state encodes exactly as before.
        if pausedByHand { try container.encode(true, forKey: .pausedByHand) }
    }
}
