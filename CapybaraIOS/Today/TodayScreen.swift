import SwiftUI
import SwiftData
import CapybaraTraining

/// The Today tab (issue #512): what the running block plans for today, startable with one tap.
/// Top to bottom: a calm note for a missed day (catch up, skip, move to today), or one card for
/// two or more with "Skip all" (issue #1099), today's
/// session(s) with their exercises and weights or the ride's length and power, the next session
/// when nothing is planned today, and "This week" as a Monday-to-Sunday row whose planned days
/// open a read-only preview. Nothing is locked: every planned day can be opened at any time.
///
/// Shows the one running block (`PlanOverview`, issue #515). The block card under "This week" opens
/// it in the Plan tab, its one screen (issue #595; "Close block" lives in its menu, issue #523), and
/// its statistics live in Progress; Settings sits behind the gear in the header (the only one, issue #572).
/// While no block runs, the next scheduled one shows with its start date and first session (issue #613).
/// Pulling the screen down checks the Claude folder for new plans (issue #729).
struct TodayScreen: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var modelContext
    @Environment(SensorHub.self) private var sensors
    @Environment(CalendarSync.self) private var calendarSync
    @Environment(TrainingBackupController.self) private var trainingBackup: TrainingBackupController?
    @Environment(ClaudeExchangeController.self) private var exchange
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \TrainingBlock.sortOrder) private var blocks: [TrainingBlock]
    @Query private var profiles: [AthleteProfile]
    /// All live training days (unpredicated → every profile's), read only to detect a stranded
    /// minimized session whose day was deleted (issue #254) so its stale resume bar can self-heal.
    @Query private var days: [TrainingDay]
    @Query private var allPhysiology: [StrengthSnapshot]
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    /// Mirrors `TrainingSessionScreen`/`RootTabView`'s storage — read for the stale check (issue
    /// #254), cleared only when a skip here ends this day's own stopwatch.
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
    /// Issue #1099: what the last skip from Today cleared, while its "Undo" shows.
    @State private var lastSkip: SkipUndo?
    /// Issue #569: the day the preview's "Delete" confirmed (issue #1098), deleted once the sheet is gone.
    @State private var pendingDeleteDayID: UUID?
    /// The day the preview's "Skip" asked for, skipped once the sheet is gone.
    @State private var pendingSkipDayID: UUID?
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

    /// One skip from Today (issue #1099) and what "Undo" puts back; a new skip replaces it.
    private struct SkipUndo: Identifiable {
        let id = UUID()
        let days: [SessionLogStore.SkippedDay]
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
    /// its owning block/day was deleted out from under the resume bar. Drives the self-heal.
    private var isStoredSessionStale: Bool {
        StaleWorkoutSession.isStale(
            state: ActiveWorkoutState.decode(workoutStateRaw), liveDayIDs: liveDayIDs
        )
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
                        canStartEarly: canStartEarly(upcoming)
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
            guard AppTabRouting.mayOfferPlans(workoutStateRaw: workoutStateRaw, rideStateRaw: rideStateRaw) else {
                return
            }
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
                    isMissed: isMissed(previewed),
                    onStart: { pendingStartDayID = previewed.id },
                    onSkip: { pendingSkipDayID = previewed.id },
                    onDelete: { pendingDeleteDayID = previewed.id },
                    onMoveToToday: canMoveToToday(previewed) ? { moveToToday(previewed) } : nil
                )
            }
        }
        // The resume bar sits on every tab's first page (`sessionResumeBar`, issue #1097).
        .safeAreaInset(edge: .bottom) {
            // Issue #1099: the undo after a skip stands at the bottom, so it is in view wherever
            // the skip was pressed (the missed card, a preview from the week).
            if let lastSkip {
                MissedSkipUndoBar(count: lastSkip.days.count) { undo(lastSkip) }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    // It goes by itself after a few seconds; a new skip starts the time again.
                    .task(id: lastSkip.id) {
                        try? await Task.sleep(for: .seconds(6))
                        guard !Task.isCancelled, self.lastSkip?.id == lastSkip.id else { return }
                        withAnimation(CapyTheme.Motion.move(reduceMotion: reduceMotion)) { self.lastSkip = nil }
                    }
                    .padding(.horizontal, CapyTheme.screenMargin)
                    .padding(.bottom, CapyTheme.space8)
            }
        }
        // Self-heal a stranded minimized session (issue #254): if the stored workout points at a
        // day that no longer exists (its block was deleted), drop the state, and what else that
        // day held, so the resume bar disappears instead of sticking forever. `initial: true` also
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

        let missed = overview.missed.compactMap { trainingDay($0) }
        // Issue #1099: one missed day keeps its note; two or more share one card with "Skip all".
        if missed.count == 1, let day = missed.first {
            MissedDayHint(
                day: day,
                canMoveToToday: TodayOverview.canMoveToToday(day.id, in: dayCandidates, today: now),
                onCatchUp: { start(day) },
                onSkip: { skip([day]) },
                onMoveToToday: { moveToToday(day) }
            )
            .capyIntroRise(index: 1)
        } else if missed.count > 1 {
            MissedSessionsCard(
                days: missed,
                onOpen: { previewDay = PreviewTarget(id: $0.id) },
                onSkipAll: { skip(missed) }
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
                        onStart: { start(session) }, onEnterOneRepMax: oneRepMaxHint(session, lines: sessionLines),
                        onOpen: { previewDay = PreviewTarget(id: session.id) }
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
                        day: next, lines: nextLines, actionTitle: "Start",
                        isPrimary: false, eyebrow: nextEyebrow(next), onStart: { start(next) },
                        onEnterOneRepMax: oneRepMaxHint(next, lines: nextLines),
                        onOpen: { previewDay = PreviewTarget(id: next.id) }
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
                                 ? session.rideTitle
                                 : String(localized: "Strength"))
                                .font(.capyRowTitle)
                                .foregroundStyle(CapyTheme.ink)
                            Spacer(minLength: 0)
                            CapyRowChevron()
                        }
                        .frame(minHeight: CapyTheme.minTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.capyPress)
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
            // The same section title as on the Ride and Plan tabs (issue #707). Issue #1099: no
            // "Block" link beside it; the block card below opens the same page.
            Text("This week")
                .capySectionTitle()
                .foregroundStyle(CapyTheme.ink)
                .accessibilityAddTraits(.isHeader)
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
    /// opens the block in Plan; without a chevron, its hint names the tab (#1020).
    /// Issue #1078: the block's name and "Week n of m" head the card, as on Progress, so the
    /// strip reads as the block's weeks and not as unexplained dots.
    private func blockCard(_ block: TrainingBlock) -> some View {
        Button {
            router.openBlockInPlan(block.id)
        } label: {
            CapyCard {
                VStack(alignment: .leading, spacing: CapyTheme.space12) {
                    let strip = BlockWeekStrip.strip(block: block, today: now)
                    TodayBlockCardHeader(name: block.name, strip: strip)
                    if !strip.weeks.isEmpty {
                        RunningBlockWeekStrip(strip: strip)
                    }
                    PlanBlockProgressLine(fraction: block.trainedFraction)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.capyPress)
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
    /// Opens the session through `openWorkout`, which closes a finished session's page left open
    /// on another tab and shows a running one instead (review 22: "Start" did nothing then).
    private func start(_ day: TrainingDay) {
        let readies = day.isCycling && day.status == .planned && day.startedAt == nil
        if readies { router.readyRideDayID = day.id }
        router.openWorkout(dayID: day.id)
        // Another session runs and stays on screen: this ride wasn't opened.
        if readies, router.workoutRoute?.dayID != day.id, router.readyRideDayID == day.id {
            router.readyRideDayID = nil
        }
    }

    private func startPendingDay() {
        if let id = pendingDeleteDayID {
            // Confirmed in the preview, at its ⋯ (issue #1098).
            pendingDeleteDayID = nil
            SessionRemoval.delete(
                dayID: id, context: modelContext,
                services: .init(router: router, calendarSync: calendarSync, sensors: sensors, backup: trainingBackup)
            )
            // A day on its way out is never started or skipped as well.
            pendingSkipDayID = nil
            pendingStartDayID = nil
            return
        }
        if let id = pendingSkipDayID {
            pendingSkipDayID = nil
            if let pending = trainingDay(id) { skip([pending]) }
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

    /// Skips `days` at once, without a question (issue #1099), like the session's own Skip: each
    /// ends its own stopwatch if it holds the shared slot, never another day's, and a ride under
    /// way is left out (`SessionCoordinator.skipFromToday`). "Undo" shows for a moment.
    private func skip(_ days: [TrainingDay]) {
        let context = SessionContext(
            context: modelContext, allMetrics: allMetrics, snapshots: snapshots,
            increment: prefs.effectiveStepKg, oneRMIncrement: prefs.oneRMIncrementKg
        )
        let skipped = sessions.skipFromToday(days, in: context)
        for entry in skipped {
            RestTimerController.shared.endSession(dayID: entry.dayID)
        }
        guard !skipped.isEmpty else { return }
        withAnimation(CapyTheme.Motion.move(reduceMotion: reduceMotion)) {
            lastSkip = SkipUndo(days: skipped)
        }
    }

    /// "Undo": the days of the last skip come back as they were, unless trained since.
    private func undo(_ entry: SkipUndo) {
        sessions.undoSkipFromToday(entry.days)
        withAnimation(CapyTheme.Motion.move(reduceMotion: reduceMotion)) { lastSkip = nil }
    }

    /// Whether `day` is one of the running block's missed days (its preview then says "Catch up").
    private func isMissed(_ day: TrainingDay) -> Bool {
        guard let block = runningBlock else { return false }
        return TodayOverview.overview(days: candidates(of: block), today: now).missed.contains(day.id)
    }

    private func canMoveToToday(_ day: TrainingDay) -> Bool {
        guard let block = runningBlock else { return false }
        return TodayOverview.canMoveToToday(day.id, in: candidates(of: block), today: now)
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

/// The head of Today's block card (issue #1078): the block's name and the current week out of
/// the block's planned weeks, as on Progress › Running block.
private struct TodayBlockCardHeader: View {
    let name: String
    let strip: BlockWeekStrip.Strip

    var body: some View {
        CapyAdaptiveStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
            Text(verbatim: name.isEmpty ? String(localized: "Block") : name)
                .font(.capyLabel.weight(.semibold))
                .foregroundStyle(CapyTheme.ink)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let number = strip.currentWeekNumber {
                Text("Week \(number) of \(strip.plannedWeekCount)")
                    .font(.capyRowSubtitle)
                    .monospacedDigit()
                    .foregroundStyle(CapyTheme.muted)
            }
        }
    }
}
