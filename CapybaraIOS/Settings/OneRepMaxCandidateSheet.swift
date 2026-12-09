import SwiftUI
import CapybaraTraining

/// Half-sheet listing exercises eligible to be promoted to a main lift (issue #353), presented
/// from `OneRepMaxSettingsScreen`'s **Track another exercise** action. Mirrors `OptionPickerSheet`'s
/// presentation/styling: a themed sheet whose rows hand the tapped exercise back and dismiss — the
/// caller performs the promotion in `onSelect`, so no second presentation races this one. Opens at
/// `.medium` but allows `.large` (issue #367): the ~250-row candidate list plus a search field and
/// keyboard leaves little of a medium sheet visible.
struct OneRepMaxCandidateSheet: View {
    let candidates: [Exercise]
    let onSelect: (Exercise) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespaces)
    }

    /// While the search field holds text the candidate list flattens to the cross-category hits,
    /// mirroring `ExerciseLibraryScreen`/`ExercisePickerSheet`. `ExerciseLibraryGrouping.search`
    /// returns catalog-seed order, but this sheet's own unfiltered list is name-ordered per
    /// `OneRepMaxCandidates.promotable` — as ONE flat list (unlike the category screens it mirrors),
    /// it must not visibly reshuffle when the query changes, so the hits are re-sorted to match.
    private var searchResults: [Exercise] {
        ExerciseLibraryGrouping.search(in: candidates, query: searchText)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            Group {
                if candidates.isEmpty {
                    ContentUnavailableView(
                        "Nothing to track",
                        systemImage: "scalemass",
                        description: Text("Every loaded exercise already has a main lift or derives its max from one.")
                    )
                } else {
                    List {
                        if !trimmedQuery.isEmpty {
                            searchSection
                        } else {
                            candidateSection(candidates)
                        }
                    }
                    .capyListBackground()
                    .searchable(text: $searchText, prompt: Text("Search exercises"))
                    // Issue #879: dragging the list hides the keyboard, so no result stays behind it.
                    .scrollDismissesKeyboard(.immediately)
                }
            }
            .navigationTitle("Track an exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    /// One selectable-candidate section — the same rows and footer for the full list and for a
    /// filtered search result, so the two can never drift.
    private func candidateSection(_ exercises: [Exercise]) -> some View {
        Section {
            ForEach(exercises) { exercise in
                Button {
                    onSelect(exercise)
                    dismiss()
                } label: {
                    row(exercise)
                }
                // Plain, else the borderless list style tints the whole label —
                // the .primary/.secondary hierarchy must resolve inside, as in
                // OptionPickerSheet's row.
                .buttonStyle(.plain)
                .capyListRow()
            }
        } footer: {
            Text("Tracking gives it its own 1RM, weight suggestions, RIR progression and PR detection")
        }
    }

    /// Flat, cross-category hits for the live query; each row hands the exercise back like the
    /// unfiltered list.
    @ViewBuilder
    private var searchSection: some View {
        if searchResults.isEmpty {
            ContentUnavailableView.search(text: trimmedQuery)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        } else {
            candidateSection(searchResults)
        }
    }

    private func row(_ exercise: Exercise) -> some View {
        HStack(spacing: CapyTheme.space12) {
            CapyIconBadge(systemImage: exercise.kind.symbolName, tint: exercise.kind.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(exercise.name)
                    .font(.capyCardHeading)
                    .foregroundStyle(.primary)
                Text(exercise.kind.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }
}
