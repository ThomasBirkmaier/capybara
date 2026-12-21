import SwiftUI
import SwiftData
import CapybaraTraining

/// The Today tab (issue #512): what the running block plans for today, startable with one tap.
/// Top to bottom: a calm note for each missed day (catch up, skip, move to today), today's
/// session(s) with their exercises and weights or the ride's length and power, the next session
/// when nothing is planned today, and "This week" as a Monday-to-Sunday row whose planned days
/// open a read-only preview. Nothing is locked: every planned day can be opened at any time.
///
/// Shows the one running block (`PlanOverview`, issue #515). "Block" next to "This week" opens it
/// in the Plan tab, its one screen (issue #595; "Close block" lives in its menu, issue #523), and
/// its statistics live in Progress; Settings sits behind the gear in the header (the only one, issue #572).
/// While no block runs, the next scheduled one shows with its start date and first session (issue #613).
/// Pulling the screen down checks the Claude folder for new plans (issue #729).
struct TodayScreen: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var modelContext
    @Environment(SensorHub.self) private var sensors
    @Environment(ClaudeExchangeController.self) private var exchange
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \TrainingBlock.sortOrder) private var blocks: [TrainingBlock]
    @Query private var profiles: [AthleteProfile]
    /// All live training days (unpredicated → every profile's), read only to detect a stranded
    /// minimized session whose day was deleted (issue #254) so its stale peek can self-heal.
    @Query private var days: [TrainingDay]
    @Query private var allPhysiology: [StrengthSnapshot]
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    /// Mirrors `TrainingSessionScreen`/`RootTabView`'s storage — read for the minimized-session
    /// peek bar (issue #178), cleared only when a skip here ends this day's own stopwatch.
    @AppStorage(ActiveWorkoutState.storageKey) private var workoutStateRaw = ""
    @AppStorage(ActiveRideState.storageKey) private var rideStateRaw = ""
    var prefs = WeightUnitPreference()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// "Now" for the day boundaries, refreshed whenever the app comes back to the foreground so a
    /// screen left open overnight moves on to the new day.
    @State private var now = Date()
    /// The planned day whose preview sheet is up.
    @State private var previewDay: PreviewTarget?
    /// The day the preview's start button asked for, opened once the sheet has dismissed so the
    /// push never races the dismissal.
    @State private var pendingStartDayID: UUID?
    /// The missed day whose "Skip" confirmation is showing.
    @State private var dayToSkip: TrainingDay?
    /// Issue #784: the scheduled block "Start now" was tapped for, until confirmed.
    @State private var startEarlyRequest: TrainingBlock?
    /// Issue #569: the day the preview's "Delete" asked for, confirmed once the sheet is gone.
    @State private var pendingDeleteDayID: UUID?
    /// The day the preview's "Skip" asked for, skipped once the sheet is gone.
    @State private var pendingSkipDayID: UUID?
    @State private var dayToDelete: TrainingDay?
    #if DEBUG
    /// Issue #399 finding 2: `.task` below is torn down and restarted whenever this screen is
    /// pushed away and popped back (issue #389 made the training session a push onto this same
    /// tab's stack) — without a one-shot guard, returning to Today re-fires every `-open*` smoke,
    /// silently re-navigating a returning athlete into that shortcut's target. Set once, on the
    /// very first run, so the block below executes at most once per launch.
    @State private var didRunLaunchShortcuts = false
    #endif

    private struct PreviewTarget: Identifiable {
        let id: UUID
    }

    private var profile: AthleteProfile? {
        profiles.ownProfile
    }

    /// Issue #734: the athlete's load curves for the weights shown, learned again once a day
    /// more is completed and each time the tab comes back (sets edited in History, a sheet or
    /// history imported meanwhile).
    @State private var curveMemo = LoadCurveMemo()
    @State private var appearances = 0
    private var loadCurves: LoadCurves {
        var token = Hasher()
        token.combine(days.reduce(0) { $0 + ($1.status == .completed ? 1 : 0) })
        token.combine(appearances)
        return curveMemo.curves(for: profile, token: token.finalize())
    }

    private var snapshots: [StrengthSnapshot] {
        allPhysiology.filter { $0.profile?.id == profile?.id }
    }

    /// The one running block (`PlanOverview.runningID`, issue #515) — the same block the Plan tab
    /// and the Ride tab show. Drafts and earlier blocks never show here.
    private var runningBlock: TrainingBlock? {
        PlanOverview.runningBlock(in: blocks, profileID: profile?.id, today: now)
    }

    /// Issue #613: while no block runs, the scheduled block that starts next — shown instead of
    /// "No block running". Drafts never show here; they don't start by themselves.
    private var nextScheduledBlock: TrainingBlock? {
        PlanOverview.nextScheduledBlock(in: blocks, profileID: profile?.id, today: now)
    }

    private func candidates(of block: TrainingBlock) -> [TodayOverview.Candidate] {
        block.allDays.map {
            TodayOverview.Candidate(id: $0.id, date: $0.date, status: $0.status, isCycling: $0.isCycling)
        }
    }

    private func trainingDay(_ id: UUID?) -> TrainingDay? {
        guard let id else { return nil }
        return days.first { $0.id == id }
    }

    private func lines(for day: TrainingDay) -> [TodaySessionPreview.ExerciseLine] {
        guard !day.isCycling else { return [] }
        return TodaySessionPreview.lines(
            for: day, allMetrics: allMetrics, snapshots: snapshots, increment: prefs.effectiveStepKg,
            curves: loadCurves
        )
    }

    // MARK: - Minimized session

    /// Ids of every training day that still exists — the liveness set the stale check reads.
    private var liveDayIDs: Set<UUID> {
        Set(days.map(\.id))
    }

    /// True when the stored workout session points at a day that no longer exists (issue #254):
    /// its owning block/day was deleted out from under the minimized peek. Drives the self-heal.
    private var isStoredSessionStale: Bool {
        StaleWorkoutSession.isStale(
            state: ActiveWorkoutState.decode(workoutStateRaw), liveDayIDs: liveDayIDs
        )
    }

    /// The minimized session's peek bar target — only when the peek conditions actually hold
    /// (a paused/running workout exists, its day still exists, the training screen isn't pushed,
    /// Today is showing). A stale state (deleted day, issue #254) yields no peek.
    private var peekState: ActiveWorkoutState? {
        let state = ActiveWorkoutState.decode(workoutStateRaw)
        guard let state, !StaleWorkoutSession.isStale(state: state, liveDayIDs: liveDayIDs),
              SessionPeekResolver.shouldShowPeek(
                  state: state, isSessionPresented: router.workoutRoute != nil,
                  isStartTab: router.selectedTab == .start
              ) else { return nil }
        return state
    }

    // MARK: - Body

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                // Issue #641: header, sessions and "This week" rise as the launch intro leaves.
                header
                    .capyIntroRise(index: 0)
                if let block = runningBlock {
                    content(for: block)
                } else if let upcoming = nextScheduledBlock {
                    UpcomingBlockSection(
                        block: upcoming, today: now, lines: lines(for:),
                        onStartEarly: canStartEarly(upcoming) ? { startEarlyRequest = upcoming } : nil
                    ) {
                        router.openBlockInPlan(upcoming.id)
                    }
                    .capyIntroRise(index: 1)
                } else {
                    noBlockCard
                        .capyIntroRise(index: 1)
                }
            }
            .padding(.top, CapyTheme.space12)
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        // Issue #729: pulling down looks into the Claude folder for new plans; the first one's
        // import sheet (also "Update block", #720) comes up as the spinner goes, the rest of a
        // batch follows one by one. As at launch, never on top of a running training.
        .refreshable {
            guard router.workoutRoute == nil else { return }
            await exchange.refreshPlans()
        }
        .monospacedDigit()
        .background(CapyTheme.background)
        .toolbarVisibility(.hidden, for: .navigationBar)
        // Issue #389: every dynamic push on this tab — since #595 only the training session —
        // funnels through ONE shared path (`router.startPath`, bound to this tab's
        // `NavigationStack` in `RootTabView`) so a push always lands on top of the stack.
        .navigationDestination(for: StartRoute.self) { route in
            switch route {
            case .workout(let workout):
                SessionDestination(dayID: workout.dayID, readOnly: workout.readOnly)
            }
        }
        .sheet(item: $previewDay, onDismiss: startPendingDay) { target in
            if let previewed = trainingDay(target.id) {
                DayPreviewSheet(
                    day: previewed, lines: lines(for: previewed),
                    onStart: { pendingStartDayID = previewed.id },
                    onSkip: { pendingSkipDayID = previewed.id },
                    onDelete: { pendingDeleteDayID = previewed.id }
                )
            }
        }
        .sessionDeleteConfirmation($dayToDelete)
        .startEarlyDialog(request: $startEarlyRequest)
        .confirmationDialog(
            "Skip this session?",
            isPresented: Binding(get: { dayToSkip != nil }, set: { if !$0 { dayToSkip = nil } }),
            titleVisibility: .visible,
            presenting: dayToSkip
        ) { day in
            Button(String(localized: "Skip — mark as missed"), role: .destructive) { skip(day) }
            Button(String(localized: "Keep it"), role: .cancel) {}
        } message: { _ in
            Text("This session will be marked as missed and won't count toward your training.")
        }
        .safeAreaInset(edge: .bottom) {
            if let peekState {
                SessionPeekBar(state: peekState) {
                    router.openWorkout(dayID: peekState.dayId, readOnly: false)
                }
                .padding(.horizontal, CapyTheme.screenMargin)
                .padding(.bottom, CapyTheme.space8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(CapyTheme.Motion.move(reduceMotion: reduceMotion), value: peekState != nil)
        // Self-heal a stranded minimized session (issue #254): if the stored workout points at a
        // day that no longer exists (its block was deleted), drop the state, and what else that
        // day held, so the peek disappears instead of sticking forever. `initial: true` also
        // clears one left over from a prior run.
        .onChange(of: isStoredSessionStale, initial: true) { _, stale in
            if stale { sessions.releaseStaleSession(liveDayIDs: liveDayIDs) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { now = Date() }
        }
        .onAppear {
            now = Date()
            appearances += 1
        }
        .task { runLaunchShortcutsIfNeeded() }
    }

    private var header: some View {
        CapyTabHeader(title: "Today", date: now) {
            // Issue #515: Settings left the tab bar; issue #572: Today is the one place with the gear.
            SettingsHeaderButton()
        }
    }

    @ViewBuilder
    private func content(for block: TrainingBlock) -> some View {
        let dayCandidates = candidates(of: block)
        let overview = TodayOverview.overview(days: dayCandidates, today: now)

        ForEach(overview.missed.compactMap { trainingDay($0) }, id: \.id) { missed in
            MissedDayHint(
                day: missed,
                canMoveToToday: TodayOverview.canMoveToToday(missed.id, in: dayCandidates, today: now),
                canSkip: !(missed.isCycling && missed.startedAt != nil),
                onCatchUp: { start(missed) },
                onSkip: { dayToSkip = missed },
                onMoveToToday: { moveToToday(missed) }
            )
            .capyIntroRise(index: 1)
        }

        sessionCards(overview)
            .capyIntroRise(index: 1)

        weekSection(overview, block: block)
            .capyIntroRise(index: 2)
    }

    // MARK: - Sessions

    @ViewBuilder
    private func sessionCards(_ overview: TodayOverview.Overview) -> some View {
        let todays = overview.today.compactMap { trainingDay($0) }
        VStack(spacing: CapyTheme.cardGap) {
            if !todays.isEmpty {
                ForEach(Array(todays.enumerated()), id: \.element.id) { index, session in
                    let sessionLines = lines(for: session)
                    TodaySessionCard(
                        day: session, lines: sessionLines, actionTitle: "Start", isPrimary: index == 0,
                        onStart: { start(session) }, onEnterOneRepMax: oneRepMaxHint(session, lines: sessionLines)
                    )
                }
            } else {
                let done = overview.completedToday.compactMap { trainingDay($0) }
                if !done.isEmpty {
                    doneTodayCard(done)
                }
                if let next = trainingDay(overview.next) {
                    let nextLines = lines(for: next)
                    TodaySessionCard(
                        day: next, lines: nextLines, actionTitle: "Train now anyway",
                        isPrimary: false, eyebrow: nextEyebrow(next), onStart: { start(next) },
                        onEnterOneRepMax: oneRepMaxHint(next, lines: nextLines)
                    )
                } else if done.isEmpty, overview.missed.isEmpty {
                    CapyEmptyState.card(
                        "Nothing left to train",
                        message: "Every day of this block is done or skipped."
                    )
                }
            }
        }
    }

    /// Review L31: the way to the main lifts in Progress while no 1RM is known and a weight is missing.
    private func oneRepMaxHint(
        _ day: TrainingDay, lines: [TodaySessionPreview.ExerciseLine]
    ) -> (() -> Void)? {
        guard TodaySessionPreview.asksForOneRepMax(day: day, lines: lines, snapshots: snapshots) else { return nil }
        return { router.openProgressLifts() }
    }

    /// "Next · Thursday, 26 November" above a session that isn't today.
    private func nextEyebrow(_ day: TrainingDay) -> String {
        let date = day.date.formatted(.dateTime.weekday(.wide).day().month(.wide))
        return String(localized: "Next · \(date)")
    }

    private func doneTodayCard(_ done: [TrainingDay]) -> some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space8) {
                Text("Done for today")
                    .font(.capyCardTitle)
                    .foregroundStyle(CapyTheme.ink)
                ForEach(done, id: \.id) { session in
                    Button {
                        router.openWorkout(dayID: session.id)
                    } label: {
                        HStack(spacing: CapyTheme.space8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(CapyTheme.success)
                                .accessibilityHidden(true)
                            Text(verbatim: session.isCycling
                                 ? (session.rideName.isEmpty ? String(localized: "Ride") : session.rideName)
                                 : String(localized: "Strength"))
                                .font(.capyRowTitle)
                                .foregroundStyle(CapyTheme.ink)
                            Spacer(minLength: 0)
                            CapyRowChevron()
                        }
                        .frame(minHeight: CapyTheme.minTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var noBlockCard: some View {
        CapyEmptyState.card(
            "No block running",
            message: "Plan a block and schedule it. Its sessions show up here from its first day.",
            action: CapyEmptyState.Action("Open Plan", systemImage: "calendar") {
                router.selectedTab = .planning
            }
        )
    }

    // MARK: - This week

    /// "This week" sits a section's distance (32 pt) below the sessions, its title 10 pt above
    /// the strip, the block card below it (design language §5).
    private func weekSection(_ overview: TodayOverview.Overview, block: TrainingBlock) -> some View {
        VStack(alignment: .leading, spacing: CapyTheme.sectionTitleGap) {
            HStack(alignment: .firstTextBaseline) {
                // The same section title as on the Ride and Plan tabs (issue #707).
                Text("This week")
                    .capySectionTitle()
                    .foregroundStyle(CapyTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: CapyTheme.space8)
                Button {
                    router.openBlockInPlan(block.id)
                } label: {
                    HStack(spacing: 2) {
                        Text("Block")
                        // Issue #1020: it switches to the Plan tab.
                        CapyLinkMark(switchesTab: true)
                    }
                    .font(.capyCaption.weight(.semibold))
                    .foregroundStyle(CapyTheme.accentText)
                    // A 44 pt target around the small link without making the header taller.
                    .padding(.vertical, CapyTheme.space12)
                    .padding(.leading, CapyTheme.space16)
                    .contentShape(Rectangle())
                    .padding(.vertical, -CapyTheme.space12)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Show the whole block"))
                .accessibilityHint(Text("Opens the block in Plan"))
            }
            TodayWeekRow(week: overview.week) { session in
                selectWeekSession(session)
            }
            blockCard(block)
                .padding(.top, CapyTheme.cardGap - CapyTheme.sectionTitleGap)
        }
        .padding(.top, CapyTheme.sectionGap - CapyTheme.cardGap)
    }

    /// Issue #968: the block at a glance below the week, the week strip of Progress › Running
    /// block (one mark per session) and the Plan tab's progress line across the card. A tap
    /// opens the block in Plan, like "Block ›"; without a chevron, its hint names the tab (#1020).
    private func blockCard(_ block: TrainingBlock) -> some View {
        Button {
            router.openBlockInPlan(block.id)
        } label: {
            CapyCard {
                VStack(alignment: .leading, spacing: CapyTheme.space12) {
                    let strip = BlockWeekStrip.strip(block: block, today: now)
                    if !strip.weeks.isEmpty {
                        RunningBlockWeekStrip(strip: strip)
                    }
                    PlanBlockProgressLine(fraction: block.trainedFraction)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // One element with a short label instead of combining the strip's week labels: combining
        // them kept the main thread busy for minutes whenever the accessibility tree was read
        // (UI tests, VoiceOver), and VoiceOver would have read every week aloud anyway.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(block.name))
        .accessibilityValue(Text(block.trainedFraction, format: .percent.precision(.fractionLength(0))))
        .accessibilityHint(Text("Shows the whole block in Plan"))
        .accessibilityAddTraits(.isButton)
    }

    /// A planned day opens its preview; a done or skipped one opens like everywhere else.
    private func selectWeekSession(_ session: TodayOverview.Session) {
        switch session.state {
        case .today, .upcoming, .missed:
            previewDay = PreviewTarget(id: session.id)
        case .completed, .skipped:
            router.openWorkout(dayID: session.id)
        }
    }

    // MARK: - Actions

    /// Opens `day` in training mode. A ride not yet under way opens its ride screen ready to
    /// start, exactly as the day's "Start ride" does (issue #485).
    private func start(_ day: TrainingDay) {
        guard router.workoutRoute == nil else { return }
        if day.isCycling, day.status == .planned, day.startedAt == nil {
            router.readyRideDayID = day.id
        }
        router.openWorkout(dayID: day.id)
    }

    private func startPendingDay() {
        if let id = pendingDeleteDayID {
            pendingDeleteDayID = nil
            dayToDelete = trainingDay(id)
        }
        if let id = pendingSkipDayID {
            pendingSkipDayID = nil
            if let pending = trainingDay(id) { skip(pending) }
        }
        guard let id = pendingStartDayID else { return }
        pendingStartDayID = nil
        if let pending = trainingDay(id) { start(pending) }
    }

    /// The session steps Today takes itself (`SessionCoordinator`), over its own stopwatch
    /// property.
    private var sessions: SessionCoordinator {
        SessionCoordinator(
            slots: BoundSessionSlots(workout: $workoutStateRaw), recordings: sensors, context: modelContext
        )
    }

    /// Marks a missed day as skipped, like the session's own Skip. The day also ends its own
    /// stopwatch if it holds the shared slot, never another day's.
    private func skip(_ day: TrainingDay) {
        defer { dayToSkip = nil }
        guard day.status == .planned else { return }
        // What a skipped day held outside the store goes with it (`SessionCoordinator`).
        let coordinator = sessions
        if day.isCycling {
            // A ride skipped while it was under way lets go of the stopwatch, its timeline and
            // its recording, like a strength day below.
            coordinator.skipRide(day)
            return
        }
        let context = SessionContext(
            context: modelContext, allMetrics: allMetrics, snapshots: snapshots,
            increment: prefs.effectiveStepKg, oneRMIncrement: prefs.oneRMIncrementKg
        )
        coordinator.strength(day, store: SessionLogStore(), in: context, isReadOnly: false).skip()
        RestTimerController.shared.endSession(dayID: day.id)
    }

    /// Whether "Start now" applies to the next block (issue #784): scheduled, nothing trained, and
    /// no workout or ride holds the session slot.
    private func canStartEarly(_ block: TrainingBlock) -> Bool {
        block.earlyStartAvailability(
            sessionDayIDs: storedSessionDayIDs(workoutStateRaw: workoutStateRaw, rideStateRaw: rideStateRaw),
            today: now
        ) == .allowed
    }

    /// Moves a missed day onto today (`TodayOverview.moveToToday`). Only offered when nothing of its
    /// kind lies in between (`TodayOverview.canMoveToToday`); checked again here.
    private func moveToToday(_ day: TrainingDay) {
        guard let block = runningBlock,
              TodayOverview.canMoveToToday(day.id, in: candidates(of: block), today: now) else { return }
        TodayOverview.moveToToday(day, today: now)
        modelContext.saveChanges()
    }
}

// MARK: - DEBUG

// Kept in an extension so the launch shortcuts don't count toward the view's body length.
extension TodayScreen {
    private func runLaunchShortcutsIfNeeded() {
        #if DEBUG
        // One-shot per launch (see `didRunLaunchShortcuts` above) — a pop back to Today
        // restarts this `.task`, and without the guard every shortcut below would re-fire.
        guard !didRunLaunchShortcuts else { return }
        didRunLaunchShortcuts = true
        let block = runningBlock
        let arguments = CommandLine.arguments
        // Dev shortcuts alongside -seedDemoData: jump straight into training mode (the earliest
        // open day or the last completed one) or the block overview, all on the running block.
        if arguments.contains("-openCurrentWorkout"), let block,
           let startDayID = CurrentDayResolver.firstUnfinishedDayID(in: block.allDays.map {
               CurrentDayResolver.Candidate(id: $0.id, date: $0.date, isPlanned: $0.status == .planned)
           }) {
            router.openWorkout(dayID: startDayID)
        }
        if arguments.contains("-openCompletedWorkout"),
           let completed = block?.allDays
               .filter({ $0.status == .completed }).max(by: { $0.date < $1.date }) {
            router.openWorkout(dayID: completed.id)
        }
        // Ride days (issue #448): the next planned one, or the last ridden one.
        if arguments.contains("-openRideDay"),
           let ride = block?.allDays
               .filter({ $0.isCycling && $0.status == .planned }).min(by: { $0.date < $1.date }) {
            router.openWorkout(dayID: ride.id)
        }
        if arguments.contains("-openCompletedRide"),
           let ride = block?.allDays
               .filter({ $0.isCycling && $0.status == .completed }).max(by: { $0.date < $1.date }) {
            router.openWorkout(dayID: ride.id)
        }
        // Mirrors `PlanningScreen.swift`'s `planningPath.isEmpty` guard: only append while the
        // stack is still at root, so this shortcut never double-pushes onto an already-pushed
        // stack either.
        // Issue #595: "Block" opens the block in the Plan tab.
        if arguments.contains("-openCurrentBlock"), router.planningPath.isEmpty, let id = block?.id {
            router.openBlockInPlan(id)
        }
        // Issue #512: the preview sheet of the next planned day after today.
        if arguments.contains("-openDayPreview"), let block,
           let next = TodayOverview.overview(days: candidates(of: block), today: now).next {
            previewDay = PreviewTarget(id: next)
        }
        #endif
    }
}
