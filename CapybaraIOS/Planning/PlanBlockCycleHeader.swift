import SwiftUI
import CapybaraTraining

/// The title above a week's card in `PlanBlockScreen` (issue #1034, like an earlier block's
/// weeks): the week's name, a Deload tag (issue #516), the week's dates and the week menu (add a
/// ride from the library, delete; issue #1005). Split out of the screen to keep its body focused
/// on layout.
struct CycleHeaderRow: View {
    let cycle: TrainingCycle
    let canAddRide: Bool
    let canDelete: Bool
    let onAddRide: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: CapyTheme.space8) {
            BlockWeekTitle(cycle: cycle)
            if canAddRide || canDelete {
                menu
            }
        }
    }

    private var menu: some View {
        Menu {
            if canAddRide {
                Button {
                    onAddRide()
                } label: {
                    Label("Add ride", systemImage: "bicycle")
                }
            }
            if canDelete {
                Button(role: .destructive) {
                    onDelete()
                } label: {
                    Label("Delete week", systemImage: "trash")
                }
            }
        } label: {
            // Issue #1098: the ⋯ alone, without a circle of its own, as on the exercise cards.
            Image(systemName: "ellipsis")
                .font(.capyLabel.weight(.semibold))
                .foregroundStyle(CapyTheme.muted)
                .frame(width: CapyTheme.minTarget, height: CapyTheme.minTarget)
                .contentShape(Rectangle())
                // A 44 pt target without making the title taller.
                .padding(.vertical, -CapyTheme.space12)
        }
        .accessibilityLabel(String(localized: "Week options"))
    }
}

/// A week's title above its card on a block's page (issue #1034), the running block's and an
/// earlier one's alike: the name as a section title, a Deload tag, and the week's dates on the
/// right, since a row shows only its weekday.
struct BlockWeekTitle: View {
    let cycle: TrainingCycle

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
            Text(cycle.name.isEmpty ? String(localized: "Week") : cycle.name)
                .capySectionTitle()
                .foregroundStyle(CapyTheme.ink)
                .accessibilityAddTraits(.isHeader)
            if cycle.isDeloadWeek {
                CapyChip(label: String(localized: "Deload"))
            }
            Spacer(minLength: CapyTheme.space8)
            if let range = Self.dateRange(cycle.sortedDays.map(\.date)) {
                Text(verbatim: range)
                    .font(.capyCaption)
                    .monospacedDigit()
                    .foregroundStyle(CapyTheme.muted)
                    .lineLimit(1)
            }
        }
    }

    /// "21 Oct – 23 Oct", or one date for a single day; nil without days.
    static func dateRange(_ dates: [Date]) -> String? {
        guard let first = dates.min(), let last = dates.max() else { return nil }
        let style = Date.FormatStyle.dateTime.day().month(.abbreviated)
        let start = first.formatted(style)
        let end = last.formatted(style)
        return start == end ? start : "\(start) – \(end)"
    }
}
