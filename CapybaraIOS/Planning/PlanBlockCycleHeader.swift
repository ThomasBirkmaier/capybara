import SwiftUI
import CapybaraTraining

/// First row of a week's section in `PlanBlockScreen`: the week's name, a Deload tag (issue
/// #516) and the week menu (delete). Split out of the screen to keep its body focused on list
/// layout.
struct CycleHeaderRow: View {
    let cycle: TrainingCycle
    let canDelete: Bool
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(cycle.name.isEmpty ? String(localized: "Week") : cycle.name)
                .font(.capyCardTitle)
            if cycle.isDeloadWeek {
                CapyChip(label: String(localized: "Deload"))
            }
            Spacer()
            if canDelete {
                menu
            }
        }
    }

    private var menu: some View {
        Menu {
            Button(role: .destructive) {
                onDelete()
            } label: {
                Label("Delete week", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .foregroundStyle(CapyTheme.muted)
                .frame(width: CapyTheme.minTarget, height: CapyTheme.minTarget)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(String(localized: "Week options"))
    }
}
