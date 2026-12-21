import SwiftUI
import CapybaraTraining

/// The weeks of one block — every day from the first to the last iteration, each week's title
/// above one card of its days (issue #1034), each day with the week strip's mark.
/// Used by an earlier block's screen (`EarlierBlockScreen`; the running block has only the Plan
/// tab's screen since issue #595); rendered inside the parent's stack. There is NO intermediate
/// day screen: tapping a day opens it straight in training mode — the exact same surface used for logging (finished days read-only). Every day
/// opens, in any order: a missed earlier day no longer locks the later ones (issue #512).
///
/// Each row says what the session achieved (`EarlierBlockSessions`): the weekday with its main
/// lifts as in the running block, then the lead lift's top set and estimated 1RM, and a tag only
/// where the session set a best or left the plan. A ride shows its time and average power.
struct BlockDaysList: View {
    let block: TrainingBlock
    /// Forwarded into every opened session — History passes `true` so a block that reads
    /// closed still opens strictly read-only (finished or not) via `TrainingSessionScreen`.
    var readOnly = false
    /// The trained strength sessions' results by day id; empty while they are worked out.
    var results: [UUID: EarlierBlockSessions.Result] = [:]

    @Environment(AppRouter.self) private var router
    var prefs = WeightUnitPreference()

    private var text: StrengthSummaryText { StrengthSummaryText(unit: prefs.unit) }

    var body: some View {
        // Issue #1034: a closed block has ended, so a session is missed only before its last one.
        let marks = BlockDayMark.marks(block: block, hasEnded: true)
        ForEach(block.sortedCycles) { cycle in
            VStack(alignment: .leading, spacing: CapyTheme.sectionTitleGap) {
                BlockWeekTitle(cycle: cycle)
                let days = cycle.sortedDays
                if !days.isEmpty {
                    CapyRowGroup {
                        ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                            if index > 0 { CapyRowDivider(afterMark: true) }
                            Button {
                                router.openWorkout(dayID: day.id, readOnly: readOnly)
                            } label: {
                                dayRow(day, mark: marks[day.id] ?? .planned)
                                    .capyGroupRow()
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func dayRow(_ day: TrainingDay, mark: BlockDayMark) -> some View {
        let tags = tags(for: day)
        return HStack(spacing: CapyTheme.space12) {
            CapySessionRowMark(isCycling: day.isCycling, mark: mark)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title(day))
                    .font(.capyRowTitle)
                    .foregroundStyle(CapyTheme.ink)
                    .capySingleLine()
                Text(verbatim: subtitle(day))
                    .font(.capyRowSubtitle.monospacedDigit())
                    .foregroundStyle(CapyTheme.muted)
                    .lineLimit(2)
                if !tags.isEmpty {
                    // Side by side where they fit, else one under the other (large type).
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: CapyTheme.space4) { tagViews(tags) }
                        VStack(alignment: .leading, spacing: CapyTheme.space4) { tagViews(tags) }
                    }
                    .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Issue #445: a quiet mark for a day already sent as a FIT file.
            if day.fitSharedAt != nil {
                Image(systemName: "paperplane.fill")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.faint)
                    .accessibilityLabel(String(localized: "Sent to Strava"))
            }
            CapyRowChevron()
        }
        .accessibilityElement(children: .combine)
        // The row shows only the weekday; VoiceOver hears the mark and the date too.
        .accessibilityValue(Text(verbatim: spokenValue(day, mark: mark)))
    }

    /// "done, 21 Oct 2026"
    private func spokenValue(_ day: TrainingDay, mark: BlockDayMark) -> String {
        let date = day.date.formatted(date: .abbreviated, time: .omitted)
        return "\(CapySessionRowMark.spoken(mark)), \(date)"
    }

    @ViewBuilder
    private func tagViews(_ tags: [RowTag]) -> some View {
        ForEach(tags) { tag in
            CapyTag(label: tag.label, tint: tag.tint)
        }
    }

    // MARK: - Text

    private func title(_ day: TrainingDay) -> String {
        guard day.isCycling else { return day.strengthRowTitle }
        let weekday = day.date.formatted(.dateTime.weekday(.abbreviated))
        let name = day.rideName.isEmpty ? String(localized: "Ride") : day.rideName
        return "\(weekday) · \(name)"
    }

    /// The session's result; the date where there is none.
    private func subtitle(_ day: TrainingDay) -> String {
        let date = day.date.formatted(date: .abbreviated, time: .omitted)
        if day.isCycling {
            guard day.status == .completed else { return date }
            var parts: [String] = []
            if let seconds = day.rideResult?.durationSeconds ?? day.durationSeconds {
                parts.append(RideFormat.minutes(Int(clampingRounded: seconds)))
            }
            if let power = day.rideResult?.avgPower { parts.append("\(Int(clampingRounded: power)) W") }
            return parts.isEmpty ? date : parts.joined(separator: " · ")
        }
        guard day.status == .completed, let result = results[day.id] else { return date }
        guard result.hasSets else { return String(localized: "No sets logged") }
        guard let topSet = result.topSet else { return date }
        // The title names the planned main lifts; the lead goes in front unless it is the only one.
        var line = topSet.name == day.strengthSummary
            ? text.topSet(topSet)
            : "\(topSet.name) \(text.topSet(topSet))"
        if let estimate = result.estimatedOneRM {
            line += " · " + String(localized: "e1RM \(text.weight(text.roundedToTenth(estimate)))")
            if let change = result.oneRMChange {
                line += " (\(text.signedWeight(change)))"
            }
        }
        return line
    }

    // MARK: - Tags

    private struct RowTag: Identifiable {
        let label: String
        let tint: Color?
        var id: String { label }
    }

    /// A best in the success style, a departure from the plan in the caution style, a skipped day
    /// neutral. A session that went as planned gets none.
    private func tags(for day: TrainingDay) -> [RowTag] {
        if day.status == .skipped {
            return [RowTag(label: String(localized: "Skipped"), tint: nil)]
        }
        guard let result = results[day.id] else { return [] }
        return result.marks.map { mark in
            switch mark {
            case .record:
                RowTag(label: String(localized: "★ Best"), tint: CapyTheme.success)
            case let .setsMissing(done, planned):
                RowTag(label: String(localized: "\(done) of \(planned) sets"), tint: CapyTheme.caution)
            case let .setsShort(full, compared):
                RowTag(label: String(localized: "\(full) of \(compared) full reps"), tint: CapyTheme.caution)
            case let .rpeAbovePlan(deviation):
                RowTag(label: String(localized: "RPE \(IOSFormat.signedRPEPoints(deviation))"), tint: CapyTheme.caution)
            }
        }
    }
}
