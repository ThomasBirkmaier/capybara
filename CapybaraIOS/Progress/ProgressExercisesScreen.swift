import SwiftUI
import SwiftData
import CapybaraTraining

/// Progress › Exercises (issue #1026): the one list of the exercises, which replaced "All
/// exercises" here (issue #520) and the exercise library in Settings (issue #522). Above it the
/// search ("Search or create an exercise") and "Trained / All", starting on Trained:
///
/// - **Trained**: every main lift and every exercise with logged history.
/// - **All**: the whole library of the athlete the tab shows, with the muscle-group chips, the
///   "Built-in" tag, each exercise's kind and its working 1RM; an exercise the athlete added is
///   deleted from its long-press menu after a confirmation, a built-in one never.
///
/// Issue #1034: the rows share one card on the ground (`CapyRowGroup`), like Ride › All rides, and
/// the page has one way to add: the plus in the bar, a menu with a new exercise (for the athlete
/// shown, issue #579) and **Track another exercise** (issue #353), which makes another exercise a
/// main lift. A search looks through the whole library whichever list is picked
/// (`ExerciseListing`), with "Create “…”" when no exercise has that name. A tap always opens the
/// exercise's page on the tab's path, a main lift its lift page (issue #978); the pencil there
/// edits it (issue #1011).
struct ProgressExercisesScreen: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [AthleteProfile]
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var allClusters: [ExerciseCategory]
    @Query private var allPhysiology: [StrengthSnapshot]
    var prefs = WeightUnitPreference()
    private var storeChanges = StoreChanges.shared

    @State private var scope = ExerciseListScope.trained
    @State private var search = ""
    @State private var muscleFilter: MuscleGroup?
    /// The ids of the library's exercises with logged history, read again after every save
    /// rather than walking every exercise's sets on each keystroke of the search.
    @State private var withHistory: Set<UUID> = []
    @State private var showCandidates = false
    @State private var createRequest: CreateRequest?
    @State private var exerciseToDelete: Exercise?

    /// The quick-create sheet's seed; `Identifiable` so a new request re-presents it.
    private struct CreateRequest: Identifiable {
        let id = UUID()
        let name: String
    }

    /// Issue #714: the athlete the tab shows, the own profile unless a coached one is picked.
    private var profile: AthleteProfile? {
        profiles.progressProfile(selected: router.progressAthleteID)
    }

    private var library: [Exercise] {
        ExerciseLibrary.exercises(for: profile, allMetrics: allMetrics, allClusters: allClusters)
    }

    private var query: String { search.trimmingCharacters(in: .whitespaces) }

    /// Checked against all of the profile's exercises, the set the quick sheet's duplicate rule
    /// uses, not just the (possibly root-restricted) library.
    private var creatableName: String? {
        guard profile != nil else { return nil }
        return ExercisePicking.creatableName(
            for: search, in: allMetrics.filter { $0.profile?.id == profile?.id }
        )
    }

    private var snapshot: StrengthSnapshot? {
        PhysiologyResolver.snapshot(for: Date(), in: allPhysiology.filter { $0.profile?.id == profile?.id })
    }

    var body: some View {
        let library = self.library
        let listsLibrary = ExerciseListing.listsLibrary(scope: scope, query: search)
        let shown = ExerciseListing.listed(
            library, scope: scope, query: search, group: muscleFilter, withHistory: withHistory
        )
        let creatableName = self.creatableName
        let snapshot = self.snapshot
        ScrollView {
            LazyVStack(alignment: .leading, spacing: CapyTheme.sectionTitleGap) {
                scopePicker
                if library.isEmpty {
                    CapyEmptyState.page(
                        "No exercises yet",
                        message: "Main lifts carry a 1RM, variations derive theirs via a factor."
                    )
                } else {
                    if scope == .all {
                        filterChips(library)
                    }
                    results(shown, listsLibrary: listsLibrary, creatableName: creatableName, snapshot: snapshot)
                }
            }
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.top, CapyTheme.space8)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
        .searchable(text: $search, prompt: Text("Search or create an exercise"))
        // Issue #879: dragging the list hides the keyboard, so no result stays behind it.
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Exercises")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Issue #1034: the page's one way to add, both kinds of adding in its menu.
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        createRequest = CreateRequest(name: query)
                    } label: {
                        Label("New exercise", systemImage: "plus")
                    }
                    Button {
                        showCandidates = true
                    } label: {
                        Label("Track another exercise", systemImage: "chart.line.uptrend.xyaxis")
                    }
                } label: {
                    Label("Add exercise", systemImage: "plus")
                }
                .disabled(profile == nil)
            }
        }
        .sheet(item: $createRequest) { request in
            // Issue #579: created for the athlete the tab shows. A new exercise has no history
            // yet, so the list moves to All, where it stands.
            QuickExerciseCreateSheet(initialName: request.name, profileID: profile?.id) { _ in
                scope = .all
            }
        }
        .sheet(isPresented: $showCandidates) {
            OneRepMaxCandidateSheet(candidates: OneRepMaxCandidates.promotable(from: library)) { exercise in
                promote(exercise)
            }
        }
        .task(id: storeChanges.generation) {
            withHistory = Set(self.library.filter { ExerciseHistory.hasHistory(for: $0) }.map(\.id))
        }
    }

    // MARK: - Sections

    private var scopePicker: some View {
        Picker("Show", selection: $scope) {
            Text("Trained").tag(ExerciseListScope.trained)
            Text("All").tag(ExerciseListScope.all)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    @ViewBuilder
    private func filterChips(_ library: [Exercise]) -> some View {
        let groups = ExercisePicking.filterGroups(for: library)
        if !groups.isEmpty {
            MuscleFilterChips(groups: groups, selection: $muscleFilter)
        }
    }

    /// The "Create “…”" row for a new name, then the listed exercises in one card, or what stands
    /// in for them.
    @ViewBuilder
    private func results(
        _ shown: [Exercise], listsLibrary: Bool, creatableName: String?, snapshot: StrengthSnapshot?
    ) -> some View {
        if let creatableName {
            Button {
                createRequest = CreateRequest(name: creatableName)
            } label: {
                Label("Create “\(creatableName)”", systemImage: "plus.circle")
                    .font(.capyRowTitle.weight(.medium))
                    .foregroundStyle(CapyTheme.accentText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .capyRowCard()
            }
            .buttonStyle(.capyPress)
        }
        if shown.isEmpty {
            if !listsLibrary {
                CapyEmptyState.page(
                    "No history yet",
                    message: "Complete a session to start the history of its exercises."
                )
            } else if creatableName == nil {
                // The iOS pattern for a search without results (design language §6).
                ContentUnavailableView.search(text: query)
            }
        } else {
            CapyRowGroup {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, exercise in
                    if index > 0 { CapyRowDivider(afterBadge: true) }
                    exerciseRow(exercise, showsBuiltIn: listsLibrary, snapshot: snapshot)
                }
            }
            if listsLibrary {
                Text("Built-in exercises are marked and can't be deleted. Touch and hold one you added to delete it.")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
        }
    }

    // MARK: - Rows

    /// One exercise: a tap opens its page; one the athlete added is deleted from its long-press
    /// menu (issue #1034: no list, so no swipe), a built-in one carries no delete action.
    private func exerciseRow(
        _ exercise: Exercise, showsBuiltIn: Bool, snapshot: StrengthSnapshot?
    ) -> some View {
        Button {
            router.progressPath.append(
                exercise.kind == .mainLift ? .lift(exercise.id) : .exercise(exercise.id)
            )
        } label: {
            row(exercise, showsBuiltIn: showsBuiltIn, snapshot: snapshot)
        }
        .buttonStyle(.capyPress)
        .capyRowMenu(isEnabled: !ExerciseCatalog.isBuiltIn(exercise)) {
            Button(role: .destructive) {
                exerciseToDelete = exercise
            } label: {
                Label("Delete exercise", systemImage: "trash")
            }
        }
        .accessibilityActions {
            if !ExerciseCatalog.isBuiltIn(exercise) {
                Button(String(localized: "Delete exercise")) { exerciseToDelete = exercise }
            }
        }
        // Issue #1098: asked at the exercise's row.
        .rowConfirmation(Text("Delete “\(exercise.name)”?"), pending: $exerciseToDelete, for: exercise) {
            Button("Delete exercise", role: .destructive) {
                CapyHaptics.play(.deleteConfirmed)
                delete(exercise)
            }
        } message: {
            // Counted only for the asked row: the message fetches every planned slot.
            if exerciseToDelete?.id == exercise.id {
                Text(deleteMessage(for: exercise))
            }
        }
    }

    /// The library's row: the kind's symbol, the name with the "Built-in" tag (in the library's
    /// list, so it tells the deletable ones apart), the kind below and the working 1RM.
    private func row(
        _ exercise: Exercise, showsBuiltIn: Bool, snapshot: StrengthSnapshot?
    ) -> some View {
        HStack(spacing: CapyTheme.space12) {
            CapyIconBadge(systemImage: exercise.kind.symbolName)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(exercise.name)
                        .font(.capyRowTitle)
                        .foregroundStyle(CapyTheme.ink)
                    if showsBuiltIn, ExerciseCatalog.isBuiltIn(exercise) {
                        CapyTag(label: String(localized: "Built-in"))
                            .accessibilityLabel(Text("Built-in exercise"))
                    }
                }
                Text(kindCaption(exercise))
                    .font(.capyRowSubtitle)
                    .foregroundStyle(CapyTheme.muted)
            }
            Spacer()
            if let oneRM = OneRepMax.effective(for: exercise, allMetrics: allMetrics, snapshot: snapshot) {
                ValueUnitText(IOSFormat.weight(oneRM, unit: prefs.unit), unit: prefs.unit.unitLabel, size: .rowValue)
            }
            CapyRowChevron()
        }
        .capyGroupRow()
    }

    private func kindCaption(_ exercise: Exercise) -> String {
        if exercise.kind == .mainLift { return String(localized: "Main lift") }
        if let baseId = exercise.oneRMBaseExerciseId {
            let baseName = allMetrics.first { $0.id == baseId }?.name ?? "—"
            let factor = IOSFormat.weight(exercise.oneRMFactor ?? 0)
            return String(localized: "Variation · \(baseName) × \(factor)")
        }
        // Review CR20: warm-ups, mobility, stretches and rehab by their own kind.
        return exercise.kind.displayName
    }

    // MARK: - Actions

    /// Promotes `exercise` to `.mainLift`: deliberately the ONLY field this writes; the list
    /// shows it under Trained at once.
    private func promote(_ exercise: Exercise) {
        exercise.kind = .mainLift
        modelContext.saveChanges()
    }

    /// The question's one sentence (issue #1098): past blocks keep the name, but its logged sets count
    /// for no exercise any more (issue #1114), and its 1RM history goes.
    private func deleteMessage(for exercise: Exercise) -> String {
        let slots = (try? modelContext.fetch(FetchDescriptor<PlannedExercise>())) ?? []
        let references = slots.count {
            $0.exercise?.id == exercise.id || $0.loggedExercise?.id == exercise.id
        }
        let sets = ExerciseLibrary.recordedSetCount(of: exercise, in: slots)
        // One word for a session; a slot is a planned exercise in one.
        let stays = switch (sets, references) {
        case (0, 0): String(localized: "It's taken out of the library")
        case (0, 1): String(localized: "It's planned once, and that session keeps its name")
        case (0, _): String(localized: "It's planned \(references) times, and those sessions keep its name")
        case (1, _): String(localized: "Its logged set keeps the name but no longer counts in your load")
        default: String(localized: "Its \(sets) logged sets keep the name but no longer count in your load")
        }
        let snapshots = allPhysiology.filter { $0.profile?.id == exercise.profile?.id }
        guard OneRepMax.hasOwnValue(for: exercise.id, snapshots: snapshots) else { return stays + "." }
        return stays + "; " + String(localized: "its recorded 1RM history goes too.")
    }

    /// Issue #899: the name stays in past blocks, the 1RM entries go (`ExerciseLibrary.delete`).
    private func delete(_ exercise: Exercise) {
        ExerciseLibrary.delete(exercise, context: modelContext)
        exerciseToDelete = nil
    }
}
