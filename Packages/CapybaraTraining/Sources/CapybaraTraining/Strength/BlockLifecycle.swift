import Foundation

/// Resolves a block's place in the lifecycle **Draft → Scheduled → Running → Closed** (issue #515:
/// one Plan tab instead of Planning and History; issue #574: a block starts only once it is
/// scheduled). `isOpen`/`isClosed` partition open vs. closed: archiving always closes; otherwise the
/// explicit `TrainingBlock.isClosed` override wins (a manual Close/Reopen pin), falling back to
/// day-completion (`BlockProgress.isCompleted`) when unset.
///
/// Within the open set, `TrainingBlock.isPlanningFinished` tells a draft (`false`: still being
/// planned, never starts by itself, whatever its dates) from a scheduled block (`true`). A scheduled
/// block waits for its first day (`isScheduled`) and runs from that day on (`isActive`). Blocks
/// from the app's form start as drafts; a Claude plan and every block stored before #574 keep
/// `true`. `isInPlanning` covers both not-yet-running states. Of the started blocks exactly one
/// runs (`PlanOverview.runningID`).
nonisolated public enum BlockLifecycle {
    public struct Candidate: Equatable, Sendable {
        public var id: UUID
        public var isArchived: Bool
        public var isClosed: Bool?
        public var isCompleted: Bool
        public var isPlanningFinished: Bool
        /// The block's first day: the earlier of `TrainingBlock.startDate` and its earliest day.
        /// `.distantPast` (the default) means "already started", for callers that don't care.
        public var firstDay: Date

        public init(
            id: UUID, isArchived: Bool, isClosed: Bool?, isCompleted: Bool,
            isPlanningFinished: Bool = true, firstDay: Date = .distantPast
        ) {
            self.id = id
            self.isArchived = isArchived
            self.isClosed = isClosed
            self.isCompleted = isCompleted
            self.isPlanningFinished = isPlanningFinished
            self.firstDay = firstDay
        }
    }

    /// Belongs to History. Archived always closed; else the explicit override wins,
    /// falling back to completion when unset.
    public static func isClosed(_ candidate: Candidate) -> Bool {
        candidate.isArchived || resolvedClosed(isClosed: candidate.isClosed, isCompleted: candidate.isCompleted)
    }

    /// Belongs to Planning or Active — the exact complement of `isClosed`, so the two screens'
    /// (History vs. everything else) block sets are always disjoint.
    public static func isOpen(_ candidate: Candidate) -> Bool {
        !isClosed(candidate)
    }

    /// Not running yet: a draft, or a scheduled block whose first day is still ahead of `today`.
    public static func isInPlanning(
        _ candidate: Candidate, today: Date = Date(), calendar: Calendar = .current
    ) -> Bool {
        isDraft(candidate) || isScheduled(candidate, today: today, calendar: calendar)
    }

    /// A draft (issue #574): open and not scheduled yet. Never starts by itself, whatever its dates.
    public static func isDraft(_ candidate: Candidate) -> Bool {
        isOpen(candidate) && !candidate.isPlanningFinished
    }

    /// Scheduled (issue #574): open, planned to the end, and its first day still ahead of `today`.
    /// From that day on the block is started (`isActive`).
    public static func isScheduled(
        _ candidate: Candidate, today: Date = Date(), calendar: Calendar = .current
    ) -> Bool {
        isOpen(candidate) && candidate.isPlanningFinished && startsAfter(candidate, today, calendar)
    }

    /// Started: open, scheduled, and its first day has come. The running block is picked among these.
    public static func isActive(
        _ candidate: Candidate, today: Date = Date(), calendar: Calendar = .current
    ) -> Bool {
        isOpen(candidate) && !isInPlanning(candidate, today: today, calendar: calendar)
    }

    /// Whether "Schedule block" applies: an open draft.
    public static func canSchedule(_ candidate: Candidate) -> Bool {
        isDraft(candidate)
    }

    /// Whether scheduling this draft starts it right away, because its first day has come — the
    /// app confirms that first, since it takes over from the running block.
    public static func startsWhenScheduled(
        _ candidate: Candidate, today: Date = Date(), calendar: Calendar = .current
    ) -> Bool {
        canSchedule(candidate) && !startsAfter(candidate, today, calendar)
    }

    /// Whether "Back to draft" applies (issue #574): a scheduled block still waiting for its first
    /// day, of which nothing has been trained (`hasTrainingRecord`). A started block stays started:
    /// taking it out of the running would bring back the block it superseded.
    public static func canReturnToDraft(
        _ candidate: Candidate, hasTrainingRecord: Bool, today: Date = Date(), calendar: Calendar = .current
    ) -> Bool {
        isScheduled(candidate, today: today, calendar: calendar) && !hasTrainingRecord
    }

    private static func startsAfter(_ candidate: Candidate, _ today: Date, _ calendar: Calendar) -> Bool {
        calendar.startOfDay(for: candidate.firstDay) > calendar.startOfDay(for: today)
    }

    /// Whether "Close block" may close an open block (issue #461; drafts too since #515).
    public enum CloseAvailability: Equatable, Sendable {
        /// Open and nothing of it is running: closing is allowed.
        case allowed
        /// Already closed: the action doesn't apply here.
        case notActive
        /// A workout or ride of this block holds the stopwatch slot (running or minimized).
        /// Closing would strand its time or recording, so the athlete finishes or discards it first.
        case sessionRunning
    }

    /// Decides "Close block" for an open block. `blockDayIDs` are the block's own days;
    /// `sessionDayIDs` are the day ids the running-session slots point at (the shared stopwatch
    /// and the ride state), `nil` for an empty slot. A session of another block never blocks.
    public static func closeAvailability(
        _ candidate: Candidate, blockDayIDs: Set<UUID>, sessionDayIDs: [UUID?]
    ) -> CloseAvailability {
        guard isOpen(candidate) else { return .notActive }
        let ownsSession = sessionDayIDs.contains { $0.map(blockDayIDs.contains) ?? false }
        return ownsSession ? .sessionRunning : .allowed
    }

    /// Finest-grained rule (ignores `isArchived`): the explicit override wins, falling back to
    /// completion when unset.
    public static func resolvedClosed(isClosed: Bool?, isCompleted: Bool) -> Bool {
        isClosed ?? isCompleted
    }
}

@MainActor
extension TrainingBlock {
    /// This block's `BlockLifecycle.Candidate`, deriving `isCompleted` and `firstDay` from its own
    /// days. Centralizes the day → `BlockProgress.DayCandidate` mapping, so a future edit to that
    /// mapping can't silently desync the screens and break their open/closed disjointness.
    ///
    /// Performance review M5: a block archived or pinned closed (`isClosed == true`: closed by hand,
    /// imported history, the free-rides container) is closed whatever its days say, so its days
    /// aren't walked. Its `isCompleted` then reads `true` and `firstDay` is `startDate`; both only
    /// matter for open blocks.
    public var lifecycleCandidate: BlockLifecycle.Candidate {
        if isArchived || isClosed == true {
            return BlockLifecycle.Candidate(
                id: id, isArchived: isArchived, isClosed: isClosed, isCompleted: true,
                isPlanningFinished: isPlanningFinished, firstDay: startDate
            )
        }
        let trainingDays = allDays
        let days = trainingDays.map {
            BlockProgress.DayCandidate(id: $0.id, date: $0.date, status: $0.status)
        }
        let firstDay = min(startDate, trainingDays.map(\.date).min() ?? startDate)
        return BlockLifecycle.Candidate(
            id: id,
            isArchived: isArchived,
            isClosed: isClosed,
            isCompleted: BlockProgress.isCompleted(days: days),
            isPlanningFinished: isPlanningFinished,
            firstDay: firstDay
        )
    }

    /// Whether anything of this block has been trained: a day completed or skipped, or a set
    /// logged on a day that is still open (a workout in progress). Gates "Back to draft" (#574),
    /// for a scheduled block with a day moved before its start. Issue #919: only a row holding a
    /// recorded value counts; opening a session lays out empty rows, and a look isn't training.
    public var hasTrainingRecord: Bool {
        allDays.contains(where: \.hasTrainingRecord)
    }

    /// "Schedule block" (issue #574): the draft is planned to the end. It runs from its first day
    /// on, right away when that day has come. The caller saves.
    public func schedule() {
        isPlanningFinished = true
    }

    /// "Back to draft" (issue #574): the block stops waiting for its first day until it is
    /// scheduled again. The caller checks `BlockLifecycle.canReturnToDraft` and saves.
    public func returnToDraft() {
        isPlanningFinished = false
    }
}

@MainActor
extension TrainingCycle {
    /// Whether anything of this week has been trained, by the same rule as
    /// `TrainingBlock.hasTrainingRecord`. Gates "Delete week" (issue #995).
    public var hasTrainingRecord: Bool {
        days.contains(where: \.hasTrainingRecord)
    }
}

@MainActor
extension TrainingDay {
    /// Whether the day holds anything the athlete did, the one rule every edit and delete asks
    /// (issue #1114): completed or skipped, begun (a session or ride under way), a ride's result
    /// (a reopened ride is planned again and keeps it), a skipped exercise, or a set with a
    /// recorded value (issue #919: opening a session lays out empty rows, and a look isn't training).
    public var hasTrainingRecord: Bool {
        status != .planned || startedAt != nil || rideResultData != nil || exercises.contains { exercise in
            exercise.status != .planned || exercise.loggedSets.contains(where: \.holdsRecordedValue)
        }
    }
}
