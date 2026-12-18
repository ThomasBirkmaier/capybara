import SwiftUI
import SwiftData
import CapybaraTraining

/// Exercise picker for substitution / add-exercise (issue #522). On top the exercises used last
/// and the ones of this block, then the whole library as one alphabetical list, narrowed by the
/// search field and a muscle-group chip. A search without an exact match offers to create that
/// exercise right there with three questions (`QuickExerciseCreateSheet`). Tapping an exercise
/// selects it and dismisses.
struct ExercisePickerSheet: View {
    let exercises: [Exercise]
    /// The block being planned or trained — feeds "In this block"; nil hides that section.
    var block: TrainingBlock?
    let onSelect: (Exercise) -> Void

    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var profiles: [AthleteProfile]
    @State private var searchText = ""
    @State private var muscleFilter: MuscleGroup?
    @State private var createName: CreateRequest?
    /// The history walks behind the top sections and the chip list, computed once when the sheet
    /// opens rather than on every keystroke.
    @State private var recent: [Exercise] = []
    @State private var blockExercises: [Exercise] = []
    @State private var groups: [MuscleGroup] = []

    /// The quick-create sheet's seed; `Identifiable` so a new request re-presents it.
    private struct CreateRequest: Identifiable {
        let id = UUID()
        let name: String
    }

    /// The block's athlete (issue #579: a coached athlete's block picks from their library),
    /// else the own profile.
    private var profile: AthleteProfile? {
        block?.profile ?? profiles.ownProfile
    }

    private var isFiltering: Bool {
        !searchText.trimmingCharacters(in: .whitespaces).isEmpty || muscleFilter != nil
    }

    private var results: [Exercise] {
        ExercisePicking.filtered(exercises, query: searchText, group: muscleFilter)
    }

    /// Checked against all of the profile's exercises (not just the selectable library), the
    /// same set the quick sheet's duplicate rule uses.
    private var creatableName: String? {
        ExercisePicking.creatableName(
            for: searchText, in: allMetrics.filter { $0.profile?.id == profile?.id }
        )
    }

    /// Fills the cached sections once; the block's exercises skip those already under "Recently
    /// used".
    private func loadSections() {
        let recentList = ExercisePicking.recentlyUsed(in: exercises)
        let recentIDs = Set(recentList.map(\.id))
        recent = recentList
        blockExercises = ExercisePicking.inBlock(block, among: exercises).filter { !recentIDs.contains($0.id) }
        groups = ExercisePicking.filterGroups(for: exercises)
    }

    var body: some View {
        NavigationStack {
            List {
                if exercises.isEmpty {
                    CapyEmptyState.page("No exercises", message: "The exercises of your library appear here.")
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                } else {
                    filterSection
                    if let creatableName, profile != nil {
                        createSection(creatableName)
                    }
                    if isFiltering {
                        resultsSection
                    } else {
                        exerciseSection("Recently used", recent)
                        exerciseSection("In this block", blockExercises)
                        exerciseSection("All exercises", results)
                    }
                }
            }
            .textCase(nil)
            .capyListBackground()
            .searchable(text: $searchText, prompt: Text("Search or create an exercise"))
            // Issue #879: dragging the list hides the keyboard, so no result stays behind it.
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("Exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        createName = CreateRequest(name: searchText.trimmingCharacters(in: .whitespaces))
                    } label: {
                        Label("Add exercise", systemImage: "plus")
                    }
                    .disabled(profile == nil)
                }
            }
            .task { loadSections() }
            .sheet(item: $createName) { request in
                QuickExerciseCreateSheet(initialName: request.name, profileID: profile?.id) { created in
                    select(created)
                }
            }
        }
    }

    @ViewBuilder
    private var filterSection: some View {
        if !groups.isEmpty {
            Section {
                MuscleFilterChips(groups: groups, selection: $muscleFilter)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    .listRowSeparator(.hidden)
            }
        }
    }

    private func createSection(_ name: String) -> some View {
        Section {
            Button {
                createName = CreateRequest(name: name)
            } label: {
                Label("Create “\(name)”", systemImage: "plus.circle")
            }
            .capyListRow()
        }
    }

    @ViewBuilder
    private var resultsSection: some View {
        if results.isEmpty {
            if creatableName == nil {
                ContentUnavailableView.search(text: searchText.trimmingCharacters(in: .whitespaces))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        } else {
            Section {
                ForEach(results) { exercise in
                    row(exercise)
                }
            }
        }
    }

    @ViewBuilder
    private func exerciseSection(_ title: LocalizedStringKey, _ items: [Exercise]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { exercise in
                    row(exercise)
                }
            }
        }
    }

    private func row(_ exercise: Exercise) -> some View {
        Button {
            select(exercise)
        } label: {
            ExercisePickerRow(exercise: exercise)
        }
        .capyListRow()
    }

    private func select(_ exercise: Exercise) {
        onSelect(exercise)
        dismiss()
    }
}

/// A selectable exercise row: a per-kind icon (see `ExerciseKind.symbolName`) leading the name,
/// with the library category underneath so identically named exercises stay distinguishable.
struct ExercisePickerRow: View {
    let exercise: Exercise

    var body: some View {
        HStack(spacing: CapyTheme.space12) {
            CapyIconBadge(systemImage: exercise.kind.symbolName)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(exercise.name)
                    .font(.capyRowTitle)
                    .foregroundStyle(CapyTheme.ink)
                if let categoryTitle = ExerciseLibraryGrouping.searchSubtitle(for: exercise) {
                    Text(categoryTitle)
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
        }
    }
}
