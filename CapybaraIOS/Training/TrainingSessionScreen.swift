import SwiftUI
import SwiftData
import CapybaraTraining

/// Full-screen training mode: header with live stopwatch + KPIs, then, while the session runs,
/// the calm "now" view (issue #565, `TrainingNowView`): the current exercise as one card, the
/// other open exercises one tap away, one "Set done" button that turns into the rest. A finished
/// day opened past its summary, and every session History opens, show the read-only card stack
/// instead (`TrainingCardStack`, a freely scrolling list, issue #806). Values are
/// logged through the `SetLogSheet` half sheet (issue #199) or a tap that logs them as shown
/// (issue #508), and committed to the model only on completion (deferred writes — see
/// TrainingSessionModel). All SwiftData mutations are delegated to `SessionLogStore`; this screen
/// only owns presentation state (current exercise, sheets, prompts) and the live stopwatch.
struct TrainingSessionScreen: View {
    let dayID: UUID
    /// Forced read-only regardless of the day's status — History opens every session this
    /// way (see `BlockDaysList.readOnly`). Defaults to `false` so every other call site
    /// (Planning, Start) is unaffected.
    let readOnly: Bool

    init(dayID: UUID, readOnly: Bool = false) {
        self.dayID = dayID
        self.readOnly = readOnly
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) var dismiss
    /// Issue #558: backs the finished session up. Optional, so a host without it still works.
    @Environment(TrainingBackupController.self) var trainingBackup: TrainingBackupController?
    @Query var days: [TrainingDay]
    @Query private var allPhysiology: [StrengthSnapshot]
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var allClusters: [ExerciseCategory]

    @AppStorage(ActiveWorkoutState.storageKey) var workoutStateRaw = ""
    var prefs = WeightUnitPreference()
    /// Internal, not private: the set actions in `TrainingSessionScreen+SetActions` animate their
    /// scroll jumps with it too (issue #561).
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    @State var store = SessionLogStore()
    /// Issue #734: the athlete's load curves, learned once for this screen.
    @State private var curveMemo = LoadCurveMemo()
    /// The exercise in focus: the live view's current exercise (issue #565), the card the
    /// read-only stack rests on.
    @State var scrolledExerciseID: UUID?
    /// Issue #565: the exercise the athlete left while it was still open ("Back to …"), where
    /// finishing the current one returns to. Ephemeral per session.
    @State var previousExerciseID: UUID?
    /// Issue #508: one card style — a finished exercise folds to its header line in a live
    /// session; these are the finished ones the athlete unfolded again. Ephemeral per session.
    @State var unfoldedDoneIDs: Set<UUID> = []
    /// Issue #508: the set a tap just logged, for the short "Set logged · Undo" banner.
    @State var quickLogged: QuickLoggedSet?
    /// Issue #509: a set whose logging would take the stopwatch from another running day,
    /// waiting for the athlete's go.
    @State var pendingTakeOver: SetLogTarget?
    /// Issue #600: Start was tapped while another strength day's stopwatch runs; asks first.
    @State var showStartTakeOver = false
    @State private var substituting: PlannedExercise?
    /// The card whose "Exercise statistics" sheet (issue #426) is up; nil = no sheet.
    @State private var statisticsExercise: PlannedExercise?
    @State private var showAddExercise = false
    @State private var showFinishConfirmation = false
    @State private var showSkipConfirmation = false
    /// Issue #569: the session asked to be deleted, and the reset confirmation.
    @State var dayToDelete: TrainingDay?
    @State var showResetConfirmation = false
    @State var pendingOneRMPrompt: OneRMPrompt?
    /// Main lifts of the day with a due offer to plan with their running estimate (issue #664).
    @State var estimateOffers: [OneRepMaxEstimate.LiftEstimate] = []
    /// The `.time` set currently counting down, if any — its countdown is shown inside `SetLogSheet`.
    @State var activeHold: ActiveHold?
    /// The set whose log sheet is presented, if any (issue #199).
    @State var loggingSet: SetLogTarget?
    /// Issue #513: a completed day opens on its summary; "Show all sets" switches to the cards.
    /// Ephemeral, so every open of a finished session starts on the summary again.
    @State private var showsSetsOfFinishedDay = false
    /// Live review K-3, K-5: the stored draft was merged into the model, so changes may be saved
    /// from now on (an earlier save would overwrite the stored draft before it was read).
    @State var draftRestored = false

    /// A "adopt this new 1RM?" offer queued after a strong set on a main lift.
    struct OneRMPrompt: Identifiable {
        let exerciseId: UUID
        let exerciseName: String
        let newValue: Double
        let currentValue: Double
        let sourceWeight: Double
        let sourceReps: Int
        let sourceRPE: Double
        var id: UUID { exerciseId }
    }

    /// Identifies the set the log sheet is open for (issue #199) — resolved back to the live
    /// `LoggedSet`/`PlannedExercise` each render so the sheet always reads current model state.
    /// Confirm always dismisses the sheet (see `confirmLog`), so identity only needs to
    /// distinguish "no sheet" (nil) from "a sheet is open".
    struct SetLogTarget: Identifiable {
        let setID: UUID
        let exerciseID: UUID
        /// Issue #508: the sheet edits an already logged set (Confirm saves, Cancel discards).
        var isEditing = false
        var id: UUID { exerciseID }
    }

    /// Issue #508: the set a tap just logged, for the "Set logged · Undo" banner.
    struct QuickLoggedSet: Equatable {
        let setID: UUID
        let exerciseID: UUID
        /// Issue #565: the current exercise and "Back to …" before the tap, which Undo restores
        /// (logging an exercise's last set moves the view on).
        var current: UUID?
        var previous: UUID?
    }

    /// A running hold countdown (issue #44): identifies which set/exercise it belongs to and carries
    /// the pure `HoldCountdown` the sheet's clock drives. Reaching 0 no longer auto-logs (issue
    /// #199) — the sheet's Confirm banks the elapsed time.
    struct ActiveHold: Identifiable {
        let id = UUID()
        let setID: UUID
        let exerciseID: UUID
        let countdown: HoldCountdown
    }

    var day: TrainingDay? { days.first { $0.id == dayID } }
    var profile: AthleteProfile? { day?.cycle?.block?.profile }
    /// The athlete's load curves (issue #734) as of before the day: every suggestion, the record
    /// test and the finished day's overview read them, so a set is never judged with a curve it
    /// moved itself.
    var loadCurves: LoadCurves { curveMemo.curves(for: profile, before: day?.date) }
    /// A finished workout is a document, not a form: every set renders in the completed
    /// style and all editing affordances disappear. Also forced by `readOnly` — every
    /// session History opens, finished or not.
    var isReadOnly: Bool { readOnly || day?.status == .completed }
    private var snapshots: [StrengthSnapshot] {
        allPhysiology.filter { $0.profile?.id == profile?.id }
    }
    private var libraryExercises: [Exercise] {
        ExerciseLibrary.exercises(for: profile, allMetrics: allMetrics, allClusters: allClusters)
    }

    /// The day's stopwatch state, bound to this day (a stale state from another day is ignored).
    /// Present whether running OR paused (minimized via the Start peek bar, issue #178) — only
    /// its absence means "never started".
    var activeState: ActiveWorkoutState? {
        guard let state = ActiveWorkoutState.decode(workoutStateRaw),
              state.dayId == dayID else { return nil }
        return state
    }

    /// What the session does around the stopwatch slot and the staged draft lives in the package
    /// (`StrengthSessionFlow`, issue #676), where the session walk plays it. It writes the slot
    /// through this screen's own `@AppStorage`, so every write guards its ownership there and
    /// reaches the screen in the same update.
    func flow(_ day: TrainingDay) -> StrengthSessionFlow {
        SessionCoordinator(
            slots: BoundSessionSlots(workout: $workoutStateRaw), recordings: nil, context: modelContext
        ).strength(day, store: store, in: makeCtx(), isReadOnly: isReadOnly)
    }

    /// The header's tick, once a second, for the idle cap (issue #352). Without a live
    /// stopwatch there is nothing to cap, so the flow is only built for one.
    private func tick(_ day: TrainingDay, now: Date) {
        guard !isReadOnly, activeState != nil else { return }
        flow(day).tick(now: now)
    }

    /// Moving the date is a log-authority change (like completing a set): assign through the same
    /// package write the Plan tab's week bar uses (`WeekPlan.move`, issue #517), then save via
    /// `touchDay` — never a second save here.
    private func dateBinding(_ day: TrainingDay) -> Binding<Date> {
        Binding(
            get: { day.date },
            set: { WeekPlan.move(day, to: $0); touchDay() }
        )
    }

    /// The date can only move between the adjacent training days — bounds derived from every
    /// OTHER day across the owning block's cycles (nil block = no siblings = unbounded).
    private var dateBounds: (lower: Date?, upper: Date?) {
        guard let day, let block = day.cycle?.block else { return (nil, nil) }
        // Ride days (issue #446) are a separate track and may share a date with strength.
        let others = block.allDays
            .filter { $0.id != day.id && !$0.isCycling }
            .map { (date: $0.date, status: $0.status) }
        return TrainingDayDateBounds.bounds(
            for: day.date, others: others, blockStart: block.startDate
        )
    }

    /// Assembles the parameter object `SessionLogStore` takes for every mutation — this
    /// screen's `ModelContext` plus its `@Query` results and settings.
    func makeCtx() -> SessionContext {
        SessionContext(
            context: modelContext, allMetrics: allMetrics, snapshots: snapshots,
            increment: prefs.effectiveStepKg, oneRMIncrement: prefs.oneRMIncrementKg,
            curves: loadCurves
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            if isResetPending {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let day {
                // Performance review N2: walk the block's days once per pass, not once per bound.
                let bounds = dateBounds
                SessionHeaderView(
                    date: dateBinding(day),
                    dateRangeLower: bounds.lower,
                    dateRangeUpper: bounds.upper,
                    state: activeState,
                    lastActivity: day.latestCompletedAt,
                    isFinished: day.status == .completed,
                    canSkip: day.status == .planned,
                    readOnly: readOnly,
                    onFinish: { finishTapped(day) },
                    onSkip: { showSkipConfirmation = true },
                    onReopen: { reopen(day) },
                    onTick: { tick(day, now: $0) }
                )
                .padding(.horizontal, CapyTheme.screenMargin)
                .padding(.top, CapyTheme.space12)
                .padding(.bottom, CapyTheme.space12)

                if day.status == .completed, !showsSetsOfFinishedDay {
                    StrengthSessionOverview(
                        day: day,
                        onShowSets: { showsSetsOfFinishedDay = true },
                        onDone: { dismiss() }
                    )
                } else {
                    sessionCards(day)
                }
            } else {
                ContentUnavailableView(
                    "Training day not found",
                    systemImage: "questionmark.circle"
                )
                .onAppear(perform: healStrandedSession)
            }
        }
        .background(CapyTheme.sheetBackground)
        .environment(\.loadCurves, loadCurves)
        // Issue #389: pushed onto whichever tab opened it — hides that tab's tab bar ("no tab bar
        // in the gym") and this screen's own navigation-bar BACKGROUND only, deliberately not the
        // bar itself (`.toolbar(.hidden, for: .navigationBar)` would also disable the interactive
        // pop gesture). An inline, untitled bar over a hidden background still supplies the
        // standard back chevron and the native edge-swipe — the visible, standard way out this
        // issue asks for in place of the old swipe-down-to-dismiss sheet.
        .toolbar(.hidden, for: .tabBar)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle("")
        // Issues #392, #445, #513: Add to Calendar, Send to Strava and the block report share one
        // trailing menu on this navigation bar — the standard iOS home for a share action —
        // independent of `SessionHeaderView`'s own `actionCluster`/`readOnly` gate, so read-only
        // (History) export follows for free.
        .trainingShareMenu(day: day)
        // Issue #569: reset an accidental start, or delete the session.
        .toolbar {
            if let day {
                ToolbarItem(placement: .topBarTrailing) { manageMenu(day) }
            }
        }
        .sessionDeleteConfirmation($dayToDelete)
        .confirmationDialog("Reset this session?", isPresented: $showResetConfirmation, titleVisibility: .visible) {
            Button("Reset session", role: .destructive) {
                if let day { resetStart(day) }
            }
        } message: {
            Text("Logged sets, the stopwatch and the start time are discarded. The session is planned again.")
        }
        // Live review K-10: waits for a reset still running on this day, then lays the rows out.
        .task(id: isResetPending) {
            guard !isResetPending else { return }
            materializeAllSets()
            restoreDraftIfNeeded()
            refreshEstimateOffers()
        }
        // Live review K-3, K-5: everything staged and not logged yet outlives the screen.
        .onChange(of: store.model.draft) { _, draft in saveDraft(draft) }
        .sheet(item: $substituting) { exercise in
            ExercisePickerSheet(exercises: libraryExercises, block: day?.cycle?.block) { selected in
                applySubstitution(selected, to: exercise)
            }
        }
        .sheet(item: $statisticsExercise) { exercise in
            ExerciseStatisticsSheet(
                block: day?.cycle?.block, exerciseID: exercise.effectiveExercise?.id
            )
        }
        .sheet(isPresented: $showAddExercise) {
            ExercisePickerSheet(exercises: libraryExercises, block: day?.cycle?.block) { selected in
                guard let day else { return }
                let added = store.addExtra(selected, to: day, in: makeCtx())
                // Issue #565: an exercise added at the gym is the one the athlete does now.
                selectExercise(added, in: day)
            }
        }
        .sheet(
            item: $loggingSet,
            onDismiss: {
                // Any dismissal (swipe-down, Cancel, or programmatic after the last set) discards
                // a still-running hold — today's ⏹ semantics. After a Confirm the interceptor in
                // `toggleCompleted` has already banked and cleared it, so this is a no-op there.
                activeHold = nil
                // Issue #508: a cancelled edit of a logged set leaves nothing staged behind.
                if let day {
                    let logged = day.sortedExercises.flatMap(\.sortedLoggedSets)
                    for set in logged where TrainingSessionModel.isCompleted(set) {
                        store.model.clearPending(for: set.id)
                    }
                }
            },
            content: { target in logSheet(for: target) }
        )
        .confirmationDialog(
            "Finish workout?",
            isPresented: $showFinishConfirmation,
            titleVisibility: .visible
        ) {
            Button("Finish — open sets stay unlogged") {
                if let day { finish(day) }
            }
            Button("Keep training", role: .cancel) {}
        } message: {
            Text("Some sets are not completed yet.")
        }
        .confirmationDialog(
            "Skip this session?",
            isPresented: $showSkipConfirmation,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Skip — mark as missed"), role: .destructive) {
                if let day { skip(day) }
            }
            Button(String(localized: "Keep training"), role: .cancel) {}
        } message: {
            Text("This session will be marked as missed and won't count toward your training.")
        }
        .confirmationDialog(
            "Another session is running",
            isPresented: Binding(
                get: { pendingTakeOver != nil },
                set: { if !$0 { pendingTakeOver = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingTakeOver
        ) { target in
            Button("Log set and pause the other session") {
                pendingTakeOver = nil
                confirmTakeOver(target)
            }
        } message: { _ in
            Text("Its time is kept on that day and continues when you log its next set.")
        }
        .confirmationDialog(
            "Another session is running",
            isPresented: $showStartTakeOver,
            titleVisibility: .visible
        ) {
            Button("Start and pause the other session") {
                armStopwatch(at: Date())
            }
        } message: {
            Text("Its time is kept on that day and continues when you log its next set.")
        }
        .overlay(alignment: .bottom) {
            if quickLogged != nil {
                quickLogBanner
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    // Issue #565: above the live view's bottom button and rest.
                    .padding(.bottom, Self.bannerClearance)
            }
        }
        // Issue #514 / #403: the end of a hold gives the same signal as the end of a rest.
        .task(id: activeHold?.id) {
            guard let hold = activeHold else { return }
            let left = hold.countdown.remaining(at: Date())
            guard left > 0 else { return }
            try? await Task.sleep(for: .seconds(left))
            guard !Task.isCancelled, activeHold?.id == hold.id else { return }
            RestTimerController.shared.playEndSignal(
                endingAt: hold.countdown.startedAt.addingTimeInterval(hold.countdown.target)
            )
        }
        .overlay {
            // Confirm always dismisses the log sheet first (see `confirmLog`), so by the time a
            // queued 1RM celebration can render, `loggingSet` is already nil and this overlay sits
            // directly on the screen — no sheet to render above.
            if let prompt = pendingOneRMPrompt, loggingSet == nil {
                OneRepMaxCelebrationView(
                    exerciseName: prompt.exerciseName,
                    newValue: prompt.newValue,
                    previousValue: prompt.currentValue,
                    sourceWeight: prompt.sourceWeight,
                    sourceReps: prompt.sourceReps,
                    sourceRPE: prompt.sourceRPE,
                    onAdopt: { adoptOneRM(prompt) },
                    onDismiss: { withAnimation(.easeOut(duration: 0.2)) { pendingOneRMPrompt = nil } }
                )
                .transition(.opacity)
                .zIndex(1)
            }
        }
    }

    /// The set-logging half sheet (issue #199), resolving its target back to the live model each
    /// render so value edits/hold state stay current. Empty when the target can't be resolved —
    /// defensive; the card can't mutate the set list while the sheet covers it.
    @ViewBuilder
    private func logSheet(for target: SetLogTarget) -> some View {
        if let day,
           let exercise = day.sortedExercises.first(where: { $0.id == target.exerciseID }),
           let set = exercise.sortedLoggedSets.first(where: { $0.id == target.setID }) {
            SetLogSheet(
                set: set,
                exercise: exercise,
                model: store.model,
                target: exercise.effectiveExercise?.target ?? .reps,
                load: exercise.effectiveExercise?.load ?? .loaded,
                unit: prefs.unit,
                globalWeightStepKg: prefs.effectiveStepKg,
                suggestion: suggestion(for: exercise, set: set, on: day.date),
                setProgress: TrainingSessionModel.position(of: set, in: exercise),
                holdCountdown: activeHold?.setID == set.id ? activeHold?.countdown : nil,
                onStartHold: { startHold(set, exercise) },
                onStopHold: { activeHold = nil },
                onConfirm: {
                    if target.isEditing {
                        confirmEdit(set, exercise)
                    } else {
                        confirmLog(set, exercise)
                    }
                }
            )
        }
    }

    // MARK: - Derivations

    /// Computed 1RM range — ONLY for planned exercises with an effective 1RM (main lifts and
    /// their variations via base × factor, see `OneRepMax`). Gym-added exercises
    /// (plannedSets 0) never get one: their plan is the editable per-set target
    /// (`WeightSuggestion.range` would bail on reps 0 anyway; this states the intent).
    /// `set` selects THIS row's plan (per-set reps/RPE); nil falls back to the exercise base.
    /// Thin wrapper around `SessionSuggestions.range`, supplying this screen's `@Query` results
    /// and settings as explicit parameters.
    func suggestion(
        for exercise: PlannedExercise, set: LoggedSet? = nil, on date: Date
    ) -> WeightSuggestion.Range? {
        let plan = set.map { exercise.plan(forSet: $0.setIndex) } ?? exercise.baseSetPlan
        return suggestion(for: exercise, plan: plan, on: date)
    }

    func suggestion(
        for exercise: PlannedExercise, plan: SetPlan, on date: Date
    ) -> WeightSuggestion.Range? {
        SessionSuggestions.range(
            for: exercise, plan: plan, allMetrics: allMetrics, snapshots: snapshots,
            block: day?.cycle?.block, date: date, increment: prefs.effectiveStepKg, curves: loadCurves
        )
    }

    // MARK: - Set log sheet (issue #199)

    /// Opens the log sheet for a set (swipe-right on the active row, context-menu "Complete set").
    /// A queued 1RM celebration blocks a new sheet: opening one would flip the overlay's
    /// `loggingSet == nil` gate and suppress an already-earned celebration until the sheet closes
    /// (the #234 invariant keeps that overlay off the screen while any sheet is up), then pop it
    /// back — a flicker. So the athlete resolves the celebration (Adopt/Not now) before logging the
    /// next set.
    func openLog(_ set: LoggedSet, _ exercise: PlannedExercise) {
        guard !isReadOnly, pendingOneRMPrompt == nil else { return }
        loggingSet = SetLogTarget(setID: set.id, exerciseID: exercise.id)
    }

    /// ▶︎ on the active `.time` row: starts the hold AND opens the sheet, which shows the live
    /// countdown. A 0/unset target disables the ▶︎, so `startHold` is a safe no-op there. Guarded on
    /// the same pending-celebration condition as `openLog` so it never starts an orphan hold whose
    /// sheet the guard would then refuse to open.
    private func startHoldAndLog(_ set: LoggedSet, _ exercise: PlannedExercise) {
        guard !isReadOnly, pendingOneRMPrompt == nil else { return }
        startHold(set, exercise)
        openLog(set, exercise)
    }

    /// The sheet's Confirm: commits the set through the shared `toggleCompleted` path (which banks a
    /// running hold's elapsed time, fires the 1RM/auto-advance/auto-finish outcomes), then always
    /// dismisses the sheet — an athlete rests between sets, so the sheet doesn't auto-advance to the
    /// next one; the card's active row is ready for the next swipe-right when they are.
    private func confirmLog(_ set: LoggedSet, _ exercise: PlannedExercise) {
        // Confirm only ever commits an OPEN set. A redundant tap during the sheet's dismiss
        // animation must not fall through to `toggleCompleted`'s reactivate branch and silently
        // reopen the just-logged set — guard so a second Confirm is a plain no-op dismissal.
        if !TrainingSessionModel.isCompleted(set) {
            toggleCompleted(set, exercise: exercise)
        }
        loggingSet = nil
    }

    /// Issue #509: the athlete agreed to pause the other day's stopwatch; log the waiting set.
    private func confirmTakeOver(_ target: SetLogTarget) {
        guard let day,
              let exercise = day.sortedExercises.first(where: { $0.id == target.exerciseID }),
              let set = exercise.sortedLoggedSets.first(where: { $0.id == target.setID }),
              !TrainingSessionModel.isCompleted(set) else { return }
        toggleCompleted(set, exercise: exercise, confirmedTakeOver: true)
    }

    /// Issue #508: Confirm while editing a logged set saves the staged values onto it. Guarded
    /// on the staged values so a second tap during the dismissal can't save plan defaults over
    /// the edit (`amend` clears them).
    private func confirmEdit(_ set: LoggedSet, _ exercise: PlannedExercise) {
        // A hold re-timed in the sheet banks its elapsed time first, as a fresh Confirm does.
        if let day, let hold = activeHold, hold.setID == set.id {
            store.model.setDuration(
                hold.countdown.elapsed(at: Date()), set: set, exercise: exercise,
                suggestion: suggestion(for: exercise, set: set, on: day.date)
            )
            activeHold = nil
        }
        if let day, store.model.pending[set.id] != nil,
           let record = store.amend(set, exercise: exercise, day: day, in: makeCtx()) {
            withAnimation(.easeOut(duration: 0.25)) {
                pendingOneRMPrompt = OneRMPrompt(
                    exerciseId: record.exerciseId, exerciseName: record.exerciseName,
                    newValue: record.newValue, currentValue: record.currentValue,
                    sourceWeight: record.sourceWeight, sourceReps: record.sourceReps,
                    sourceRPE: record.sourceRPE
                )
            }
        }
        touchDay()
        loggingSet = nil
    }

    // MARK: - Hold timer (issue #44)

    /// Starts counting down this `.time` set's pending target (the same value the sheet shows,
    /// resolved via `pendingValues` — plan duration, else the exercise's last hold, else 30 s). A 0/unset target
    /// has nothing to count down, so the ▶︎ is disabled for it and this is a no-op. The countdown
    /// no longer auto-logs at 0 (issue #199) — the sheet's Confirm banks the elapsed time.
    private func startHold(_ set: LoggedSet, _ exercise: PlannedExercise) {
        guard let day else { return }
        let rowSuggestion = suggestion(for: exercise, set: set, on: day.date)
        let target = store.model.pendingValues(
            for: set, exercise: exercise, suggestion: rowSuggestion
        ).durationSeconds ?? 0
        guard target > 0 else { return }
        activeHold = ActiveHold(setID: set.id, exerciseID: exercise.id, countdown: HoldCountdown(
            target: target, startedAt: Date()
        ))
    }

    /// How far the "Set logged · Undo" banner sits above the bottom edge: clear of the live
    /// view's button or rest panel (issue #565).
    static let bannerClearance: CGFloat = 132

    // MARK: - Persistence

    private func touchDay() {
        modelContext.saveChanges()
    }
}

// MARK: - Session actions

extension TrainingSessionScreen {
    /// Issue #422: the rows are rebuilt, so a hold on one of the old rows has no row left.
    private func applySubstitution(_ selected: Exercise, to exercise: PlannedExercise) {
        let oldRowIDs = Set(exercise.sortedLoggedSets.map(\.id))
        guard store.applySubstitution(selected, to: exercise, in: makeCtx()) else { return }
        if let hold = activeHold, oldRowIDs.contains(hold.setID) {
            activeHold = nil
        }
        RestTimerController.shared.void(ifLeadingTo: exercise.id)
        refreshEstimateOffers()
    }

    /// Creates the planned set rows on first open. Never materializes into a finished
    /// workout (read-only view). Materialization itself always runs; only the initial
    /// scroll target is gated on not having one yet.
    private func materializeAllSets() {
        guard let day, !isReadOnly else { return }
        let target = store.materializeSets(for: day, in: makeCtx())
        if scrolledExerciseID == nil {
            scrolledExerciseID = target
        }
    }

    /// A live session shows the calm "now" view (issue #565); a finished day opened past its
    /// summary, and every session History opens, keep the read-only card stack, a finished day
    /// with the quiet finish analytics above it (issue #269).
    @ViewBuilder
    private func sessionCards(_ day: TrainingDay) -> some View {
        if !isReadOnly {
            TrainingNowView(
                day: day,
                model: store.model,
                unit: prefs.unit,
                currentID: scrolledExerciseID,
                previousID: previousExerciseID,
                suggestionForSet: { exercise, set in suggestion(for: exercise, set: set, on: day.date) },
                actions: cardStackActions(day),
                onSelect: { exercise in selectExercise(exercise, in: day) },
                weightStepKg: prefs.effectiveStepKg,
                onStart: offersStart ? { startTapped() } : nil,
                estimateOffers: estimateOffers,
                onAdoptEstimate: { adoptEstimate($0) },
                onDeclineEstimate: { declineEstimate($0) }
            )
        } else {
            readOnlyCards(day)
        }
    }

    private func readOnlyCards(_ day: TrainingDay) -> some View {
        TrainingCardStack(
            day: day,
            exercises: day.sortedExercises,
            model: store.model,
            isReadOnly: isReadOnly,
            isLocked: false,
            unit: prefs.unit,
            suggestion: { exercise, date in suggestion(for: exercise, on: date) },
            suggestionForSet: { exercise, set, date in
                suggestion(for: exercise, set: set, on: date)
            },
            actions: cardStackActions(day),
            collapsedIDs: collapsedIDs(day),
            onToggleExpand: { exercise in toggleExpand(exercise) },
            weightStepKg: prefs.effectiveStepKg,
            header: {
                // Scrolls with the cards (issue #806), so the whole page moves as one.
                if day.status == .completed {
                    Button {
                        showsSetsOfFinishedDay = false
                    } label: {
                        Label("Summary", systemImage: "chevron.left")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(CapyTheme.accent)
                            .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, CapyTheme.screenMargin)
                    SessionStatsStrip(day: day, showsDuration: readOnly)
                        .padding(.bottom, CapyTheme.space12)
                }
            }
        )
    }

    /// The card stack's callbacks — split out of `sessionCards` to keep it short.
    private func cardStackActions(_ day: TrainingDay) -> TrainingCardStackActions {
        TrainingCardStackActions(
            openLog: { set, exercise in openLog(set, exercise) },
            reopen: { set, exercise in toggleCompleted(set, exercise: exercise) },
            deleteSet: { set, exercise in
                if activeHold?.setID == set.id { activeHold = nil }
                RestTimerController.shared.void(ifInvolving: set.id)
                store.deleteSet(set, exercise: exercise, in: makeCtx())
                // Issue #565: deleting the last open set finishes the exercise; move on.
                applyAdvance(after: exercise, day: day)
            },
            addSet: { exercise in
                store.addSet(to: exercise, day: day, in: makeCtx())
            },
            undoDelete: { exercise in
                store.undoDeleteSet(for: exercise, in: makeCtx())
            },
            substitute: { exercise in substituting = exercise },
            addExercise: { showAddExercise = true },
            startHoldAndLog: { set, exercise in startHoldAndLog(set, exercise) },
            skipExercise: { exercise in skipExercise(exercise) },
            unskipExercise: { exercise in store.unskipExercise(exercise, in: makeCtx()) },
            showStatistics: { exercise in statisticsExercise = exercise },
            removeExercise: { exercise in removeExtra(exercise, day: day) },
            quickLog: { set, exercise in quickLog(set, exercise) },
            edit: { set, exercise in edit(set, exercise) }
        )
    }

    /// Finish asks first while sets are still open.
    private func finishTapped(_ day: TrainingDay) {
        if TrainingSessionModel.hasOpenSets(day) {
            showFinishConfirmation = true
        } else {
            finish(day)
        }
    }

    /// The day this session pointed at was deleted out from under it (issue #254): what it held
    /// outside the store goes where it is this day's, so dismissing this dead-end view doesn't
    /// let `RootTabView` re-pause and re-strand the peek. Another day's stopwatch is never
    /// disturbed.
    private func healStrandedSession() {
        SessionRemoval.release(dayID: dayID, sensors: nil, context: modelContext)
    }

    /// Shared by manual Finish and the issue #43 auto-finish (all sets logged): the package
    /// stamps the stopwatch duration and frees the slot and the draft (`StrengthSessionFlow
    /// .finish`). Either way the screen stays and shows the session's summary (issue #513);
    /// "Show all sets" leads back to the now read-only cards.
    func completeDay(_ day: TrainingDay) {
        flow(day).finish(now: Date())
        showsSetsOfFinishedDay = false
        RestTimerController.shared.endSession(dayID: dayID)
        trainingBackup?.sessionEnded()
    }

    /// Issue #513: finishing stays on the screen, which now shows the session's summary.
    func finish(_ day: TrainingDay) {
        completeDay(day)
    }

    /// Marks the day as missed instead of trained and pops the screen.
    func skip(_ day: TrainingDay) {
        flow(day).skip()
        RestTimerController.shared.endSession(dayID: dayID)
        dismiss()
    }

    /// Escape hatch for an accidental finish: back to editable. The stopwatch resumes where it
    /// stopped, unless another running day holds it (`StrengthSessionFlow.reopen`).
    private func reopen(_ day: TrainingDay) {
        flow(day).reopen(now: Date())
    }
}

// MARK: - Folded finished exercises (issue #508)

extension TrainingSessionScreen {
    /// The finished exercises shown folded: in a live session every fully logged, not skipped
    /// exercise the athlete hasn't unfolded again. A read-only day shows everything open.
    private func collapsedIDs(_ day: TrainingDay) -> Set<UUID> {
        guard !isReadOnly else { return [] }
        return Set(
            day.sortedExercises
                .filter { TrainingSessionModel.isExerciseDone($0) && $0.status != .skipped }
                .map(\.id)
        ).subtracting(unfoldedDoneIDs)
    }

    /// Folds or unfolds a finished exercise in place, scrolling it into focus when it opens.
    private func toggleExpand(_ exercise: PlannedExercise) {
        withAnimation(CapyTheme.Motion.move(reduceMotion: reduceMotion)) {
            if unfoldedDoneIDs.contains(exercise.id) {
                unfoldedDoneIDs.remove(exercise.id)
            } else {
                unfoldedDoneIDs.insert(exercise.id)
                scrolledExerciseID = exercise.id
            }
        }
    }
}
