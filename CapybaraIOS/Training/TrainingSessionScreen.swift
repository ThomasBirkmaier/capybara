import SwiftUI
import SwiftData
import CapybaraTraining

/// Full-screen training mode: one navigation bar with back, the live clock, ⋯ and "Finish"
/// (issue #1095), then, while the session runs, the calm "now" view (issue #565, `TrainingNowView`): the current exercise as one card, the
/// other open exercises one tap away, one "Set done" button that turns into the rest. A finished
/// day and every session History opens show one read-only page instead (`StrengthSessionOverview`,
/// issue #1030): the summary, then every exercise in the same card as the planned day. Values are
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
    @State var showFinishConfirmation = false
    @State var showSkipConfirmation = false
    /// Issue #1095: the calendar the ⋯ menu's "Change date" opens.
    @State var showsDatePicker = false
    /// Issue #1092: the session was finished on this screen just now, so its page plays its entrance.
    @State var justFinished = false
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
        /// The end notification's text (issue #918).
        let exerciseName: String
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

    /// A finished day names itself in the bar once its own title has scrolled away, like every
    /// day page (issue #1099); a running session has its clock there.
    private var barTitle: String {
        guard isReadOnly, let day else { return "" }
        return DayHeading.strengthName(of: day).text
    }

    /// The idle check's identity: it runs only while this live day has a stopwatch, and starts
    /// over when that changes.
    private var idleCheckID: UUID? {
        isReadOnly || activeState == nil ? nil : dayID
    }

    /// The idle check's tick, once a second, for the idle cap (issue #352). Without a live
    /// stopwatch there is nothing to cap, so the flow is only built for one.
    private func tick(_ day: TrainingDay, now: Date) {
        guard !isReadOnly, activeState != nil else { return }
        flow(day).tick(now: now)
    }

    /// Moving the date is a log-authority change (like completing a set): assign through the same
    /// package write the Plan tab's week bar uses (`WeekPlan.move`, issue #517), then save via
    /// `touchDay` — never a second save here.
    func dateBinding(_ day: TrainingDay) -> Binding<Date> {
        Binding(
            get: { day.date },
            set: { WeekPlan.move(day, to: $0); touchDay() }
        )
    }

    /// The date can only move between the adjacent training days — bounds derived from every
    /// OTHER day across the owning block's cycles (nil block = no siblings = unbounded).
    var dateBounds: (lower: Date?, upper: Date?) {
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
                // Issue #1030: a finished day and History show one page, summary and sets together,
                // headed like every day page (issue #1032); Reopen sits in the ⋯ menu (issue #1095).
                if isReadOnly {
                    StrengthSessionOverview(
                        day: day,
                        suggestion: { exercise, set in suggestion(for: exercise, set: set, on: day.date) },
                        playsEntrance: justFinished
                    )
                } else {
                    // Issue #1095: no header row of its own; back, clock, ⋯ and Finish share the
                    // navigation bar, as on the ride, so the current set starts at the top.
                    sessionCards(day)
                }
            } else {
                CapyEmptyState.page("Session not found", message: "It may have been deleted.")
                    .onAppear(perform: healStrandedSession)
            }
        }
        .background(CapyTheme.background)
        .environment(\.loadCurves, loadCurves)
        // Issue #389: pushed onto whichever tab opened it — hides that tab's tab bar ("no tab bar
        // in the gym"), deliberately not the navigation bar (`.toolbar(.hidden, for:
        // .navigationBar)` would also disable the interactive pop gesture). An inline bar supplies
        // the standard back chevron and the native edge-swipe — the visible, standard way out this
        // issue asks for in place of the old swipe-down-to-dismiss sheet. It keeps the system's
        // blur over what scrolls under it, so the clock (issue #1095) never stands on other text.
        .toolbar(.hidden, for: .tabBar)
        .navigationBarTitleDisplayMode(.inline)
        .capyCollapsingTitle(barTitle)
        // Issues #392, #445, #513: Add to Calendar, Send to Strava and the block report share one
        // trailing menu on this navigation bar — the standard iOS home for a share action — shown
        // for every finished day, so read-only (History) export follows for free.
        .trainingShareMenu(day: day)
        // Issue #1095: the session's one head, as on the ride: back, the clock in the middle, ⋯
        // (date, skip, reset, delete; Reopen once finished) and "Finish" at the trailing edge.
        // None of it while a reset still lays the rows out (live review K-10).
        .toolbar {
            if let day, !isResetPending {
                if !isReadOnly {
                    ToolbarItem(placement: .principal) {
                        SessionClock(state: activeState, lastActivity: day.latestCompletedAt)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) { manageMenu(day) }
                if !isReadOnly {
                    ToolbarItem(placement: .topBarTrailing) { finishButton(day) }
                }
            }
        }
        // Issue #352: once a second while the stopwatch is there, the idle cap is checked (and
        // persisted, guarded idempotent), screen on or off, without a view of its own to drive it.
        .task(id: idleCheckID) {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let day else { return }
                tick(day, now: Date())
            }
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
        // The take-overs stay on the screen: a set's comes from the closing log sheet or a tap on
        // a bar, not from one button that is always there (issue #1095 review).
        .confirmationDialog(
            "Pause the other session and log this set?",
            isPresented: Binding(
                get: { pendingTakeOver != nil },
                set: { if !$0 { pendingTakeOver = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingTakeOver
        ) { target in
            Button("Log set") {
                pendingTakeOver = nil
                confirmTakeOver(target)
            }
        } message: { _ in
            Text("Its time is kept and runs on with its next set.")
        }
        .confirmationDialog(
            "Pause the other session and start?",
            isPresented: $showStartTakeOver,
            titleVisibility: .visible
        ) {
            Button("Start") {
                armStopwatch(at: Date())
            }
        } message: {
            Text("Its time is kept and runs on with its next set.")
        }
        .overlay(alignment: .bottom) {
            if quickLogged != nil {
                quickLogBanner
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    // Issue #565: above the live view's bottom button and rest.
                    .padding(.bottom, Self.bannerClearance)
            }
        }
        // Issue #514 / #403 / #918: the end of a hold signals like the end of a rest (`runActiveHold`).
        .task(id: activeHold?.id) { await runActiveHold() }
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
                    onDismiss: { withAnimation(CapyTheme.Motion.tap) { pendingOneRMPrompt = nil } }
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
    /// `set` selects THIS row's plan (per-set reps/RPE), read after the sets before it that day
    /// (issue #1091); nil falls back to the exercise base. Thin wrapper around
    /// `SessionSuggestions.range`, supplying this screen's `@Query` results and settings as
    /// explicit parameters.
    func suggestion(
        for exercise: PlannedExercise, set: LoggedSet? = nil, on date: Date
    ) -> WeightSuggestion.Range? {
        let plan = set.map { exercise.plan(for: $0) } ?? exercise.baseSetPlan
        let priorSets = set.map { SetPosition.priorSets(beforeRow: $0.setIndex, of: exercise) } ?? 0
        return SessionSuggestions.range(
            for: exercise, plan: plan, allMetrics: allMetrics, snapshots: snapshots,
            block: day?.cycle?.block, date: date, increment: prefs.effectiveStepKg, curves: loadCurves,
            priorSets: priorSets
        )
    }

    /// The 1RM the planned weights of `exercise` derive from on `date` (issue #1091: the day-form
    /// hint reads the day's level against it).
    func plannedOneRM(for exercise: PlannedExercise, on date: Date) -> Double? {
        SessionSuggestions.plannedOneRM(
            for: exercise, allMetrics: allMetrics,
            snapshot: PhysiologyResolver.snapshot(for: date, in: snapshots), block: day?.cycle?.block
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
            withAnimation(CapyTheme.Motion.tap) {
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
        activeHold = ActiveHold(
            setID: set.id, exerciseID: exercise.id, exerciseName: exercise.displayName ?? "",
            countdown: HoldCountdown(target: target, startedAt: Date())
        )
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

    /// A live session shows the calm "now" view (issue #565); a read-only day shows
    /// `StrengthSessionOverview` instead (see `body`).
    private func sessionCards(_ day: TrainingDay) -> some View {
        TrainingNowView(
            day: day,
            model: store.model,
            unit: prefs.unit,
            currentID: scrolledExerciseID,
            previousID: previousExerciseID,
            suggestionForSet: { exercise, set in suggestion(for: exercise, set: set, on: day.date) },
            oneRMFor: { exercise in plannedOneRM(for: exercise, on: day.date) },
            actions: cardStackActions(day),
            onSelect: { exercise in selectExercise(exercise, in: day) },
            weightStepKg: prefs.effectiveStepKg,
            onStart: offersStart ? { startTapped() } : nil,
            estimateOffers: estimateOffers,
            onAdoptEstimate: { adoptEstimate($0) },
            onDeclineEstimate: { declineEstimate($0) }
        )
    }

    /// The live view's callbacks — split out of `sessionCards` to keep it short.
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
    func finishTapped(_ day: TrainingDay) {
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
    /// .finish`). Either way the screen stays and shows the session's page (issues #513, #1030):
    /// its summary with every set below.
    func completeDay(_ day: TrainingDay) {
        flow(day).finish(now: Date())
        // Issue #1092: the page that replaces the session draws its check and comes up once.
        justFinished = true
        // Issue #958: the finished session is felt.
        CapyHaptics.play(.sessionFinished)
        RestTimerController.shared.endSession(dayID: dayID)
        trainingBackup?.sessionEnded()
    }

    /// Issue #513: finishing stays on the screen, which now shows the session's page.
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
    func reopen(_ day: TrainingDay) {
        flow(day).reopen(now: Date())
    }
}
