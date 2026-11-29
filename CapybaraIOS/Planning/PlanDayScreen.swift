import SwiftUI
import SwiftData
import CapybaraTraining

/// Full-screen day plan — the training-mode surface, but for targets: exercise cards with one
/// row per planned set. The cards only show values until "Edit plan" in the toolbar menu turns
/// on edit mode, so scrolling can't change the plan by accident. In edit mode a tap on a row
/// opens the wheel sheet (`PlanSetWheelSheet`); every set stands on its own (per-set plan,
/// `SetPlan`): a single set's wheels edit only that row; a uniform plan collapses back into the
/// exercise-level base (`PlannedExercise.updateSetPlans`). "+ set"/swipe-left adjust the set
/// count, a ghost card adds exercises, and "Done" asks once whether the changes also go to the
/// coming weeks. Card-snap scrolling with the same focus mode as the training log's
/// `TrainingCardStack`: one card is fully editable at a time, non-focused cards are dimmed and
/// inert (so a drag on them scrolls instead of editing a value), and adding a new exercise
/// auto-focuses it. Where the training header carries the stopwatch, this one carries the day's
/// date, which edit mode moves (issue #788), and "Start" once the session lies on today.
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
    @State private var scrolledExerciseID: UUID?
    /// Issue #516: this visit's edits, offered for the same day of the coming weeks.
    @State private var changes = PlanChangeLog()
    /// Edit mode: only here do the cards change the plan.
    @State private var isEditing = false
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
                header(day)
                    .padding(.horizontal, CapyTheme.screenMargin)
                    .padding(.top, 8)
                    .padding(.bottom, 12)
                cards(day)
            } else {
                ContentUnavailableView(
                    "Training day not found",
                    systemImage: "questionmark.circle"
                )
            }
        }
        .background(CapyTheme.background)
        .navigationTitle("Plan day")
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
                        Menu {
                            Button("Edit plan", systemImage: "pencil") {
                                withAnimation(.easeInOut(duration: 0.2)) { isEditing = true }
                            }
                            Button("Delete session", systemImage: "trash", role: .destructive) { dayToDelete = day }
                        } label: {
                            Label("Session", systemImage: "ellipsis.circle")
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
        .task {
            // Focus the first card on open so nothing appears undimmed before the scroll
            // position resolves.
            guard scrolledExerciseID == nil, let day else { return }
            scrolledExerciseID = day.sortedExercises.first?.id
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
            Button("Remove exercise", role: .destructive) { remove(exercise) }
        }
    }

    // MARK: - Header

    private func header(_ day: TrainingDay) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(day.cycle?.name ?? "")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                // Issue #788: in edit mode the date opens a calendar and the session moves there,
                // even ahead of the block's start (which starts the block, after a question).
                PlanSessionDatePicker(day: day, isEnabled: isEditing)
                if !isEditing, startsHere(day) {
                    TintedPillButton(title: "Start", systemImage: "play.fill") {
                        router.openWorkout(dayID: day.id)
                    }
                }
            }
            CapyAdaptiveStack(spacing: 10, stackedSpacing: CapyTheme.space8) {
                KPITile(
                    systemImage: "dumbbell.fill",
                    value: "\(day.sortedExercises.count)",
                    caption: "Exercises",
                    compact: true
                )
                KPITile(
                    systemImage: "chart.line.uptrend.xyaxis",
                    value: "\(IOSFormat.tonnage(plannedTonnage(day), unit: prefs.unit)) \(prefs.unit.unitLabel)",
                    caption: "Tonnage",
                    tint: CapyTheme.accentAlt,
                    compact: true
                )
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Issue #788: a session moved onto today opens for training from here, once its block runs.
    private func startsHere(_ day: TrainingDay) -> Bool {
        guard day.status == .planned, Calendar.current.isDateInToday(day.date),
              let block = day.cycle?.block else { return false }
        return BlockLifecycle.isActive(block.lifecycleCandidate)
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
        SnapCardStack(
            // An empty day keeps the card that adds an exercise, which starts edit mode.
            items: day.sortedExercises, scrolledID: $scrolledExerciseID,
            isReadOnly: !isEditing && !day.sortedExercises.isEmpty,
            reorder: isEditing ? reorder(for: day) : nil
        ) { exercise, _ in
            card(for: exercise, on: day)
        } trailing: {
            AddExerciseCard { showAddExercise = true }
        }
    }

    /// Hold-and-drag reorder (issue #267) — in edit mode. `move` re-packs
    /// `sortOrder` immediately so `day.sortedExercises` reflects the new order on the very next
    /// render (subsequent swaps within the same gesture need the updated positions); `commit`
    /// persists once, at gesture end.
    private func reorder(for day: TrainingDay) -> SnapCardReorder {
        SnapCardReorder(
            move: { id, delta in
                let order = day.sortedExercises.map(\.id)
                guard let moved = ExerciseReorder.moved(order: order, id: id, by: delta) else {
                    return false
                }
                ExerciseReorder.apply(order: moved, to: day.sortedExercises)
                return true
            },
            commit: { modelContext.saveChanges() }
        )
    }

    private func card(for exercise: PlannedExercise, on day: TrainingDay) -> some View {
        let setRows = self.rows(for: exercise, on: day.date)
        return PlanExerciseCardView(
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
                remove: { exerciseToRemove = exercise }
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
        withAnimation(CapyTheme.Motion.move(reduceMotion: reduceMotion)) {
            scrolledExerciseID = planned.id
        }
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
        // Removal is only reachable from the focused card, so its id is about to dangle —
        // hand focus to a neighbour, else every card would match nothing and go dimmed and
        // inert (see CardSnapResolver.focusAfterRemoval). The neighbour is chosen from the
        // order before the delete, but written only AFTER it: written first, the scroll
        // position resolved the neighbour at its old slot one card further down, so the stack
        // came to rest past it with every visible card dimmed (measured in the simulator).
        let wasFocused = scrolledExerciseID == exercise.id
        let order = day?.sortedExercises.map(\.id) ?? []
        if let id = exercise.exercise?.id {
            changes.record(.removeExercise(exerciseID: id), on: exercise.id)
        }
        modelContext.delete(exercise)
        modelContext.saveChanges()
        if wasFocused {
            withAnimation(CapyTheme.Motion.move(reduceMotion: reduceMotion)) {
                scrolledExerciseID = CardSnapResolver.focusAfterRemoval(
                    order: order, removed: exercise.id
                )
            }
        }
        exerciseToRemove = nil
    }
}
