import SwiftUI
import CapybaraTraining

/// A horizontal row of muscle-group filter chips (issue #522) for the exercise picker and
/// Progress › Exercises under "All" (issue #1026): one tap selects a group, a second tap on it
/// clears the filter again. Each chip is the shared `CapyFilterChip` (design spec §2.5a).
struct MuscleFilterChips: View {
    let groups: [MuscleGroup]
    @Binding var selection: MuscleGroup?

    /// The offered groups, plus the selected one should it have dropped out (its last exercise
    /// edited away) — a selected filter always keeps a chip that clears it.
    private var shownGroups: [MuscleGroup] {
        guard let selection, !groups.contains(selection) else { return groups }
        return MuscleGroup.allCases.filter { groups.contains($0) || $0 == selection }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: CapyTheme.space8) {
                ForEach(shownGroups, id: \.self) { group in
                    chip(group)
                }
            }
            .padding(.vertical, CapyTheme.space4)
        }
    }

    private func chip(_ group: MuscleGroup) -> some View {
        let isSelected = selection == group
        return CapyFilterChip(title: group.displayName, isSelected: isSelected) {
            selection = isSelected ? nil : group
        }
    }
}
