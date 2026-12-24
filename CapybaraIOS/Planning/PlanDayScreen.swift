import SwiftUI
import SwiftData
import CapybaraTraining

/// Full-screen day plan — the training-mode surface, but for targets: exercise cards with one
/// row per planned set. Outside edit mode they are the same cards as a trained day
/// (`SetTableCard`, issue #1030), so scrolling can't change the plan by accident; "Edit" in the
/// toolbar swaps in the editor cards (`PlanExerciseCardView`). In edit mode a tap on a row
/// opens the wheel sheet (`PlanSetWheelSheet`); every set stands on its own (per-set plan,
/// `SetPlan`): a single set's wheels edit only that row; a uniform plan collapses back into the
/// exercise-level base (`PlannedExercise.updateSetPlans`). "Add set"/swipe-left adjust the set
/// count, the plus next to "Done" adds exercises (an empty day offers "Add exercise" itself), and
/// "Done" asks once whether the changes also go to the coming weeks. The cards scroll freely as
/// one plain list (issue #806), every card at full height; each card's ⋯ moves the exercise up or
/// down (issue #1096), and a newly added exercise scrolls into view. Where the training header carries the stopwatch, this one carries the day's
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
                CapyEmptyState.page("Session not found", message: "It may have been deleted.")
            }
        }
        .background(CapyTheme.background)
        // Issue #1099: the bar shows the title only once the page's own has scrolled away.
        .capyCollapsingTitle(day.map { DayHeading.strengthName(of: $0).text } ?? "", collapses: day != nil)
        .navigationBarTitleDisplayMode(.inline)
        // Edit mode ends only through "Done", so the question about the coming weeks can't be
        // skipped by going back.
        .navigationBarBackButtonHidden(isEditing)
        // Issue #569: a day planned by mistake goes from here too.
        .toolbar {
            if let day {
                if isEditing {
                    // Issue #1096: adding an exercise sits next to "Done", not in a dashed row
                    // under the cards.
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showAddExercise = true
                        } label: {
                            Label("Add exercise", systemImage: "plus")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if isEditing {
                        doneButton(day)
                    } else {
                        // Issue #1032: "Edit" in sight, what the page is mostly opened for; only
                        // the rare delete stays in the menu.
                        HStack(spacing: CapyTheme.space12) {
                            Button("Edit") {
                                withAnimation(CapyTheme.Motion.move(reduceMotion: reduceMotion)) { isEditing = true }
                            }
                            Menu {
                                Button("Delete session", systemImage: "trash", role: .destructive) {
                                    dayToDelete = day
                                }
                            } label: {
                                Label("Session", systemImage: "ellipsis")
                            }
                            // Issue #1098: the question opens at the menu that asked it.
                            .sessionDeleteConfirmation($dayToDelete)
                        }
                    }
                }
            }
        }
        .sheet(item: $wheelRequest) { request in
            PlanSetWheelSheet(request: request, unit: prefs.unit) { values in
                applyWheels(values, for: request)
            }
        }
        .sheet(item: $substituting) { exercise in
            ExercisePickerSheet(exercises: libraryExercises, block: day?.cycle?.block) { selected in
                let previousID = exercise.exercise?.id
                let occurrence = exercise.occurrence
                guard PlanSlotEdit.replace(exercise, with: selected, context: modelContext) else { return }
                if let previousID, previousID != selected.id {
                    changes.record(
                        .replaceExercise(from: previousID, to: selected.id), on: exercise.id, occurrence: occurrence
                    )
                }
            }
        }
        .sheet(isPresented: $showAddExercise) {
            ExercisePickerSheet(exercises: libraryExercises, block: day?.cycle?.block) { selected in
                if let day { addExercise(selected, to: day) }
            }
        }
    }

    // MARK: - Header

    /// Issue #1032: the head every day page shares. In edit mode the date opens a calendar and the
    /// session moves there (issue #788), even ahead of the block's start (which starts the block,
    /// after a question). The date stands only in that button, with its weekday (issue #1099).
    private func header(_ day: TrainingDay) -> some View {
        DayPageHeader(
            date: day.date, kind: String(localized: "Strength"), week: day.cycle?.name,
            title: DayHeading.strengthName(of: day).text,
            chips: DayHeading.plannedFigures(of: day, plannedTonnage: plannedTonnage(day)).chips(unit: prefs.unit),
            accessoryShowsDate: true
        ) {
            PlanSessionDatePicker(day: day, isEnabled: isEditing)
        }
    }

    // MARK: - Coming weeks (issue #516)

    /// "Done", with "Also apply to the coming weeks?" asked at the button itself (issue #1096).
    private func doneButton(_ day: TrainingDay) -> some View {
        Button("Done") { finishEditing(day) }
            .fontWeight(.semibold)
            .confirmationDialog(
                "Also apply to the coming weeks?",
                isPresented: $asksComingWeeks,
                titleVisibility: .visible
            ) {
                let count = PlanPropagation.targetDays(after: day).count
                Button(count == 1 ? "Apply to 1 week" : "Apply to \(count) weeks") {
                    applyToComingWeeks(from: day)
                    endEditing()
                }
                Button("Only this week") {
                    changes.clear()
                    endEditing()
                }
                Button("Keep editing", role: .cancel) {}
            } message: {
                Text(
                    "The same changes for this day in the later weeks that aren't trained yet; their progression stays."
                )
            }
    }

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
        withAnimation(CapyTheme.Motion.move(reduceMotion: reduceMotion)) { isEditing = false }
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
                    // An empty day offers the one way forward itself; adding starts edit mode.
                    if day.sortedExercises.isEmpty {
                        CapyEmptyState.card(
                            "No exercises yet",
                            message: "Add the exercises for this session.",
                            action: CapyEmptyState.Action("Add exercise", systemImage: "plus") {
                                showAddExercise = true
                            }
                        )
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
            // Review 26: a weight planned for the exercise swapped out isn't shown for the one done.
            let shownRows = setRows.map {
                PlanSetRow(index: $0.index, plan: exercise.shownPlan($0.plan), range: $0.range)
            }
            SetTableCard(
                name: content.name, accent: content.accent,
                shortForm: content.plannedShortForm(shownRows), columns: content.columns,
                rows: content.plannedRows(shownRows), tags: content.tags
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
                addSet: { addSet(to: exercise) },
                removeSet: { index in removeSet(at: index, exercise: exercise) },
                // Issue #1114: an exercise with a logged set stays as trained, as in the gym.
                substitute: PlanSlotEdit.canChange(exercise) ? { substituting = exercise } : nil,
                remove: PlanSlotEdit.canChange(exercise) ? { remove(exercise) } : nil,
                moveUp: move(exercise, by: -1, in: day),
                moveDown: move(exercise, by: 1, in: day)
            )
        )
    }

    // MARK: - Derivations

    /// The card's resolved set rows, each with the range computed from ITS reps/RPE and its
    /// place in the day (issue #1091: a later row at the same RPE is planned lighter).
    private func rows(for exercise: PlannedExercise, on date: Date) -> [PlanSetRow] {
        exercise.resolvedSetPlans.enumerated().map { index, plan in
            PlanSetRow(
                index: index, plan: plan,
                range: suggestion(
                    for: exercise, plan: plan, on: date,
                    priorSets: SetPosition.priorSets(beforeRow: index, of: exercise)
                )
            )
        }
    }

    /// Same rule as training mode: a range only for planned exercises with an effective 1RM
    /// (main lifts and variations, see `OneRepMax`) — computed per set row. Thin wrapper around
    /// `SessionSuggestions.range`, supplying this screen's own `@Query`/`@AppStorage` results.
    private func suggestion(
        for exercise: PlannedExercise, plan: SetPlan, on date: Date, priorSets: Int
    ) -> WeightSuggestion.Range? {
        SessionSuggestions.range(
            for: exercise, plan: plan, allMetrics: allMetrics, snapshots: snapshots,
            block: exercise.day?.cycle?.block, date: date, increment: prefs.effectiveStepKg, curves: loadCurves,
            priorSets: priorSets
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
        var initial = PlanWheelEdit.Values(plan: plans[index], sets: plans.count)
        // Issue #1096: AMRAP is switched in the sheet, for a reps target only (issue #408).
        if target == .reps { initial.isAMRAP = PlanWheelEdit.amrapStart(of: plans, scope: scope) }
        wheelRequest = PlanWheelRequest(
            exercise: exercise,
            scope: scope,
            initial: initial,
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
        withAnimation(CapyTheme.Motion.move(reduceMotion: reduceMotion)) {
            _ = apply(result.plans, to: exercise)
        }
        for change in result.changes {
            changes.record(change, on: exercise.id, occurrence: exercise.occurrence)
        }
    }

    /// Applies a `PlanEditor` result, if any, and persists it. `nil` (index out of bounds, or a
    /// removal that isn't allowed) means: do nothing.
    /// Returns whether anything changed: a step at its limit (RPE 10, weight 0) returns the same
    /// plan, which is neither saved nor offered for the coming weeks.
    @discardableResult
    private func apply(_ plans: [SetPlan]?, to exercise: PlannedExercise) -> Bool {
        guard let plans, plans != exercise.resolvedSetPlans else { return false }
        // Review 14: the rows an opened session laid out follow the plan.
        PlanSlotEdit.updateSetPlans(exercise, to: plans, context: modelContext)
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
        changes.record(change(id), on: exercise.id, occurrence: exercise.occurrence)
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

    /// Swipe-left: removes exactly this row; the last remaining set stays, its swipe asks the card's
    /// "Remove …?" for the whole exercise.
    private func removeSet(at index: Int, exercise: PlannedExercise) {
        guard let plans = PlanEditor.removingSet(from: exercise.resolvedSetPlans, at: index) else { return }
        withAnimation(CapyTheme.Motion.move(reduceMotion: reduceMotion)) {
            applyAndRecord(plans, to: exercise) { .removeSet(exerciseID: $0, index: index) }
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
        planned.seedTargets(for: selected)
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

    private func remove(_ exercise: PlannedExercise) {
        let slotID = exercise.id
        let exerciseID = exercise.exercise?.id
        let occurrence = exercise.occurrence
        guard PlanSlotEdit.remove(exercise, context: modelContext) else { return }
        if let exerciseID {
            changes.record(.removeExercise(exerciseID: exerciseID), on: slotID, occurrence: occurrence)
        }
    }
}
