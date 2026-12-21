import SwiftUI
import SwiftData
import CapybaraTraining

/// Full-screen day plan — the training-mode surface, but for targets: exercise cards with one
/// row per planned set. Outside edit mode they are the same cards as a trained day
/// (`SetTableCard`, issue #1030), so scrolling can't change the plan by accident; "Edit" in the
/// toolbar swaps in the editor cards (`PlanExerciseCardView`). In edit mode a tap on a row
/// opens the wheel sheet (`PlanSetWheelSheet`); every set stands on its own (per-set plan,
/// `SetPlan`): a single set's wheels edit only that row; a uniform plan collapses back into the
/// exercise-level base (`PlannedExercise.updateSetPlans`). "+ set"/swipe-left adjust the set
/// count, a ghost card adds exercises, and "Done" asks once whether the changes also go to the
/// coming weeks. The cards scroll freely as one plain list (issue #806), every card at full
/// height; touch-and-hold on a name moves the exercise up or down, and a newly added exercise
/// scrolls into view. Where the training header carries the stopwatch, this one carries the day's
/// date, which edit mode moves (issue #788), and "Start training" under the cards once the session
/// lies on today. Its head is the one every day page shares (`DayPageHeader`, issue #1032).
struct PlanDayScreen: View {
    let dayID: UUID

    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppRouter.self) private var router
    @Query private var days: [TrainingDay]
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var allClusters: [ExerciseCategory]
    @Query private var allPhysiology: [StrengthSnapshot]

    var prefs = WeightUnitPreference()

    @State private var substituting: PlannedExercise?
    @State private var showAddExercise = false
    @State private var exerciseToRemove: PlannedExercise?
    /// Issue #569: the day asked to be deleted.
    @State private var dayToDelete: TrainingDay?
    /// Issue #516: this visit's edits, offered for the same day of the coming weeks.
    @State private var changes = PlanChangeLog()
    /// Edit mode: only here do the cards change the plan.
    @State private var isEditing = false
    /// An exercise just added, scrolled into view once its card exists.
    @State private var scrollTarget: UUID?
    /// The wheel sheet open for a row of a card.
    @State private var wheelRequest: PlanWheelRequest?
    /// "Done" with changes that fit later weeks: "Also apply to the coming weeks?".
    @State private var asksComingWeeks = false

    private var day: TrainingDay? { days.first { $0.id == dayID } }
    private var profile: AthleteProfile? { day?.cycle?.block?.profile }
    /// Issue #734: the athlete's load curves, learned once for this screen.
    @State private var curveMemo = LoadCurveMemo()
    private var loadCurves: LoadCurves { curveMemo.curves(for: profile) }

    private var snapshots: [StrengthSnapshot] {
        allPhysiology.filter { $0.profile?.id == profile?.id }
    }

    private var libraryExercises: [Exercise] {
        ExerciseLibrary.exercises(for: profile, allMetrics: allMetrics, allClusters: allClusters)
    }

    var body: some View {
        VStack(spacing: 0) {
            if let day {
                cards(day)
            } else {
                CapyEmptyState.page("Training day not found", message: "It may have been deleted.")
            }
        }
        .background(CapyTheme.background)
        .navigationTitle(day.map { DayHeading.strengthName(of: $0).text } ?? "")
        .navigationBarTitleDisplayMode(.inline)
        // Edit mode ends only through "Done", so the question about the coming weeks can't be
        // skipped by going back.
        .navigationBarBackButtonHidden(isEditing)
        // Issue #569: a day planned by mistake goes from here too.
        .toolbar {
            if let day {
                ToolbarItem(placement: .topBarTrailing) {
                    if isEditing {
                        Button("Done") { finishEditing(day) }
                            .fontWeight(.semibold)
                    } else {
                        // Issue #1032: "Edit" in sight, what the page is mostly opened for; only
                        // the rare delete stays in the menu.
                        HStack(spacing: CapyTheme.space12) {
                            Button("Edit") {
                                withAnimation(.easeInOut(duration: 0.2)) { isEditing = true }
                            }
                            Menu {
                                Button("Delete session", systemImage: "trash", role: .destructive) {
                                    dayToDelete = day
                                }
                            } label: {
                                Label("Session", systemImage: "ellipsis.circle")
                            }
                        }
                    }
                }
            }
        }
        .sessionDeleteConfirmation($dayToDelete)
        .sheet(item: $wheelRequest) { request in
            PlanSetWheelSheet(request: request, unit: prefs.unit) { values in
                applyWheels(values, for: request)
            }
        }
        .confirmationDialog(
            "Also apply to the coming weeks?",
            isPresented: $asksComingWeeks,
            titleVisibility: .visible
        ) {
            if let day {
                let count = PlanPropagation.targetDays(after: day).count
                Button("Apply to \(count) weeks") {
                    applyToComingWeeks(from: day)
                    endEditing()
                }
                Button("Only this week") {
                    changes.clear()
                    endEditing()
                }
            }
            Button("Keep editing", role: .cancel) {}
        } message: {
            Text("The same changes for this day in the later weeks that aren't trained yet. Their progression stays.")
        }
        .sheet(item: $substituting) { exercise in
            ExercisePickerSheet(exercises: libraryExercises, block: day?.cycle?.block) { selected in
                if let previous = exercise.exercise, previous.id != selected.id {
                    changes.record(.replaceExercise(from: previous.id, to: selected.id), on: exercise.id)
                }
                // A weight planned for a different load mode means nothing for the new exercise
                // (60 kg Lat Pulldown → "+60 kg" Pull-Up), so it doesn't carry over (#430).
                if let previous = exercise.exercise, previous.load != selected.load {
                    exercise.clearPlannedWeights()
                }
                exercise.exercise = selected
                seedTimeTargetIfNeeded(exercise, for: selected)
                seedRepsTargetIfNeeded(exercise, for: selected)
                modelContext.saveChanges()
            }
        }
        .sheet(isPresented: $showAddExercise) {
            ExercisePickerSheet(exercises: libraryExercises, block: day?.cycle?.block) { selected in
                if let day { addExercise(selected, to: day) }
            }
        }
        .confirmationDialog(
            "Remove “\(exerciseToRemove?.effectiveExercise?.name ?? "")”?",
            isPresented: Binding(
                get: { exerciseToRemove != nil },
                set: { if !$0 { exerciseToRemove = nil } }
            ),
            titleVisibility: .visible,
            presenting: exerciseToRemove
        ) { exercise in
            Button("Remove exercise", role: .destructive) {
                CapyHaptics.play(.deleteConfirmed)
                remove(exercise)
            }
        }
    }

    // MARK: - Header

    /// Issue #1032: the head every day page shares. In edit mode the date opens a calendar and the
    /// session moves there (issue #788), even ahead of the block's start (which starts the block,
    /// after a question).
    private func header(_ day: TrainingDay) -> some View {
        DayPageHeader(
            date: day.date, kind: String(localized: "Strength"), week: day.cycle?.name,
            title: DayHeading.strengthName(of: day).text,
            chips: DayHeading.plannedFigures(of: day, plannedTonnage: plannedTonnage(day)).chips(unit: prefs.unit)
        ) {
            PlanSessionDatePicker(day: day, isEnabled: isEditing)
        }
    }

    // MARK: - Coming weeks (issue #516)

    /// "Done": the changes of this visit are offered for the same day of the coming weeks once,
    /// here, instead of a band that slid in under the thumb while a value was still changing.
    private func finishEditing(_ day: TrainingDay) {
        if !changes.isEmpty, !PlanPropagation.targetDays(after: day).isEmpty {
            asksComingWeeks = true
        } else {
            changes.clear()
            endEditing()
        }
    }

    private func endEditing() {
        withAnimation(.easeInOut(duration: 0.2)) { isEditing = false }
    }

    private func applyToComingWeeks(from day: TrainingDay) {
        PlanPropagation.apply(
            changes, from: day, context: modelContext,
            using: PlanPropagation.Context(
                exercise: { id in allMetrics.first { $0.id == id } },
                weightStep: weightStep(for:)
            )
        )
        changes.clear()
    }

    // MARK: - Cards

    private func cards(_ day: TrainingDay) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 14) {
                    header(day)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(day.sortedExercises) { exercise in
                        card(for: exercise, on: day)
                            .id(exercise.id)
                    }
                    // An empty day keeps the card that adds an exercise, which starts edit mode.
                    if isEditing || day.sortedExercises.isEmpty {
                        AddExerciseCard { showAddExercise = true }
                    }
                    // Issue #1032: one wide start under the plan, as on a ride's day.
                    if !isEditing, day.startsFromPlan() {
                        PrimaryTintButton(title: "Start training", systemImage: "play.fill", expands: true) {
                            router.openWorkout(dayID: day.id)
                        }
                        .padding(.top, CapyTheme.space8)
                    }
                }
                .padding(.horizontal, CapyTheme.screenMargin)
                .padding(.bottom, CapyTheme.space20)
            }
            .onChange(of: scrollTarget) { _, target in
                guard let target else { return }
                withAnimation(CapyTheme.Motion.move(reduceMotion: reduceMotion)) {
                    proxy.scrollTo(target, anchor: .top)
                }
                scrollTarget = nil
            }
        }
    }

    /// Moves an exercise one place up (-1) or down (+1) and stores the order; `nil` when it
    /// can't move that way (already first or last), so the menu leaves the entry out.
    private func move(_ exercise: PlannedExercise, by delta: Int, in day: TrainingDay) -> (() -> Void)? {
        let order = day.sortedExercises.map(\.id)
        guard ExerciseReorder.moved(order: order, id: exercise.id, by: delta) != nil else { return nil }
        return {
            let current = day.sortedExercises.map(\.id)
            guard let moved = ExerciseReorder.moved(order: current, id: exercise.id, by: delta) else { return }
            withAnimation(CapyTheme.Motion.move(reduceMotion: reduceMotion)) {
                ExerciseReorder.apply(order: moved, to: day.sortedExercises)
            }
            modelContext.saveChanges()
        }
    }

    /// Issue #1030: outside edit mode the plan shows the same card as a trained day, one row per
    /// set; edit mode keeps the editor card with its wheels and "One line for all sets".
    @ViewBuilder
    private func card(for exercise: PlannedExercise, on day: TrainingDay) -> some View {
        let setRows = self.rows(for: exercise, on: day.date)
        if isEditing {
            editorCard(for: exercise, rows: setRows, on: day)
        } else {
            let content = SetTableContent(exercise: exercise, unit: prefs.unit)
            SetTableCard(
                name: content.name, accent: content.accent,
                shortForm: content.plannedShortForm(setRows), columns: content.columns,
                rows: content.plannedRows(setRows), tags: content.tags
            )
        }
    }

    private func editorCard(
        for exercise: PlannedExercise, rows setRows: [PlanSetRow], on day: TrainingDay
    ) -> some View {
        PlanExerciseCardView(
            exercise: exercise,
            rows: setRows,
            unit: prefs.unit,
            isEditing: isEditing,
            actions: PlanExerciseCardActions(
                edit: { scope in openWheels(scope, for: exercise, rows: setRows) },
                toggleAMRAP: { index in toggleAMRAP(at: index, exercise: exercise) },
                addSet: { addSet(to: exercise) },
                removeSet: { index in removeSetOrExercise(at: index, exercise: exercise) },
                substitute: { substituting = exercise },
                remove: { exerciseToRemove = exercise },
                moveUp: move(exercise, by: -1, in: day),
                moveDown: move(exercise, by: 1, in: day)
            )
        )
    }

    // MARK: - Derivations

    /// The card's resolved set rows, each with the range computed from ITS reps/RPE.
    private func rows(for exercise: PlannedExercise, on date: Date) -> [PlanSetRow] {
        exercise.resolvedSetPlans.enumerated().map { index, plan in
            PlanSetRow(
                index: index, plan: plan,
                range: suggestion(for: exercise, plan: plan, on: date)
            )
        }
    }

    /// Same rule as training mode: a range only for planned exercises with an effective 1RM
    /// (main lifts and variations, see `OneRepMax`) — computed per set row. Thin wrapper around
    /// `SessionSuggestions.range`, supplying this screen's own `@Query`/`@AppStorage` results.
    private func suggestion(
        for exercise: PlannedExercise, plan: SetPlan, on date: Date
    ) -> WeightSuggestion.Range? {
        SessionSuggestions.range(
            for: exercise, plan: plan, allMetrics: allMetrics, snapshots: snapshots,
            block: exercise.day?.cycle?.block, date: date, increment: prefs.effectiveStepKg, curves: loadCurves
        )
    }

    /// Same engine as the block's tonnage sheet, so the KPI and the distribution agree.
    private func plannedTonnage(_ day: TrainingDay) -> Double {
        day.sortedExercises.reduce(0) { total, exercise in
            total + TonnageDistribution.plannedTonnage(
                exercise, on: day.date,
                allMetrics: allMetrics, snapshots: snapshots,
                block: day.cycle?.block, increment: prefs.effectiveStepKg, curves: loadCurves
            )
        }
    }

    // MARK: - Plan edits (per set — a single set's edit only ever touches its own row)
    //
    // Policy (clamping, base fallback, add/remove rules, the wheels' steps) lives in the pure,
    // tested `PlanEditor` and `PlanWheelEdit`; this view only turns their results into persistence.

    /// Opens the wheel sheet for `scope`, starting from that row's values (the first row stands
    /// for every set of a uniform plan).
    private func openWheels(_ scope: PlanWheelEdit.Scope, for exercise: PlannedExercise, rows: [PlanSetRow]) {
        let plans = exercise.resolvedSetPlans
        let index: Int = switch scope {
        case .allSets: 0
        case let .set(row): row
        }
        guard plans.indices.contains(index) else { return }
        let target = exercise.effectiveExercise?.target ?? .reps
        let load = exercise.effectiveExercise?.load ?? .loaded
        let hasRange = rows.contains { $0.range != nil }
        wheelRequest = PlanWheelRequest(
            exercise: exercise,
            scope: scope,
            initial: PlanWheelEdit.Values(plan: plans[index], sets: plans.count),
            showsWeight: !hasRange && target != .time && load.recordsWeight,
            isTimed: target == .time,
            load: load,
            weightStepKg: weightStep(for: exercise)
        )
    }

    /// "Apply" on the wheel sheet: one write, and the same edit as steps for the coming weeks.
    private func applyWheels(_ values: PlanWheelEdit.Values, for request: PlanWheelRequest) {
        let exercise = request.exercise
        guard exercise.modelContext != nil,
              let result = PlanWheelEdit.apply(
                values, to: exercise.resolvedSetPlans, scope: request.scope,
                exerciseID: exercise.exercise?.id, weightStepKg: request.weightStepKg
              )
        else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            _ = apply(result.plans, to: exercise)
        }
        for change in result.changes {
            changes.record(change, on: exercise.id)
        }
    }

    /// Applies a `PlanEditor` result, if any, and persists it. `nil` (index out of bounds, or a
    /// removal that isn't allowed) means: do nothing.
    /// Returns whether anything changed: a step at its limit (RPE 10, weight 0) returns the same
    /// plan, which is neither saved nor offered for the coming weeks.
    @discardableResult
    private func apply(_ plans: [SetPlan]?, to exercise: PlannedExercise) -> Bool {
        guard let plans, plans != exercise.resolvedSetPlans else { return false }
        exercise.updateSetPlans(plans)
        modelContext.saveChanges()
        return true
    }

    /// Applies `plans` and records the edit for "Also apply to the coming weeks?" (issue #516) —
    /// only when it changed something, and only for exercises from the catalog, which later weeks
    /// can be matched by.
    private func applyAndRecord(
        _ plans: [SetPlan]?, to exercise: PlannedExercise, _ change: (UUID) -> PlanChange
    ) {
        guard apply(plans, to: exercise), let id = exercise.exercise?.id else { return }
        changes.record(change(id), on: exercise.id)
    }

    /// Flips one row's AMRAP flag (issue #408); the base reps stay as the minimum.
    private func toggleAMRAP(at index: Int, exercise: PlannedExercise) {
        let plans = PlanEditor.togglingAMRAP(in: exercise.resolvedSetPlans, at: index)
        applyAndRecord(plans, to: exercise) { .toggleAMRAP(exerciseID: $0, index: index) }
    }

    /// The exercise's own weight step, else the global one (issue #510).
    private func weightStep(for exercise: PlannedExercise) -> Double {
        exercise.effectiveExercise?.resolvedWeightStepKg(global: prefs.effectiveStepKg) ?? prefs.effectiveStepKg
    }

    /// "+ Set": the new row copies the last row's targets (like the training log).
    private func addSet(to exercise: PlannedExercise) {
        let plans = PlanEditor.addingSet(to: exercise.resolvedSetPlans, base: exercise.baseSetPlan)
        applyAndRecord(plans, to: exercise) { .addSet(exerciseID: $0) }
    }

    /// Swipe-left: removes exactly this row; the last remaining set stays.
    private func removeSet(at index: Int, exercise: PlannedExercise) {
        guard let plans = PlanEditor.removingSet(from: exercise.resolvedSetPlans, at: index) else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            applyAndRecord(plans, to: exercise) { .removeSet(exerciseID: $0, index: index) }
        }
    }

    /// Swipe-left routing: an exercise always keeps >=1 set, so swiping the last remaining
    /// set can't drop a set in isolation - it removes the whole exercise, through the same
    /// "Remove exercise?" confirmation as the header menu. Any other row drops just that set.
    private func removeSetOrExercise(at index: Int, exercise: PlannedExercise) {
        if exercise.resolvedSetPlans.count <= 1 {
            exerciseToRemove = exercise          // -> existing confirmationDialog -> remove(_:)
        } else {
            removeSet(at: index, exercise: exercise)
        }
    }

    // MARK: - Exercise actions

    /// Planned exercise with real targets (3×8 @ RPE 8, issue #516) — not a gym extra. When the
    /// exercise has no effective 1RM (accessories, base-less variations — `WeightSuggestion` would show nothing), the planned weight is
    /// prefilled from the logged history's personal best at the planned reps (`PersonalBest`);
    /// main lifts/variations that DO resolve a 1RM are left untouched, same as today.
    private func addExercise(_ selected: Exercise, to day: TrainingDay) {
        let planned = PlannedExercise()
        planned.exercise = selected
        seedTimeTargetIfNeeded(planned, for: selected)
        seedRepsTargetIfNeeded(planned, for: selected)
        planned.plannedSets = 3
        planned.targetRPE = 8
        if selected.isLoaded {
            let oneRM = OneRepMax.effective(
                for: selected, allMetrics: allMetrics,
                block: day.cycle?.block,
                snapshot: PhysiologyResolver.snapshot(for: day.date, in: snapshots)
            )
            planned.plannedWeightManual = PersonalBest.prefillWeight(
                for: selected, reps: planned.plannedReps, oneRM: oneRM
            )
        }
        planned.sortOrder = (day.sortedExercises.last?.sortOrder ?? -1) + 1
        planned.day = day
        day.exercises.append(planned)
        modelContext.insert(planned)
        modelContext.saveChanges()
        changes.record(.addExercise(plannedID: planned.id, exerciseID: selected.id))
        isEditing = true
        scrollTarget = planned.id
    }

    /// Seeds the manual hold-time target from the exercise's last hold, else 30 s (issues #310,
    /// #523) — shared by `addExercise` and exercise substitution so the two paths can't disagree.
    /// Only seeds when
    /// `exercise` is `.time`-targeted AND the slot doesn't already carry a usable hold
    /// (`SetTarget.needsHoldSeed`): a fresh slot always qualifies, but substituting one `.time`
    /// exercise for another must not stomp an athlete-tuned duration (e.g. plank → hollow hold
    /// keeps the athlete's 45s).
    private func seedTimeTargetIfNeeded(_ planned: PlannedExercise, for exercise: Exercise) {
        guard SetTarget.needsHoldSeed(
            currentDuration: planned.plannedDurationManual, target: exercise.target
        ) else { return }
        planned.plannedDurationManual = exercise.holdSeedSeconds
    }

    /// Seeds the planned rep count with a sensible default (issue #337) — symmetric with
    /// `seedTimeTargetIfNeeded` above, and shared the same way by `addExercise` and exercise
    /// substitution so the two paths can't disagree. Only seeds when `exercise` is
    /// `.reps`-targeted AND the slot doesn't already carry a usable rep count
    /// (`SetTarget.needsRepsSeed`): a fresh slot always qualifies (`plannedReps` starts at the
    /// model default 0), but substituting one `.reps` exercise for another must not stomp an
    /// athlete-tuned rep count (e.g. a 5×5 back squat swapped for a front squat keeps the
    /// athlete's 5). A `.time`-targeted exercise is left alone — reps has no meaning there
    /// (issue #310), the hold duration is its target instead (seeded above), and every reader
    /// that matters gates on `target == .time` and ignores reps (`ExportSetCells.repsText`,
    /// `LoggedSet.isSkipped`).
    private func seedRepsTargetIfNeeded(_ planned: PlannedExercise, for exercise: Exercise) {
        guard SetTarget.needsRepsSeed(
            currentReps: planned.plannedReps, target: exercise.target
        ) else { return }
        planned.plannedReps = 8
    }

    private func remove(_ exercise: PlannedExercise) {
        if let id = exercise.exercise?.id {
            changes.record(.removeExercise(exerciseID: id), on: exercise.id)
        }
        modelContext.delete(exercise)
        modelContext.saveChanges()
        exerciseToRemove = nil
    }
}
