import SwiftUI
import CapybaraTraining

/// The cycle/day sections of one block — every day from the first to the last iteration.
/// Used by an earlier block's screen (`EarlierBlockScreen`; the running block has only the Plan
/// tab's screen since issue #595); rendered inside the parent's `List`. There is NO intermediate
/// day screen: tapping a day opens it straight in training mode — the exact same surface used for logging (finished days read-only). Every day
/// opens, in any order: a missed earlier day no longer locks the later ones (issue #512).
struct BlockDaysList: View {
    let block: TrainingBlock
    /// Forwarded into every opened session — History passes `true` so a block that reads
    /// closed still opens strictly read-only (finished or not) via `TrainingSessionScreen`.
    var readOnly = false

    @Environment(AppRouter.self) private var router
    var prefs = WeightUnitPreference()

    var body: some View {
        ForEach(block.sortedCycles) { cycle in
            Section(cycle.name.isEmpty ? String(localized: "Week") : cycle.name) {
                ForEach(cycle.sortedDays) { day in
                    Button {
                        router.openWorkout(dayID: day.id, readOnly: readOnly)
                    } label: {
                        dayRow(day)
                            .contentShape(Rectangle())
                    }
                    // Plain, or the borderless list style tints the whole label —
                    // hierarchical .primary/.secondary then resolve INSIDE the tint.
                    .buttonStyle(.plain)
                    .capyListRow()
                }
            }
        }
    }

    private func dayRow(_ day: TrainingDay) -> some View {
        HStack(spacing: 10) {
            Image(systemName: day.status.symbolName)
                .foregroundStyle(statusColor(day))
            VStack(alignment: .leading, spacing: 2) {
                Text(day.date.formatted(date: .abbreviated, time: .omitted))
                    .font(.capyRowTitle)
                    .foregroundStyle(CapyTheme.ink)
                Text(summary(for: day))
                    .font(.capyRowSubtitle)
                    .foregroundStyle(CapyTheme.muted)
                    .lineLimit(2)
            }
            Spacer()
            // Issue #445: a quiet mark for a day already sent as a FIT file.
            if day.fitSharedAt != nil {
                Image(systemName: "paperplane.fill")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.faint)
                    .accessibilityLabel(String(localized: "Sent to Strava"))
            }
        }
    }

    /// A completed day's mark takes its data color (strength or ride); any other status stays grey.
    private func statusColor(_ day: TrainingDay) -> Color {
        guard day.status == .completed else { return CapyTheme.muted }
        return day.isCycling ? CapyTheme.ride : CapyTheme.strength
    }

    private func summary(for day: TrainingDay) -> String {
        if day.isCycling { return RideFormat.daySummary(day) }
        let names = day.sortedExercises.compactMap { $0.displayName }
        let tonnage = day.loggedTonnage
        if tonnage > 0 {
            let tonnageText = IOSFormat.tonnage(tonnage, unit: prefs.unit)
            return "\(names.joined(separator: ", ")) · \(tonnageText) \(prefs.unit.unitLabel)"
        }
        return names.isEmpty ? String(localized: "No exercises") : names.joined(separator: ", ")
    }
}
