import Foundation
import CapybaraDesignTokens

/// Builds the "This week" widget's snapshot (issue #962) from the athlete's blocks: the sessions
/// of the running block, and of the block scheduled next, from this week's Monday on for two
/// weeks, plus the next session still to do if it lies later. Pure over lightweight candidates,
/// so it is unit-testable; `snapshot(blocks:…)` maps the models in.
nonisolated public enum WeekSnapshotBuilder {
    /// How many days from this week's Monday the snapshot covers: this week and the next, so a
    /// Monday the app didn't see still shows its plan.
    public static let coveredDays = 14

    /// One day of a block, as the snapshot needs it.
    public struct Candidate: Equatable, Sendable {
        public var date: Date
        public var status: TrainingDayStatus
        public var isCycling: Bool
        /// The ride's name; empty on strength days.
        public var rideName: String
        /// `TrainingDay.scheduledStartMinute`.
        public var startMinute: Int?

        public init(
            date: Date, status: TrainingDayStatus, isCycling: Bool, rideName: String = "", startMinute: Int? = nil
        ) {
            self.date = date
            self.status = status
            self.isCycling = isCycling
            self.rideName = rideName
            self.startMinute = startMinute
        }
    }

    /// The snapshot of `days` at `now`.
    /// - Parameters:
    ///   - themeRawValue: the athlete's color scheme, for the widget's colors.
    ///   - strengthTitle: the title of a strength session ("Strength", localized by the app).
    ///   - rideTitle: the title of a ride without a name ("Ride").
    public static func snapshot(
        days: [Candidate], themeRawValue: String?, strengthTitle: String, rideTitle: String,
        now: Date, calendar: Calendar = .current
    ) -> WeekSnapshot {
        let weekStart = WeekSnapshot.weekStart(of: now, calendar: calendar)
        let end = calendar.date(byAdding: .day, value: coveredDays, to: weekStart) ?? weekStart
        let todayStart = calendar.startOfDay(for: now)
        // Stable date order: ties keep the block's own day order.
        let ordered = days.enumerated().sorted { lhs, rhs in
            lhs.element.date != rhs.element.date ? lhs.element.date < rhs.element.date : lhs.offset < rhs.offset
        }.map(\.element)
        var picked = ordered.filter { $0.date >= weekStart && $0.date < end }
        let hasOpenAhead = picked.contains { $0.status == .planned && calendar.startOfDay(for: $0.date) >= todayStart }
        if !hasOpenAhead, let later = ordered.first(where: { $0.status == .planned && $0.date >= end }) {
            picked.append(later)
        }
        let sessions = picked.map { day in
            WeekSnapshot.Session(
                day: calendar.startOfDay(for: day.date),
                isRide: day.isCycling,
                status: status(of: day.status),
                title: day.isCycling ? (day.rideName.isEmpty ? rideTitle : day.rideName) : strengthTitle,
                startMinute: day.status == .planned ? day.startMinute : nil
            )
        }
        return WeekSnapshot(themeRawValue: themeRawValue, weekStart: weekStart, sessions: sessions)
    }

    private static func status(of status: TrainingDayStatus) -> WeekSnapshot.Status {
        switch status {
        case .planned: .planned
        case .completed: .done
        case .skipped: .skipped
        }
    }
}

@MainActor
extension WeekSnapshotBuilder {
    /// The snapshot of the own profile's running block and the block scheduled next among
    /// `blocks` — the blocks the Today tab shows — with the done and skipped days of the
    /// profile's other blocks that aren't drafts (review 55): the block that closed itself with
    /// the week's last session, one left behind by a block started mid-week, and the Ride tab's
    /// free rides. Their planned days stay out; what is still to do comes from the running and
    /// the next block alone.
    public static func snapshot( // swiftlint:disable:this function_parameter_count
        blocks: [TrainingBlock], profileID: UUID?, themeRawValue: String?, strengthTitle: String,
        rideTitle: String, now: Date, calendar: Calendar = .current
    ) -> WeekSnapshot {
        let running = PlanOverview.runningBlock(in: blocks, profileID: profileID, today: now, calendar: calendar)
        let next = PlanOverview.nextScheduledBlock(in: blocks, profileID: profileID, today: now, calendar: calendar)
        var seen = Set<UUID>()
        var candidates: [Candidate] = []
        for block in [running, next].compactMap({ $0 }) {
            guard seen.insert(block.id).inserted else { continue }
            candidates += block.allDays.map(candidate)
        }
        for block in blocks where block.profile?.id == profileID && !seen.contains(block.id) {
            guard block.holdsFreeRides || !BlockLifecycle.isDraft(block.lifecycleCandidate) else { continue }
            candidates += block.allDays.filter { $0.status != .planned }.map(candidate)
        }
        return snapshot(
            days: candidates, themeRawValue: themeRawValue, strengthTitle: strengthTitle,
            rideTitle: rideTitle, now: now, calendar: calendar
        )
    }

    private static func candidate(_ day: TrainingDay) -> Candidate {
        Candidate(
            date: day.date, status: day.status, isCycling: day.isCycling, rideName: day.rideName,
            startMinute: day.scheduledStartMinute
        )
    }
}
