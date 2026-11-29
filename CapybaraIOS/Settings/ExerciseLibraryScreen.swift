import SwiftUI
import SwiftData
import CapybaraTraining

/// Settings sub-screen: the exercise library as one flat, alphabetical list with a search field
/// and muscle-group filter chips (issue #522) — no category drill-down. Categories stay data (the
/// export, Claude's plans) but no longer drive navigation. Tapping a row opens the editor;
/// athlete-authored exercises can be deleted with a leading swipe, built-ins never.
struct ExerciseLibraryScreen: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var allClusters: [ExerciseCategory]
    @Query private var profiles: [AthleteProfile]
    @Query private var allPhysiology: [StrengthSnapshot]
    var prefs = WeightUnitPreference()

    @State private var createRequest: CreateRequest?
    @State private var searchText = ""
    @State private var muscleFilter: MuscleGroup?
    @State private var exerciseToDelete: Exercise?

    /// The quick-create sheet's seed; `Identifiable` so a new request re-presents it.
    private struct CreateRequest: Identifiable {
        let id = UUID()
        let name: String
    }

    private var profile: AthleteProfile? {
        profiles.ownProfile
    }

    private var exercises: [Exercise] {
        ExerciseLibrary.exercises(for: profile, allMetrics: allMetrics, allClusters: allClusters)
    }

    private var results: [Exercise] {
        ExercisePicking.filtered(exercises, query: searchText, group: muscleFilter)
    }

    /// Checked against all of the profile's exercises, the set the quick sheet's duplicate rule
    /// uses — not just the (possibly root-restricted) library.
    private var creatableName: String? {
        ExercisePicking.creatableName(
            for: searchText, in: allMetrics.filter { $0.profile?.id == profile?.id }
        )
    }

    private var snapshots: [StrengthSnapshot] {
        allPhysiology.filter { $0.profile?.id == profile?.id }
    }

    private var snapshot: StrengthSnapshot? {
        PhysiologyResolver.snapshot(for: Date(), in: snapshots)
    }

    /// Built-in catalog exercises (the default library) can be edited but never deleted — they
    /// re-seed on launch and carry a marking. Everything the athlete authored is deletable.
    private func isBuiltIn(_ exercise: Exercise) -> Bool {
        ExerciseCatalog.isBuiltIn(exercise)
    }

    /// Whether the exercise carries an own recorded 1RM — deleting it drops that history, so the
    /// confirmation warns first and `delete` clears the value from the snapshots.
    private func hasOneRM(_ exercise: Exercise) -> Bool {
        OneRepMax.hasOwnValue(for: exercise.id, snapshots: snapshots)
    }

    var body: some View {
        List {
            if exercises.isEmpty {
                ContentUnavailableView(
                    "No exercises yet",
                    systemImage: "books.vertical",
                    description: Text(
                        "Main lifts carry a 1RM, variations derive theirs via a factor."
                    )
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                filterSection
                if let creatableName, profile != nil {
                    Section {
                        Button {
                            createRequest = CreateRequest(name: creatableName)
                        } label: {
                            Label("Create “\(creatableName)”", systemImage: "plus.circle")
                        }
                        .capyListRow()
                    }
                }
                if results.isEmpty {
                    if creatableName == nil {
                        ContentUnavailableView.search(text: searchText.trimmingCharacters(in: .whitespaces))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                } else {
                    Section {
                        ForEach(results) { exercise in
                            exerciseRow(exercise)
                        }
                    } footer: {
                        // swiftlint:disable:next line_length
                        Text("Built-in exercises are marked and can be edited but not deleted. Swipe right on one you added to delete it — past blocks keep its name, and any recorded 1RM is cleared.")
                    }
                }
            }
        }
        .capyListBackground()
        .searchable(text: $searchText, prompt: Text("Search or create an exercise"))
        .navigationTitle("Exercise library")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    createRequest = CreateRequest(name: searchText.trimmingCharacters(in: .whitespaces))
                } label: {
                    Label("Add exercise", systemImage: "plus")
                }
                .disabled(profile == nil)
            }
        }
        .sheet(item: $createRequest) { request in
            QuickExerciseCreateSheet(initialName: request.name)
        }
        .confirmationDialog(
            "Delete “\(exerciseToDelete?.name ?? "")”?",
            isPresented: Binding(
                get: { exerciseToDelete != nil },
                set: { if !$0 { exerciseToDelete = nil } }
            ),
            titleVisibility: .visible,
            presenting: exerciseToDelete
        ) { exercise in
            Button("Delete exercise", role: .destructive) { delete(exercise) }
        } message: { exercise in
            Text(deleteMessage(for: exercise))
        }
    }

    @ViewBuilder
    private var filterSection: some View {
        let groups = ExercisePicking.filterGroups(for: exercises)
        if !groups.isEmpty {
            Section {
                MuscleFilterChips(groups: groups, selection: $muscleFilter)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    .listRowSeparator(.hidden)
            }
        }
    }

    /// A single tappable exercise row: navigates to the editor. Athlete-authored exercises are
    /// deletable via a swipe from the leading edge (swipe right); built-ins carry no delete action.
    private func exerciseRow(_ exercise: Exercise) -> some View {
        NavigationLink {
            ExerciseEditScreen(exercise: exercise)
        } label: {
            row(exercise)
        }
        .swipeActions(edge: .leading) {
            if !isBuiltIn(exercise) {
                Button(role: .destructive) {
                    exerciseToDelete = exercise
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
        .capyListRow()
    }

    private func row(_ exercise: Exercise) -> some View {
        HStack(spacing: CapyTheme.space12) {
            CapyIconBadge(systemImage: exercise.kind.symbolName, tint: exercise.kind.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(exercise.name)
                    if isBuiltIn(exercise) {
                        builtInBadge
                    }
                }
                Text(kindCaption(exercise))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let oneRM = OneRepMax.effective(
                for: exercise, allMetrics: allMetrics, snapshot: snapshot
            ) {
                Text(verbatim: "\(IOSFormat.weight(oneRM, unit: prefs.unit)) \(prefs.unit.unitLabel)")
                    .font(.capyNum)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Small marking on the default-library exercises — distinguishes them from athlete-authored
    /// ones at a glance (they're the exercises with no delete swipe).
    private var builtInBadge: some View {
        Text("Built-in")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(CapyTheme.surfaceRaised))
            .accessibilityLabel(Text("Built-in exercise"))
    }

    private func kindCaption(_ exercise: Exercise) -> String {
        if exercise.kind == .mainLift { return String(localized: "Main lift") }
        if let baseId = exercise.oneRMBaseExerciseId {
            let baseName = allMetrics.first { $0.id == baseId }?.name ?? "—"
            let factor = IOSFormat.weight(exercise.oneRMFactor ?? 0)
            return String(localized: "Variation · \(baseName) × \(factor)")
        }
        return String(localized: "Accessory")
    }

    /// Planned-exercise slots (plan or substitution) referencing this exercise.
    private func referenceCount(of exercise: Exercise) -> Int {
        let planned = (try? modelContext.fetch(FetchDescriptor<PlannedExercise>())) ?? []
        return planned.count {
            $0.exercise?.id == exercise.id || $0.loggedExercise?.id == exercise.id
        }
    }

    /// Confirmation copy: reassures that past blocks keep the name and warns about the 1RM.
    private func deleteMessage(for exercise: Exercise) -> String {
        var parts: [String] = []
        let references = referenceCount(of: exercise)
        if references > 0 {
            parts.append(String(
                localized: "Used in \(references) workout slots — they keep its name in past blocks."
            ))
        } else {
            parts.append(String(localized: "Removes it from the library."))
        }
        if hasOneRM(exercise) {
            parts.append(String(localized: "Its recorded 1RM history is deleted too."))
        }
        return parts.joined(separator: " ")
    }

    private func delete(_ exercise: Exercise) {
        // Stamp the name onto every plan/log row that references this exercise, so past blocks
        // still read correctly once the relationship nullifies on delete (see PlannedExercise
        // .displayName — the snapshot is a pure fallback, only shown when no live exercise remains).
        let planned = (try? modelContext.fetch(FetchDescriptor<PlannedExercise>())) ?? []
        for slot in planned
        where slot.exercise?.id == exercise.id || slot.loggedExercise?.id == exercise.id {
            if slot.exerciseNameSnapshot.isEmpty, let name = slot.effectiveExercise?.name {
                slot.exerciseNameSnapshot = name
            }
        }

        // Clear any own recorded 1RM value AND source so no orphaned entry lingers in the
        // physiology snapshots.
        OneRepMax.removeExercise(exercise.id, snapshots: snapshots, context: modelContext)

        modelContext.delete(exercise)
        modelContext.saveChanges()
        exerciseToDelete = nil
    }
}
