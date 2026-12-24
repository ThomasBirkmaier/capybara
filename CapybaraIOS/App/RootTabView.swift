import SwiftUI
import SwiftData
import CapybaraTraining
import CapybaraDesignTokens

/// Wraps the training-day id for the training-session push. Equatable/Hashable both stay
/// keyed on `dayID` only (matching `id`) so a `readOnly` flip alone never re-triggers the
/// destination's identity change.
struct WorkoutRoute: Identifiable, Hashable {
    let dayID: UUID
    /// History opens every day strictly read-only, regardless of its status — see
    /// `TrainingSessionScreen.readOnly`.
    let readOnly: Bool
    var id: UUID { dayID }

    static func == (lhs: WorkoutRoute, rhs: WorkoutRoute) -> Bool {
        lhs.dayID == rhs.dayID
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(dayID)
    }
}

/// One pushed level in the Start tab's own `NavigationStack` (issue #389 routing fix). Every
/// dynamic push this tab makes — including the training session — funnels through ONE explicit
/// path (`AppRouter.startPath`) instead of several independent `.navigationDestination(item:)`
/// optionals. SwiftUI does not compose multiple item-driven destinations declared on the same
/// stack: each tracks its own fixed insertion point rather than "on top of whatever is currently
/// displayed", so a second push (e.g. the training session, opened from a screen already pushed
/// by the first) lands at the wrong depth, and clearing it later collapses the whole stack back
/// to the tab root. A single shared path sidesteps this because every push/pop is a mutation of
/// the SAME array SwiftUI already treats as the stack's one source of truth.
///
/// Issue #595: the training session is the only push left on this tab. "Block" opens the running
/// block in the Plan tab (`AppRouter.openBlockInPlan`), and the block statistics live in Progress.
enum StartRoute: Hashable {
    case workout(WorkoutRoute)
}

/// Plan tab equivalent of `StartRoute`. `PlanBlockScreen` (pushed as `.block`) itself pushes
/// both `.planDay` (a still-`.planned` day, the plan editor) and `.workout` (an already-logged
/// day, straight into training mode) further down the SAME path.
enum PlanningRoute: Hashable {
    /// `PlanBlockScreen`: the running block or a draft, editable.
    case block(UUID)
    /// `EarlierBlockScreen` (issue #515, the former History detail): a closed block, read-only.
    case earlierBlock(UUID)
    /// `AllEarlierBlocksScreen`, from "All ›" next to "Earlier blocks" (issue #577).
    case allEarlierBlocks
    /// `ClaudeExchangeScreen`, from the week sheet's "Choose folder…" while no folder is set (#973).
    case claudeExchange
    /// `PlanDayScreen` — was `PlanBlockScreen`'s own `planRoute`.
    case planDay(PlanDayRoute)
    case workout(WorkoutRoute)
    /// `CoachedAthleteScreen` (issue #579): a coached athlete's 1RMs and blocks.
    case coachedAthlete(UUID)
    /// `ProgressLiftScreen` of one of a coached athlete's main lifts, from their page (issue
    /// #1016): the same lift page as in Progress, its 1RM entries included.
    case coachedAthleteLift(UUID)
    /// `CoachNotesScreen` (issue #662): the notebook Claude keeps, of the own profile (`nil`) or
    /// a coached athlete.
    case coachNotes(UUID?)
    /// `BlockOverviewScreen` of a block, above the block's own page: from "Block review" in an
    /// earlier block's menu (issue #1015), and after "Close block" or from "Block complete" at the
    /// end of its last session (issue #1019, with "Next block" below the tiles).
    case blockOverview(UUID, showsNextBlock: Bool = false)
    /// A page behind that block page's tiles (issue #1015), via `AppRouter.openBlockPage(_:of:)`.
    case blockPage(UUID, BlockPage)
}

/// Ride tab equivalent of `StartRoute` (issue #464): the live ride of a free or library ride, a
/// History ride opened read-only, the library and one of its rides, the devices the tab links
/// to and the activity import. All on the tab's one path, so the live ride lands on top like
/// elsewhere.
enum RideRoute: Hashable {
    case workout(WorkoutRoute)
    case library
    case template(String)
    /// Issue #474: every ride of one unit, by `RideHistory.key`.
    case history(String)
    /// Issue #483: every ridden ride, by month; under "All" every imported activity too (#1022).
    case allRides
    case devices
    /// Issue #592: an imported activity, by `ExternalActivity.id`.
    case activity(UUID)
    /// `ActivityImportScreen`, from the import button in All rides' bar (issue #1022).
    case importActivities
}

/// Progress tab equivalent of `StartRoute` (issue #520): one main lift's progress (with its 1RM
/// entries since #978), the exercise history list and one exercise, and the running block's statistics. All on the
/// tab's one path, like every other tab.
enum ProgressRoute: Hashable {
    /// `ProgressLiftScreen`: one main lift, by `Exercise.id`.
    case lift(UUID)
    /// `ProgressExercisesScreen`: "Trained / All", the trained exercises or the whole library,
    /// searchable (issue #1026).
    case exercises
    /// `ExerciseHistoryScreen` for one exercise; a main lift's is `ProgressLiftScreen` (#978).
    case exercise(UUID)
    /// `ExerciseEditScreen` for one exercise, from the pencil on its page (issue #1011).
    case editExercise(UUID)
    /// `BlockOverviewScreen` of the running block (issue #595: its one way in; #980).
    case blockOverview(UUID)
    /// A page behind the block page's tiles (issue #980), via `AppRouter.openBlockPage(_:of:)`.
    case blockPage(UUID, BlockPage)
    /// `ProgressLoadScreen`: the training load in detail (issue #594).
    case load
    /// `ProgressBikeScreen`: the power curve and the power profile on one page (issue #987).
    case bike
    case workout(WorkoutRoute)
}

private extension [ProgressRoute] {
    var containsWorkout: Bool { contains { if case .workout = $0 { true } else { false } } }
}

private extension [RideRoute] {
    var containsWorkout: Bool { contains { if case .workout = $0 { true } else { false } } }
}

private extension [StartRoute] {
    var containsWorkout: Bool { contains { if case .workout = $0 { true } else { false } } }
}

private extension [PlanningRoute] {
    var containsWorkout: Bool { contains { if case .workout = $0 { true } else { false } } }
}

/// Screen-spanning navigation: tab selection plus the "open training mode" request. Screens
/// reach it via `@Environment(AppRouter.self)`. The selected tab is persisted directly in `UserDefaults`
/// (as `ActiveWorkoutState` does for the running workout) so a cold relaunch restores the last-used tab.
@Observable @MainActor
final class AppRouter {
    /// Persisted across launches: writing a new tab stores its raw value, so the next cold
    /// launch restores it. Transient launch-argument overrides (DEBUG smokes) opt out via
    /// `persistsSelection`, so a one-off `-openPlanning` run can't stick the app on Plan.
    var selectedTab: AppTab {
        didSet {
            if let returnTrip, !returnTrip.stands(whileShowing: selectedTab) { self.returnTrip = nil }
            guard AppTabRouting.shouldPersist(
                persistsSelection: persistsSelection, newTab: selectedTab, oldTab: oldValue
            ) else { return }
            UserDefaults.standard.set(selectedTab.rawValue, forKey: AppTabRouting.selectedTabKey)
        }
    }
    /// Issue #1147: where Back from the page a tab-switching link opened leads, until the athlete
    /// picks another tab or leaves that page some other way (`TabReturnTrip`).
    @ObservationIgnored var returnTrip: TabReturnTrip?
    var workoutRoute: WorkoutRoute?
    /// The tab whose `NavigationStack` hosts the pushed `workoutRoute` (issue #389) — stamped
    /// from `selectedTab` in `openWorkout`, so the tab that opened the session is the one that
    /// pushes it. `nil` alongside `workoutRoute == nil` means no session is pushed anywhere.
    var workoutTab: AppTab?
    /// A ride day whose live route should open on the ride screen, ready to start (issue #485):
    /// set by "Start ride" (the ride day or Today), taken by that route when it appears.
    var readyRideDayID: UUID?

    /// Each tab's own `NavigationStack` path (issue #389 routing fix) — the single explicit
    /// source of truth every dynamic push on that tab (including the training session) goes
    /// through, so a push always lands on top of whatever else is already pushed and a pop only
    /// removes that top level. `RootTabView` binds each of these directly to its tab's
    /// `NavigationStack(path:)`.
    var startPath: [StartRoute] = []
    var planningPath: [PlanningRoute] = []
    var ridePath: [RideRoute] = []
    var progressPath: [ProgressRoute] = []
    /// Issue #515: Settings is a sheet behind the gear on Today (issue #572), no longer a tab.
    var isSettingsPresented = false
    /// Issue #980: the last review the block page computed per block, which the pages behind it
    /// read instead of computing it again, with what it was computed for (`BlockReviewReader`).
    /// Not observed: writing it redraws nothing.
    @ObservationIgnored var blockReviews: [UUID: CachedBlockReview] = [:]
    /// Issue #579: the coached athlete being deleted, from the moment their screen pops until the
    /// delete has run; the Plan tab hides their row meanwhile and runs the delete.
    var deletingAthleteID: UUID?
    /// Issue #1114: the block a plan import is changing while its page lies below a started session.
    /// The page can't close then, so it reads none of the days the import deletes.
    private(set) var blockBeingImported: UUID?
    /// Issue #714: the coached athlete the Progress tab shows, nil for the own profile. Not
    /// persisted, so every launch starts on the own profile; its pushed screens read it too.
    var progressAthleteID: UUID?

    @ObservationIgnored private let persistsSelection: Bool

    /// - Parameter initialTab: when provided (DEBUG launch-argument smokes) it forces the
    ///   starting tab *without* persisting it; otherwise the last persisted tab is restored,
    ///   falling back to `.start`.
    init(initialTab: AppTab? = nil, showsSettings: Bool = false) {
        let (tab, persists) = AppTabRouting.initialSelection(
            initialTab: initialTab,
            storedRaw: UserDefaults.standard.string(forKey: AppTabRouting.selectedTabKey)
        )
        persistsSelection = persists
        selectedTab = tab
        isSettingsPresented = showsSettings
    }

    /// Pushes the training session onto `selectedTab`'s own path. Never pushes a second session:
    /// one already pushed for the same day is just shown (its tab selected), so a double-tap is a
    /// no-op, and so is one whose day holds the stopwatch. One pushed for ANOTHER day — a ride
    /// day left open on the Plan or Ride tab, whose screen keeps the tab bar — is closed first,
    /// like its back chevron would (issue #569: "Ride now" used to do nothing then), and a route
    /// whose entry is no longer on its tab's path is dropped. `workoutRoute`/`workoutTab` are only assigned once a tab that can actually host
    /// the push is known (issue #399, finding 4). Settings (a sheet since #515) has no session
    /// opener.
    func openWorkout(dayID: UUID, readOnly: Bool = false) {
        if let current = workoutRoute, let tab = workoutTab, hostsWorkout(on: tab) {
            // The same day, or a session whose stopwatch is running there: show it, never pop it.
            if current.dayID == dayID || Self.holdsStopwatch(current.dayID) {
                selectedTab = tab
                return
            }
            popWorkout(on: tab)
        }
        workoutRoute = nil
        workoutTab = nil
        let route = WorkoutRoute(dayID: dayID, readOnly: readOnly)
        switch selectedTab {
        case .start:
            workoutRoute = route
            workoutTab = .start
            startPath.append(.workout(route))
        case .planning:
            workoutRoute = route
            workoutTab = .planning
            planningPath.append(.workout(route))
        case .ride:
            workoutRoute = route
            workoutTab = .ride
            ridePath.append(.workout(route))
        case .progress:
            workoutRoute = route
            workoutTab = .progress
            progressPath.append(.workout(route))
        }
    }

    /// Issue #569: closes every screen of the session `dayID` — its training route and a plan-day
    /// editor — on every tab, before the day is deleted, so no screen reads a deleted day.
    func closeScreens(ofDay dayID: UUID) {
        startPath = Self.truncated(startPath) { route in
            if case .workout(let workout) = route { workout.dayID == dayID } else { false }
        }
        planningPath = Self.truncated(planningPath) { route in
            switch route {
            case .workout(let workout): workout.dayID == dayID
            case .planDay(let planDay): planDay.dayID == dayID
            default: false
            }
        }
        ridePath = Self.truncated(ridePath) { route in
            if case .workout(let workout) = route { workout.dayID == dayID } else { false }
        }
        progressPath = Self.truncated(progressPath) { route in
            if case .workout(let workout) = route { workout.dayID == dayID } else { false }
        }
    }

    /// Whether the shared stopwatch slot belongs to `dayID`.
    private static func holdsStopwatch(_ dayID: UUID) -> Bool {
        WorkoutStopwatchSlot.owns(storedDayID: stopwatchDayID, forDayID: dayID)
    }

    private static var stopwatchDayID: UUID? {
        let raw = UserDefaults.standard.string(forKey: ActiveWorkoutState.storageKey) ?? ""
        return ActiveWorkoutState.decode(raw)?.dayId
    }

    /// Whether `tab`'s path still carries a training session.
    private func hostsWorkout(on tab: AppTab) -> Bool {
        switch tab {
        case .start: startPath.containsWorkout
        case .planning: planningPath.containsWorkout
        case .ride: ridePath.containsWorkout
        case .progress: progressPath.containsWorkout
        }
    }

    /// Pops `tab`'s training session and whatever was pushed above it.
    private func popWorkout(on tab: AppTab) {
        switch tab {
        case .start:
            startPath = Self.truncated(startPath) { if case .workout = $0 { true } else { false } }
        case .planning:
            planningPath = Self.truncated(planningPath) { if case .workout = $0 { true } else { false } }
        case .ride:
            ridePath = Self.truncated(ridePath) { if case .workout = $0 { true } else { false } }
        case .progress:
            progressPath = Self.truncated(progressPath) { if case .workout = $0 { true } else { false } }
        }
    }

    /// `path` up to (not including) its first level matching `isTarget`; unchanged without one.
    private static func truncated<Route>(_ path: [Route], at isTarget: (Route) -> Bool) -> [Route] {
        guard let index = path.firstIndex(where: isTarget) else { return path }
        return Array(path[..<index])
    }

    /// Issue #980: pushes a page behind the block page's tiles where the block page is shown:
    /// onto the Progress tab's path (the running block) or the Plan tab's (a block's review,
    /// issues #1015, #1019). Mirrors `openWorkout`'s per-tab switch; Today and Ride show no block
    /// page.
    func openBlockPage(_ page: BlockPage, of blockID: UUID) {
        switch selectedTab {
        case .start, .ride: break
        case .planning: planningPath.append(.blockPage(blockID, page))
        case .progress: progressPath.append(.blockPage(blockID, page))
        }
    }

    /// Issue #595: "Block" on the Today tab opens the block in the Plan tab, the one screen of a
    /// block (it used to push a second, read-only day list onto the Today tab). A Plan path that
    /// already starts at this block is kept, so screens the athlete left open there stay.
    func openBlockInPlan(_ blockID: UUID) {
        let origin = selectedTab
        selectedTab = .planning
        if planningPath.first != .block(blockID) {
            planningPath = [.block(blockID)]
        }
        beginReturnTrip(from: origin)
    }

    /// Issue #1013: a week on the block page's "Done" page opens the block's sessions in the
    /// Plan tab, where they open one by one: the running or an open block in its editor (on top of
    /// its coached athlete, so Back leads to them), a closed one as its earlier-block page. A Plan
    /// path that already holds that page is kept with whatever the athlete left open above it, like
    /// `openBlockInPlan`, and so is one whose session holds the stopwatch, which is never popped
    /// (as in `openWorkout`).
    func openBlockSessions(_ blockID: UUID, isClosed: Bool, coachedAthleteID: UUID?) {
        let target: PlanningRoute = isClosed ? .earlierBlock(blockID) : .block(blockID)
        // Issue #1015: on an earlier block's review in the Plan tab itself, the tap leads back
        // down to that block's page; only the review's pages lie above it there.
        if selectedTab == .planning, let index = planningPath.firstIndex(of: target) {
            planningPath.removeSubrange(planningPath.index(after: index)...)
            return
        }
        let origin = selectedTab
        selectedTab = .planning
        // Issue #1147: Back from the page it lands on leads back to the "Done" page in Progress.
        defer { beginReturnTrip(from: origin) }
        guard !planningPath.contains(target), !planningHoldsRunningSession else { return }
        planningPath = coachedAthleteID.map { [.coachedAthlete($0), target] } ?? [target]
    }

    /// Issue #1019: the review of a block after "Close block" and from "Block complete" at the end
    /// of its last session, always a page in the Plan tab (it used to be a sheet with its own
    /// stack): the block page with "Next block" below it, above the block's own page (an earlier
    /// block's page once it is closed, else its editor, as in `openBlockSessions`) and a coached
    /// athlete's page, so Back leads to the block's weeks and then to the athlete. A Plan path
    /// whose session holds the stopwatch is never popped (as in `openWorkout`): the two pages go
    /// on top of it instead, once.
    func openBlockReview(of block: TrainingBlock) {
        let blockID = block.id
        let base: PlanningRoute = BlockLifecycle.isClosed(block.lifecycleCandidate)
            ? .earlierBlock(blockID) : .block(blockID)
        let pages: [PlanningRoute] = [base, .blockOverview(blockID, showsNextBlock: true)]
        selectedTab = .planning
        if planningHoldsRunningSession {
            if Array(planningPath.suffix(pages.count)) != pages { planningPath.append(contentsOf: pages) }
            return
        }
        let athleteID = block.profile?.isCoachedAthlete == true ? block.profile?.id : nil
        planningPath = (athleteID.map { [PlanningRoute.coachedAthlete($0)] } ?? []) + pages
    }

    /// Whether the Plan tab's path holds a session whose day owns the stopwatch, which a route
    /// change there must never pop.
    private var planningHoldsRunningSession: Bool { planningPath.contains { Self.isRunningSession($0) } }

    private static func isRunningSession(_ route: PlanningRoute) -> Bool {
        if case .workout(let workout) = route { holdsStopwatch(workout.dayID) } else { false }
    }

    /// Issue #1016: a coached athlete's progress, from their page in Plan: the Progress tab with
    /// them picked, at its root (a path left there belonged to whoever it showed before).
    func openProgress(ofAthlete athleteID: UUID) {
        if progressAthleteID != athleteID {
            progressPath = []
            progressAthleteID = athleteID
        }
        selectedTab = .progress
    }

    /// Review L31: the own main lifts in Progress, from the hint on a Today card. Since #978 each
    /// lift's 1RM entries are on its page, so the hint opens "Exercises" (on "Trained", where it
    /// starts, issue #1026): every main lift, and the plus whose menu tracks another exercise (#1034).
    func openProgressLifts() {
        let origin = selectedTab
        selectedTab = .progress
        progressAthleteID = nil
        progressPath = [.exercises]
        beginReturnTrip(from: origin)
    }

    /// Shows a block just imported from a Claude plan (issue #442): the Plan tab with the block
    /// pushed as its only level, whatever was pushed there before.
    /// Opens block `blockID` in the Plan tab; a coached athlete's block (issue #579) on top of
    /// that athlete's screen, so Back leads to them.
    /// A path whose session holds the stopwatch is never popped (issue #1114, as in
    /// `openBlockReview`): the block goes on top of it.
    func openPlanningBlock(_ blockID: UUID, coachedAthleteID: UUID? = nil) {
        selectedTab = .planning
        if planningHoldsRunningSession {
            if planningPath.last != .block(blockID) { planningPath.append(.block(blockID)) }
            return
        }
        planningPath = coachedAthleteID.map { [.coachedAthlete($0), .block(blockID)] } ?? [.block(blockID)]
    }

    /// Issue #1114: whether the session on screen stays when the app would open another place by
    /// itself (`AppTabRouting.staysOnSession`).
    var staysOnSession: Bool {
        AppTabRouting.staysOnSession(
            sessionDayID: workoutRoute?.dayID, sessionTab: workoutTab, selectedTab: selectedTab,
            stopwatchDayID: Self.stopwatchDayID
        )
    }

    /// Before a plan import changes block `blockID`: closes its pages in the Plan tab, but never
    /// the page of a session whose stopwatch has been started, nor those below it (issue #1114).
    /// The block's own page below that session shows nothing until `importEnded()`.
    func closePlanPages(ofBlock blockID: UUID) {
        func showsBlock(_ route: PlanningRoute) -> Bool { route == .block(blockID) || route == .earlierBlock(blockID) }
        let kept = AppTabRouting.planPagesKept(
            pageCount: planningPath.count,
            blockPages: planningPath.indices.filter { showsBlock(planningPath[$0]) },
            session: planningPath.firstIndex { Self.isRunningSession($0) }
        )
        if kept < planningPath.count { planningPath.removeSubrange(kept...) }
        if planningPath.contains(where: { showsBlock($0) }) { blockBeingImported = blockID }
    }

    /// The import sheet is gone: the pages it hid show their block again.
    func importEnded() {
        blockBeingImported = nil
    }

    /// Pops the Plan stack to just below the first screen of block `blockID`, before it is closed or
    /// deleted (issue #579): a coached athlete's block returns to that athlete, an own block to the
    /// tab root as before. Everything pushed above the block goes with it.
    func popPlanning(belowBlock blockID: UUID) {
        if let index = planningPath.firstIndex(where: { $0 == .block(blockID) || $0 == .earlierBlock(blockID) }) {
            planningPath.removeSubrange(index...)
        } else {
            planningPath.removeAll()
        }
    }

    /// Clears `workoutRoute`/`workoutTab` once `tab`'s own path no longer carries the pushed
    /// session — driven by `RootTabView`'s `.onChange` on each tab's path (back chevron, the
    /// interactive swipe, or Finish/Skip's `dismiss()` all remove the path's top entry the same
    /// way). Only the tab that actually owns the route may clear it, so one tab's pop can never
    /// tear down a session another tab is hosting; a change on a foreign tab's path, or one that
    /// still carries the session (auto-finish, which stays in place), is a no-op.
    func workoutRoutePopped(stillPresent: Bool, tab: AppTab) {
        guard workoutTab == tab, !stillPresent else { return }
        workoutRoute = nil
        workoutTab = nil
    }
}

/// What builds the tabs anew when it changes: a restore (issue #558) or a newly applied color
/// scheme (issue #954).
nonisolated private struct TabsIdentity: Hashable {
    let restoreCount: Int
    let theme: AppearanceTheme
}

/// Four tabs (Today / Plan / Ride / Progress, issues #515, #520), Settings as a sheet; the training mode is pushed onto whichever
/// tab opened it, with its own tab bar hidden (issue #389) — no tab bar in the gym, the native
/// edge-swipe (or the back chevron) leaves it.
struct RootTabView: View {
    @State private var router: AppRouter
    /// Writes the Claude exchange file (issue #441) after saves and on backgrounding; read by
    /// Settings › Claude exchange.
    @State private var claudeExchange = ClaudeExchangeController()
    /// Issue #662: the coach notebooks read from the exchange folder.
    @State private var coachNotes = CoachNotesStore()
    /// Issue #558: the automatic backup into its own folder; read by Settings › Backup and the
    /// session/ride finish.
    @State private var trainingBackup = TrainingBackupController()
    /// Issue #519: keeps the calendar entries of sessions in step with their days.
    @State private var calendarSync = CalendarSync()
    /// The ride's Bluetooth devices (issue #449), read by the ride screen and Settings › Devices.
    @State private var sensors = SensorHub.shared
    /// Issue #592: the activity import, from Ride › All rides (issue #1022) or a file another app
    /// hands over.
    @State private var activityImport = ActivityImportController()
    /// A block just created by `ClaudePlanImportSheet`, opened once the sheet has dismissed so the
    /// tab switch + push don't race the dismissal (issue #442).
    /// The block a Claude plan just created or changed, and its coached athlete (issue #579).
    @State private var importedBlock: (blockID: UUID, coachedAthleteID: UUID?)?
    /// Set on `.background`, consumed on the next `.active`: only a real return from the background
    /// (not Control Center, an alert or Face ID — inactive → active) re-offers discarded plans.
    @State private var returningFromBackground = false
    @Environment(\.scenePhase) private var scenePhase
    /// Issue #641: the launch intro over this view, if one is playing (absent in previews).
    @Environment(LaunchIntro.self) private var launchIntro: LaunchIntro?
    /// Issue #954: the color scheme; a newly applied one builds the tabs anew.
    @Environment(ThemeStore.self) private var themeStore
    /// Mirrors `TrainingSessionScreen`'s storage so minimizing/restoring the pushed screen can
    /// pause/resume the shared stopwatch slot without the session screen itself being alive to react.
    @AppStorage(ActiveWorkoutState.storageKey) private var workoutStateRaw = ""
    /// Issue #448: a ride's crash anchor lives here (a ride has no logged sets to anchor on).
    @AppStorage(ActiveRideState.storageKey) private var rideStateRaw = ""
    /// For `SessionCoordinator` (the launch's healing reads the day's last logged set, issue #319)
    /// and `RideFingerprintRefresher` (performance review H3); no other mutation in this file
    /// touches SwiftData.
    @Environment(\.modelContext) private var modelContext

    init() {
        #if DEBUG
        // Simulator smokes: gestures can't be injected, so allow starting on a tab.
        let showsSettings = CommandLine.arguments.contains("-openSettings")
        // `-openExercises`: Progress › Exercises (issue #1026), pushed below.
        let opensExercises = CommandLine.arguments.contains("-openExercises")
        let initialTab: AppTab? = if showsSettings {
            .start
        } else if CommandLine.arguments.contains("-openPlanning")
            || CommandLine.arguments.contains("-openPlanBlock")
            || CommandLine.arguments.contains("-openPlanDay")
            || CommandLine.arguments.contains("-openHistory")
            || CommandLine.arguments.contains("-openCoachNotes") {
            .planning
        } else if CommandLine.arguments.contains("-openRideTab")
            || CommandLine.arguments.contains("-openImportedRide")
            || CommandLine.arguments.contains("-openAllRides")
            || CommandLine.arguments.contains("-openRideHistory") {
            .ride
        } else if CommandLine.arguments.contains("-openProgress") || opensExercises {
            .progress
        } else {
            nil
        }
        #else
        let showsSettings = false
        let initialTab: AppTab? = nil
        #endif
        let appRouter = AppRouter(initialTab: initialTab, showsSettings: showsSettings)
        #if DEBUG
        if opensExercises { appRouter.progressPath = [.exercises] }
        #endif
        _router = State(initialValue: appRouter)
    }

    /// Review 22: only a running session holds Claude's plans back, not a finished one's page.
    /// Outside `body`, which is already at the edge of what the type checker solves in time.
    private var mayOfferPlans: Bool {
        AppTabRouting.mayOfferPlans(workoutStateRaw: workoutStateRaw, rideStateRaw: rideStateRaw)
    }

    /// The four tabs, apart from `body`'s long chain of modifiers so each type-checks in time.
    @ViewBuilder private var tabs: some View {
        @Bindable var router = router
        TabView(selection: $router.selectedTab) {
            // Issue #512: the first tab is "Today"; `AppTab.start` keeps its persisted raw value.
            // Issue #1097: every tab's first page leads back to a session that isn't in sight.
            Tab("Today", systemImage: "house", value: AppTab.start) {
                NavigationStack(path: $router.startPath) {
                    TodayScreen()
                        .sessionResumeBar(on: .start)
                }
            }
            Tab("Plan", systemImage: "calendar", value: AppTab.planning) {
                NavigationStack(path: $router.planningPath) {
                    PlanningScreen()
                        .sessionResumeBar(on: .planning)
                }
            }
            Tab("Ride", systemImage: "bicycle", value: AppTab.ride) {
                NavigationStack(path: $router.ridePath) {
                    RideTabScreen()
                        .sessionResumeBar(on: .ride)
                }
            }
            // Issue #520: "Is it working?"
            Tab("Progress", systemImage: "chart.line.uptrend.xyaxis", value: AppTab.progress) {
                NavigationStack(path: $router.progressPath) {
                    ProgressScreen()
                        .sessionResumeBar(on: .progress)
                }
            }
        }
    }

    var body: some View {
        @Bindable var router = router
        tabs
        // Issue #558: a restore replaces every model, so the tabs are built afresh after it (no
        // screen keeps reading a deleted one); `willReplaceData` below empties the paths first.
        // Issue #954: a newly applied color scheme builds them afresh too, so every color
        // resolves against it. Only the tabs (never this view, its sheets or the sensor hub), and
        // only while no session or ride is open (`applyThemeSelection`); the paths stay.
        .id(TabsIdentity(restoreCount: trainingBackup.restoreCount, theme: themeStore.applied))
        // A scheme picked while a session held the switch applies once the session has ended.
        .onChange(of: isSessionOpen) { _, isOpen in
            if !isOpen, !router.isSettingsPresented { applyThemeSelection() }
        }
        // Issue #894: a failed save or a backup failing for days shows above every tab.
        .storageNotices(backup: trainingBackup)
        // Issue #515: Settings behind the gear on Today (issue #572). Plain, unbound stack (issue #399,
        // finding 4) — Settings has no session opener and no block page.
        // Issue #954: a scheme picked in Settings › Appearance applies once Settings has closed.
        .sheet(isPresented: $router.isSettingsPresented, onDismiss: applyThemeSelection) {
            SettingsSheet()
                .environment(router)
                .environment(themeStore)
                .environment(claudeExchange)
                .environment(trainingBackup)
                .environment(sensors)
        }
        .environment(router)
        .environment(claudeExchange)
        .environment(coachNotes)
        .environment(calendarSync)
        .environment(sensors)
        .environment(trainingBackup)
        .environment(activityImport)
        // Issue #442: the one plan Claude wrote that is on offer, from whichever way it came in.
        .sheet(item: pendingPlanBinding, onDismiss: importSheetDismissed) { pending in
            ClaudePlanImportSheet(
                pending: pending,
                onImported: { rememberImportedBlock($0, from: pending) },
                onWillReplace: closeScreens(ofBlock:),
                onWillRevise: closeScreens(ofBlock:days:),
                onWillLog: closeScreens(ofDays:)
            )
            .environment(claudeExchange)
        }
        // Issue #592: an activity file handed over by another app (share sheet, Files, AirDrop).
        .sheet(isPresented: $activityImport.isSheetPresented) {
            ActivityImportSheet()
                .environment(activityImport)
        }
        // After the last sheet, so every sheet above draws its buttons in the scheme's tint.
        .tint(CapyTheme.systemTint(for: themeStore.applied))
        // Issue #641: a sheet that comes up at launch (a plan waiting in the exchange folder) ends
        // the launch intro instead of sliding up over it.
        .onChange(of: claudeExchange.pendingPlan != nil || activityImport.isSheetPresented) { _, shows in
            if shows { launchIntro?.skip() }
        }
        // "Open in Capybara" for a `.capyplan` (Claude app, Files, AirDrop), or an activity file.
        .onOpenURL { url in
            // Issue #1093: a tap on the Lock Screen widget starts today's session.
            if WeekSnapshot.isTodaysSessionLink(url) {
                TodaysSessionOpener.shared.request()
                return
            }
            // Issue #962: a tap on the "This week" widget opens Today. Issue #1114: not away from a
            // started session; leaving a ride's screen ends its recording.
            if WeekSnapshot.isTodayLink(url) {
                launchIntro?.skip()
                if !router.staysOnSession { router.selectedTab = .start }
                return
            }
            guard url.isFileURL else { return }
            // Issue #641: a file that opens the app doesn't wait behind the launch intro.
            launchIntro?.skip()
            if ActivityImportController.isActivityFile(url) {
                activityImport.open(url)
            } else {
                claudeExchange.openPlanFile(url)
            }
        }
        // Issue #1093: "Start today's session" from the Lock Screen, Control Center, the Action
        // button, Siri or Shortcuts.
        .opensTodaysSession(router: router, launchIntro: launchIntro)
        .task {
            activityImport.onImported = { [trainingBackup, modelContext] changed in
                trainingBackup.markSeriesChanged(changed)
                trainingBackup.backUp(.manual)
                RideFingerprintRefresher.shared.refresh(modelContext)
            }
            trainingBackup.willReplaceData = { [router] in
                router.startPath = []
                router.planningPath = []
                router.ridePath = []
                router.progressPath = []
                router.progressAthleteID = nil
            }
            // A restore brings the imported rides back without their stored figures. Making
            // them saves, which waits for the backup that follows an import or a restore.
            RideFingerprintRefresher.shared.isBackupRunning = { [trainingBackup] in trainingBackup.isBackingUp }
            trainingBackup.activitySeriesReplaced = { [modelContext] in
                RideFingerprintRefresher.shared.refresh(modelContext)
            }
            // Issue #319: a stopwatch a force quit or a crash left running stops at the last
            // thing the app recorded. Review R-8: not the ride the launch picked up and the
            // rider rides on.
            sessions.healOrphanedStopwatch(pickedUpRide: sensors.ridingPickedUpDayID, now: Date())
            // Issue #514: a rest or Live Activity left from a session that no longer runs.
            RestTimerController.shared.endStaleSessions(
                activeDayID: ActiveWorkoutState.decode(workoutStateRaw)?.dayId
            )
            if mayOfferPlans {
                claudeExchange.scanForPlans()
            }
            #if DEBUG
            claudeExchange.offerDemoReplacementPlan()
            #endif
            claudeExchange.deliverClaudeExtension()
            refreshCoachNotes()
            calendarSync.syncNow()
            RideFingerprintRefresher.shared.refresh(modelContext)
            // Issue #962: the widget's week as this launch finds it (a new install, an update).
            WeekWidgetSnapshot.refresh(context: modelContext)
        }
        // Each tab's own path is the single source of truth for what's pushed on it (issue #389);
        // once a pop (back chevron, interactive swipe, or Finish/Skip's `dismiss()`) removes the
        // training session's entry, mirror that into `workoutRoute`/`workoutTab` so the resume bar,
        // `SessionPeekResolver`, and the pause/resume `onChange` below stay correct. Auto-finish
        // (issue #43) never pops — the path still carries `.workout`, so `stillPresent` stays
        // true and this is a no-op, matching "finishes in place."
        // Issue #514: the slot changed (finished, cleared after a deleted block, taken by another
        // day): a rest of a session that no longer runs goes, with its Live Activity.
        .onChange(of: workoutStateRaw) { _, raw in
            RestTimerController.shared.endStaleSessions(activeDayID: ActiveWorkoutState.decode(raw)?.dayId)
            if raw.isEmpty { runFollowUpsHeldBySession() }
        }
        .onChange(of: rideStateRaw) { _, raw in
            if raw.isEmpty { runFollowUpsHeldBySession() }
        }
        .onChange(of: router.startPath) { old, new in
            router.workoutRoutePopped(stillPresent: new.containsWorkout, tab: .start)
            router.pathChanged(on: .start, from: old.count, to: new.count)
        }
        .onChange(of: router.planningPath) { old, new in
            router.workoutRoutePopped(stillPresent: new.containsWorkout, tab: .planning)
            router.pathChanged(on: .planning, from: old.count, to: new.count)
        }
        .onChange(of: router.ridePath) { old, new in
            router.workoutRoutePopped(stillPresent: new.containsWorkout, tab: .ride)
            router.pathChanged(on: .ride, from: old.count, to: new.count)
        }
        .onChange(of: router.progressPath) { old, new in
            router.workoutRoutePopped(stillPresent: new.containsWorkout, tab: .progress)
            router.pathChanged(on: .progress, from: old.count, to: new.count)
        }
        // Issue #441: flush a pending (debounced) Claude-exchange export before suspension, and
        // (#558) write the backup if anything changed. The stopwatch deliberately doesn't react to
        // the scene phase (#388).
        // Issue #442: coming back to the foreground looks for a new plan in the folder — but never
        // pops a sheet over a running training session.
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                returningFromBackground = true
                claudeExchange.flushIfPending()
                trainingBackup.appDidEnterBackground()
            case .active:
                let fromBackground = returningFromBackground
                returningFromBackground = false
                calendarSync.scheduleSync(.all)
                trainingBackup.appDidBecomeActive()
                claudeExchange.deliverClaudeExtension()
                RideFingerprintRefresher.shared.refresh(modelContext)
                refreshCoachNotes()
                Task { await InstallExpiryReminderScheduler.refresh() }
                if mayOfferPlans {
                    claudeExchange.scanForPlans(returningToForeground: fromBackground)
                }
            case .inactive:
                break
            @unknown default:
                break
            }
        }
        // Issue #662: an export just ran (also right after the folder was picked or an athlete
        // got a folder), so the notebooks in it may be readable now.
        .onChange(of: claudeExchange.lastExportAt) { _, _ in refreshCoachNotes() }
        .onChange(of: router.workoutRoute) { old, new in
            // Swipe-down minimizes rather than ends the session (issue #178): pause the shared
            // stopwatch slot so the tabs' resume bar shows a frozen, not ticking, elapsed time.
            // Finish/Skip already clear `workoutStateRaw` before nil-ing the route, so this is a
            // no-op for them. Read-only sessions (opened from History) never pause/peek.
            // Issue #569: opening another day's session replaces the route in one step.
            guard old != new else { return }
            let now = Date()
            if let old { sessions.screenClosed(dayID: old.dayID, isReadOnly: old.readOnly, now: now) }
            if let new { sessions.screenOpened(dayID: new.dayID, isReadOnly: new.readOnly, now: now) }
        }
    }

    /// Issue #662: re-reads the coach notebooks from the exchange folder (off the main actor).
    private func refreshCoachNotes() {
        guard claudeExchange.isEnabled else { return }
        guard let folder = claudeExchange.resolveFolder() else {
            // Removed in Settings: nothing to show. A folder that merely doesn't resolve right
            // now keeps the last copy.
            if claudeExchange.folderState == .notConfigured { coachNotes.clear() }
            return
        }
        let ownProfileID = (try? modelContext.fetch(FetchDescriptor<AthleteProfile>()))?.ownProfile?.id
        coachNotes.refresh(
            folder: folder, ownProfileID: ownProfileID, athleteFolders: claudeExchange.athleteFolders
        )
    }

    /// Drives the import sheet from `ClaudeExchangeController.pendingPlan`; dismissing it without an
    /// import (Discard, swipe-down) discards the plan — a no-op after "Create block" cleared it.
    /// While Settings is up the sheet waits (review 59): a plan picked or pasted there closes
    /// Settings (`ClaudeExchangeScreen`), and the offer comes up once it has gone.
    private var pendingPlanBinding: Binding<PendingClaudePlan?> {
        Binding(
            get: { router.isSettingsPresented ? nil : claudeExchange.pendingPlan },
            set: { newValue in
                if newValue == nil { claudeExchange.discardPendingPlan() }
            }
        )
    }

    /// A strength session or ride is open, or a session screen is pushed.
    private var isSessionOpen: Bool {
        !workoutStateRaw.isEmpty || !rideStateRaw.isEmpty || router.workoutRoute != nil
    }

    /// Issue #954: applies the scheme picked in Appearance, unless a strength session or ride is
    /// open, a session screen is pushed or a ride screen holds the devices — building the tabs
    /// anew would close that screen and let go of the trainer. The Ride tab's own link hold
    /// doesn't lock: the rebuilt tab simply takes it again. A scheme picked while locked
    /// applies once the session has ended (`isSessionOpen`).

    private func applyThemeSelection() {
        let isLocked = ThemeSwitchGate.isLocked(
            hasActiveWorkout: !workoutStateRaw.isEmpty,
            hasActiveRide: !rideStateRaw.isEmpty,
            hasSessionScreen: router.workoutRoute != nil,
            holdsDevices: sensors.isHeldByRide
        )
        themeStore.applySelection(isLocked: isLocked)
    }

    /// Performance review H2: the Claude export and the calendar sync wait while a session or a
    /// ride is open; once its slot is cleared they catch up with what was saved meanwhile.
    private func runFollowUpsHeldBySession() {
        claudeExchange.sessionsClosed()
        calendarSync.sessionsClosed()
        RideFingerprintRefresher.shared.refresh(modelContext)
    }

    /// Kept out of `body`: building the tuple inline there is too much for the type checker.
    private func rememberImportedBlock(_ blockID: UUID, from pending: PendingClaudePlan) {
        importedBlock = (blockID: blockID, coachedAthleteID: pending.target?.coachedAthleteID)
        // Issue #720: a replaced block's days that went took their calendar entries with them.
        for identifier in claudeExchange.takeCalendarEventsToRemove() {
            calendarSync.removeEvent(identifier: identifier)
        }
        // Issue #589: a logged sheet is training like a finished session, so it goes into the backup.
        if case .logReady = pending.verdict { trainingBackup.backUp(.manual) }
        // Issue #962: a new block, a moved week or a logged sheet changes the widget's week.
        WeekWidgetSnapshot.refresh(context: modelContext)
    }

    /// Issue #720: before a plan replaces a block's days, every screen showing the block or one of
    /// its days closes, so none reads a day the import deletes.
    private func closeScreens(ofBlock blockID: UUID) {
        router.closePlanPages(ofBlock: blockID)
        let descriptor = FetchDescriptor<TrainingBlock>(predicate: #Predicate { $0.id == blockID })
        guard let block = (try? modelContext.fetch(descriptor))?.first else { return }
        for day in block.allDays { router.closeScreens(ofDay: day.id) }
    }

    /// Issue #762: before a revision changes a running block, the block's planning screens and the
    /// screens of the days it touches close. A session running on another day of the block (which
    /// the revision may not touch) keeps its screen.
    private func closeScreens(ofBlock blockID: UUID, days dayIDs: Set<UUID>) {
        router.closePlanPages(ofBlock: blockID)
        for dayID in dayIDs { router.closeScreens(ofDay: dayID) }
    }

    /// Issue #919: before a weekly sheet fills its days, their screens close, so none reads the
    /// empty set rows the import removes.
    private func closeScreens(ofDays dayIDs: Set<UUID>) {
        for dayID in dayIDs { router.closeScreens(ofDay: dayID) }
    }

    /// After the import sheet is gone: open the imported block, and offer the next plan file
    /// waiting in the folder (never over a running training session).
    private func importSheetDismissed() {
        router.importEnded()
        openImportedBlockIfNeeded()
        if router.workoutRoute == nil { claudeExchange.offerNextPlanIfWaiting() }
    }

    /// Issue #1114: not away from a started session; the block is in the Plan tab then.
    private func openImportedBlockIfNeeded() {
        guard let importedBlock else { return }
        self.importedBlock = nil
        guard !router.staysOnSession else { return }
        router.openPlanningBlock(importedBlock.blockID, coachedAthleteID: importedBlock.coachedAthleteID)
    }

    /// What the app does around the stopwatch slot when the pushed session screen changes and
    /// at launch (`SessionCoordinator`), over this view's own `@AppStorage` properties.
    private var sessions: SessionCoordinator {
        SessionCoordinator(
            slots: BoundSessionSlots(workout: $workoutStateRaw, ride: $rideStateRaw),
            recordings: sensors, context: modelContext
        )
    }
}
