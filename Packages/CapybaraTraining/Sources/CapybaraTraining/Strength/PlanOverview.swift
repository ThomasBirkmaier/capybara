import Foundation

/// The Plan tab's groups of a profile's blocks (issues #515, #574), and the one running block every
/// other screen (Today, the Ride tab, the export) agrees on.
///
/// - **Running**: of the started blocks (`BlockLifecycle.isActive`), the most recently started one
///   that isn't completed; when every started block is completed (a reopened finished block), the
///   most recently started one. Ties on the start date go to the block created last.
/// - **Scheduled**: blocks planned to the end whose first day lies ahead (`BlockLifecycle.isScheduled`),
///   next first.
/// - **Drafts**: blocks still being planned (`BlockLifecycle.isDraft`), whatever their dates, next first.
/// - **Earlier**: closed blocks, plus started blocks the running one superseded, newest first.
///   Nothing is migrated or closed for that: an older block that was still open simply shows here.
///
/// The hidden "Free rides" container (#502) is never part of any group.
nonisolated public enum PlanOverview {
    public struct Entry: Equatable, Sendable {
        public var lifecycle: BlockLifecycle.Candidate
        public var startDate: Date
        public var createdAt: Date

        public var id: UUID { lifecycle.id }

        public init(lifecycle: BlockLifecycle.Candidate, startDate: Date, createdAt: Date = .distantPast) {
            self.lifecycle = lifecycle
            self.startDate = startDate
            self.createdAt = createdAt
        }
    }

    public struct Sections: Equatable, Sendable {
        public var running: UUID?
        public var scheduled: [UUID]
        public var drafts: [UUID]
        public var earlier: [UUID]

        public init(running: UUID?, scheduled: [UUID], drafts: [UUID], earlier: [UUID]) {
            self.running = running
            self.scheduled = scheduled
            self.drafts = drafts
            self.earlier = earlier
        }
    }

    public static func runningID(
        in entries: [Entry], today: Date = Date(), calendar: Calendar = .current
    ) -> UUID? {
        let started = entries.filter { BlockLifecycle.isActive($0.lifecycle, today: today, calendar: calendar) }
        let unfinished = started.filter { !$0.lifecycle.isCompleted }
        return (unfinished.isEmpty ? started : unfinished).max(by: startsBefore)?.id
    }

    public static func sections(
        of entries: [Entry], today: Date = Date(), calendar: Calendar = .current
    ) -> Sections {
        let running = runningID(in: entries, today: today, calendar: calendar)
        let scheduled = entries
            .filter { BlockLifecycle.isScheduled($0.lifecycle, today: today, calendar: calendar) }
            .sorted(by: startsBefore)
        let drafts = entries
            .filter { BlockLifecycle.isDraft($0.lifecycle) }
            .sorted(by: startsBefore)
        let earlier = entries
            .filter { entry in
                entry.id != running && !BlockLifecycle.isInPlanning(entry.lifecycle, today: today, calendar: calendar)
            }
            .sorted { startsBefore($1, $0) }
        return Sections(
            running: running, scheduled: scheduled.map(\.id), drafts: drafts.map(\.id), earlier: earlier.map(\.id)
        )
    }

    /// The scheduled block that starts next (issue #613): what Today shows while no block runs.
    /// Drafts never count, since they never start by themselves.
    public static func nextScheduledID(
        in entries: [Entry], today: Date = Date(), calendar: Calendar = .current
    ) -> UUID? {
        entries
            .filter { BlockLifecycle.isScheduled($0.lifecycle, today: today, calendar: calendar) }
            .min(by: startsBefore)?.id
    }

    /// Whole calendar days from `today` to `firstDay`: 1 for tomorrow, 0 for today, whatever the
    /// times of day.
    public static func daysUntil(_ firstDay: Date, today: Date = Date(), calendar: Calendar = .current) -> Int {
        let from = calendar.startOfDay(for: today)
        let to = calendar.startOfDay(for: firstDay)
        return calendar.dateComponents([.day], from: from, to: to).day ?? 0
    }

    private static func startsBefore(_ lhs: Entry, _ rhs: Entry) -> Bool {
        (lhs.startDate, lhs.createdAt) < (rhs.startDate, rhs.createdAt)
    }
}

@MainActor
extension PlanOverview {
    /// The entries for the blocks of the profile with `profileID`, without the free-rides container.
    public static func entries(of blocks: [TrainingBlock], profileID: UUID?) -> [Entry] {
        blocks
            .filter { $0.profile?.id == profileID && !$0.holdsFreeRides }
            .map { Entry(lifecycle: $0.lifecycleCandidate, startDate: $0.startDate, createdAt: $0.createdAt) }
    }

    /// The running block of the profile with `profileID` among `blocks`, as `runningID` picks it.
    public static func runningBlock(
        in blocks: [TrainingBlock], profileID: UUID?, today: Date = Date(), calendar: Calendar = .current
    ) -> TrainingBlock? {
        let id = runningID(in: entries(of: blocks, profileID: profileID), today: today, calendar: calendar)
        return id.flatMap { id in blocks.first { $0.id == id } }
    }

    /// The profile's next scheduled block among `blocks`, as `nextScheduledID` picks it (issue #613).
    public static func nextScheduledBlock(
        in blocks: [TrainingBlock], profileID: UUID?, today: Date = Date(), calendar: Calendar = .current
    ) -> TrainingBlock? {
        let id = nextScheduledID(in: entries(of: blocks, profileID: profileID), today: today, calendar: calendar)
        return id.flatMap { id in blocks.first { $0.id == id } }
    }
}
