import Foundation
import SwiftData
@testable import CapybaraTraining

/// The app around one training week, without its views: the store, the shared stopwatch slot,
/// the ride state beside it, the staged-draft store, the ride recording files and the one pushed
/// session screen with its `@State`. `SessionWalkTests` plays every short sequence of actions
/// through it and checks the rules of `SessionWalkRunner` after each step.
///
/// The session logic itself is the package's (`SessionLogStore`, `WorkoutStopwatchSlot`,
/// `RideDayActions`, the normalizers …), and so is what the app adds around it — which of those
/// calls an action makes, in which order, and what it writes to the slot (`SessionCoordinator`,
/// `StrengthSessionFlow`, `RideRecordingFlow`, issue #676). The world calls the functions the
/// screens, the route, the launch and the sensor hub call, each of its own named after the app
/// code that makes the same call. What is the world's own is what the app gets from SwiftUI and
/// the devices: which screen is up, what a screen keeps in its `@State`, and when a tick comes.
///
/// Two of the app's steps the walk can't reach, so only `SessionCoordinatorLaunchTests` pins
/// them: the hub moving the stopwatch after a jump of the wall clock, and a launch whose healing
/// runs only after the rider pedalled a picked-up ride on (iOS launched the app in the
/// background; here the healing always follows the pick-up at once).
///
/// Time is the world's own (`now`): nothing here waits. The package stamps a logged set with the
/// real clock, so the world re-stamps it with `now` right after.
final class SessionWalkWorld {

    enum DayKey: String, CaseIterable, Hashable, Sendable {
        case strengthA = "A"
        case strengthB = "B"
        case ride = "R"
        case ride2 = "R2"

        var isRide: Bool { self == .ride || self == .ride2 }
    }

    /// The pushed session screen (`AppRouter.workoutRoute`): at most one.
    enum Screen: Equatable {
        case strength(DayKey)
        case ride(DayKey)
    }

    static let epoch = Date(timeIntervalSince1970: 1_800_000_000)
    /// Two ride segments of five and ten minutes.
    static let ridePlan = [300, 600]

    let container: ModelContainer
    private(set) var context: ModelContext
    let defaults: UserDefaults
    private(set) var dayIDs: [DayKey: UUID] = [:]
    private var dayCache: [DayKey: TrainingDay] = [:]
    private var metrics: [Exercise] = []

    // MARK: What lives outside the store

    /// The stopwatch slot and the ride state: what `@AppStorage` holds in the app. They outlive
    /// a relaunch, like the user defaults.
    let slots = WalkSlots()
    /// The ride recordings, as the sensor hub keeps them.
    let recordings = WalkRecordings()

    /// `@AppStorage(ActiveWorkoutState.storageKey)`.
    var slotRaw: String {
        get { slots.workoutRaw }
        set { slots.workoutRaw = newValue }
    }

    /// `@AppStorage(ActiveRideState.storageKey)`.
    var rideRaw: String {
        get { slots.rideRaw }
        set { slots.rideRaw = newValue }
    }

    /// The days with a recording file (`RideRecordingStore`). Devices count as paired here, so
    /// every stretch of riding leaves one.
    var recordingFiles: Set<UUID> {
        get { recordings.files }
        set { recordings.files = newValue }
    }

    /// `SensorHub.pickUp`: a ride picked up at launch, before any screen exists.
    var pickUp: (dayID: UUID, phase: RidePickUp.Phase)?

    // MARK: The pushed screen and its @State

    private(set) var screen: Screen?
    /// `TrainingSessionScreen.store`: lives and dies with the screen.
    private(set) var store: SessionLogStore?
    private var draftRestored = false
    private var lastSeenDraft: TrainingSessionModel.Draft?

    private(set) var now = SessionWalkWorld.epoch

    init(container: ModelContainer, defaults: UserDefaults, days keys: [DayKey]) {
        self.container = container
        self.defaults = defaults
        context = ModelContext(container)
        // Nothing saves behind the session code's back: what a kill keeps is what was saved.
        context.autosaveEnabled = false
        defaults.removeObject(forKey: SessionDraftStore.storageKey)
        wipe()
        seed(keys)
        reload()
    }

    // MARK: - Reading

    var slot: ActiveWorkoutState? { ActiveWorkoutState.decode(slotRaw) }
    var rideState: ActiveRideState? { ActiveRideState.decode(rideRaw) }
    var drafts: SessionDraftStore { SessionDraftStore(defaults: defaults) }
    var liveDays: [TrainingDay] { Array(dayCache.values) }
    var keys: [DayKey] { DayKey.allCases.filter { dayIDs[$0] != nil } }

    func day(_ key: DayKey) -> TrainingDay? { dayCache[key] }
    func key(of dayID: UUID) -> DayKey? { dayIDs.first { $0.value == dayID }?.key }
    func day(id: UUID) -> TrainingDay? { key(of: id).flatMap { dayCache[$0] } }

    var ctx: SessionContext {
        SessionContext(context: context, allMetrics: metrics, snapshots: [], increment: 2.5)
    }

    /// The coordinator the app's screens build, over the world's slots, recordings and drafts.
    var flow: SessionCoordinator {
        SessionCoordinator(slots: slots, recordings: recordings, drafts: drafts, context: context)
    }

    /// What the sensor hub writes to the slots (`SensorHub.flow`).
    var recording: RideRecordingFlow { RideRecordingFlow(slots: slots) }

    /// `SensorHub.ridingPickedUpDayID`.
    private var ridingPickedUpDayID: UUID? {
        guard let pick = pickUp, pick.phase == .riding else { return nil }
        return pick.dayID
    }

    /// `TrainingSessionScreen.flow`: the strength session of `day` on the open screen's store.
    func strengthFlow(_ day: TrainingDay) -> StrengthSessionFlow {
        flow.strength(day, store: store ?? SessionLogStore(), in: ctx, isReadOnly: isReadOnly(day))
    }

    func owns(_ day: TrainingDay) -> Bool {
        WorkoutStopwatchSlot.owns(storedDayID: slot?.dayId, forDayID: day.id)
    }

    /// `TrainingSessionScreen.isReadOnly` for a session opened live.
    func isReadOnly(_ day: TrainingDay) -> Bool { day.status == .completed }

    /// `TrainingSessionScreen.activeState`.
    func activeState(for day: TrainingDay) -> ActiveWorkoutState? {
        guard let state = slot, state.dayId == day.id else { return nil }
        return state
    }

    /// `RideDayScreen.isUnderWay`.
    func isUnderWay(_ day: TrainingDay) -> Bool { day.status == .planned && owns(day) }

    /// `RideDayScreen.liveElapsed`.
    func liveElapsed(_ day: TrainingDay) -> TimeInterval {
        guard let state = slot, state.dayId == day.id else { return 0 }
        return state.elapsed(at: now)
    }

    /// The time a day stands for right now: its running or paused stopwatch, else what is stored
    /// on the day.
    func credited(_ day: TrainingDay) -> TimeInterval {
        if let state = activeState(for: day) { return state.elapsed(at: now) }
        return day.durationSeconds ?? 0
    }

    // MARK: - Store set-up

    private func wipe() {
        deleteAll(LoggedSet.self)
        deleteAll(PlannedExercise.self)
        deleteAll(TrainingDay.self)
        deleteAll(TrainingCycle.self)
        deleteAll(TrainingBlock.self)
        deleteAll(StrengthSnapshot.self)
        deleteAll(Exercise.self)
        deleteAll(AthleteProfile.self)
        context.saveChanges()
    }

    private func deleteAll<Model: PersistentModel>(_ type: Model.Type) {
        for model in (try? context.fetch(FetchDescriptor<Model>())) ?? [] {
            context.delete(model)
        }
    }

    private func seed(_ keys: [DayKey]) {
        let profile = AthleteProfile()
        profile.name = "Walker"
        context.insert(profile)
        let press = Exercise()
        press.name = "Press"
        press.profile = profile
        context.insert(press)
        let curl = Exercise()
        curl.name = "Curl"
        curl.profile = profile
        context.insert(curl)
        let block = TrainingBlock()
        block.profile = profile
        context.insert(block)
        let cycle = TrainingCycle()
        cycle.block = block
        context.insert(cycle)

        for (order, key) in keys.enumerated() {
            let day = TrainingDay()
            day.cycle = cycle
            day.date = Self.epoch
            day.sortOrder = order
            context.insert(day)
            dayIDs[key] = day.id
            switch key {
            case .strengthA:
                addExercise(press, sets: 2, weight: 60, order: 0, to: day)
                addExercise(curl, sets: 1, weight: 20, order: 1, to: day)
            case .strengthB:
                addExercise(curl, sets: 2, weight: 22.5, order: 0, to: day)
            case .ride, .ride2:
                day.sessionType = .cycling
                day.rideName = key.rawValue
                day.rideSegments = [
                    RideSegment(name: "Warm-up", seconds: Self.ridePlan[0], mode: .free),
                    RideSegment(name: "Work", seconds: Self.ridePlan[1], mode: .erg, ergWatts: 200)
                ]
            }
        }
        context.saveChanges()
    }

    private func addExercise(_ exercise: Exercise, sets: Int, weight: Double, order: Int, to day: TrainingDay) {
        let planned = PlannedExercise()
        planned.exercise = exercise
        planned.plannedSets = sets
        planned.plannedReps = 5
        planned.targetRPE = 8
        planned.plannedWeightManual = weight
        planned.sortOrder = order
        planned.day = day
        context.insert(planned)
    }

    private func reload() {
        let days = (try? context.fetch(FetchDescriptor<TrainingDay>())) ?? []
        dayCache = [:]
        for (key, id) in dayIDs {
            if let day = days.first(where: { $0.id == id }) { dayCache[key] = day }
        }
        metrics = (try? context.fetch(FetchDescriptor<Exercise>())) ?? []
    }

    // MARK: - Time

    /// Every action takes a second, so no two logged sets share a stamp.
    func endAction() {
        tickStrengthScreen()
        syncDraft()
        now = now.addingTimeInterval(1)
    }

    /// Time goes by with the app as it is: an open strength screen ticks its idle cap, a running
    /// ride records, a picked-up ride waits for the rider.
    func pass(_ seconds: TimeInterval) {
        let riding = runningRideWithHub()
        now = now.addingTimeInterval(seconds)
        followPickedUpRide(isPedalling: false)
        if let riding { rideTicked(riding) }
    }

    /// The ride the hub records right now: its stopwatch runs, and a ride screen or the launch's
    /// pick-up holds the devices.
    private func runningRideWithHub() -> UUID? {
        guard let state = slot, state.isRunning, let key = key(of: state.dayId), key.isRide else { return nil }
        let heldByScreen = screen == .ride(key)
        let heldByPickUp = pickUp?.dayID == state.dayId
        return heldByScreen || heldByPickUp ? state.dayId : nil
    }

    /// The ticks of `SensorHub.recordTick` and `RideSessionView` over the time that just passed,
    /// as one: the recording grows, the crash anchor follows the last moment the ride ran (the
    /// screen's heartbeat, `RideSessionView.markSeenRunning`, or without a screen the hub's,
    /// `SensorHub.saveRecording`), and the plan's end pauses the ride where it ran out
    /// (`SensorHub.pauseAtPlanEnd`).
    private func rideTicked(_ dayID: UUID) {
        guard let state = slot, state.dayId == dayID, state.isRunning, let day = day(id: dayID) else { return }
        recordingFiles.insert(dayID)
        let ended = RidePlanEnd.paused(
            state, planned: day.effectiveRideSegments.map(\.seconds),
            skips: ActiveRideState.skips(in: rideRaw, forDayID: dayID), at: now
        )
        let lastRan = ended?.pauses.last?.start ?? now
        if key(of: dayID).map({ screen == .ride($0) }) == true {
            flow.markRideSeenRunning(dayID: dayID, now: lastRan)
        } else {
            recording.markSeenRunning(dayID: dayID, now: lastRan)
        }
        if let ended { recording.store(ended, replacing: state) }
    }

    /// The header's tick, every second (`SessionHeaderView.onTick`).
    private func tickStrengthScreen() {
        guard case .strength(let key) = screen, let day = day(key) else { return }
        strengthFlow(day).tick(now: now)
    }

    /// `.onChange(of: store.model.draft) { saveDraft($0) }`.
    private func syncDraft() {
        guard case .strength(let key) = screen, let store, let day = day(key) else { return }
        let draft = store.model.draft
        guard draft != lastSeenDraft else { return }
        lastSeenDraft = draft
        // `TrainingSessionScreen.saveDraft`.
        guard draftRestored else { return }
        strengthFlow(day).saveDraft(draft, now: now)
    }

    // MARK: - Route (RootTabView)

    /// Opens a day's session screen from Today, the Plan tab or the peek bar (never from
    /// History, so the route isn't read-only): `RootTabView`'s `.onChange(of: workoutRoute)`.
    func open(_ key: DayKey) {
        guard screen == nil, let day = day(key) else { return }
        if key.isRide {
            screen = .ride(key)
            flow.screenOpened(dayID: day.id, isReadOnly: false, now: now)
            // `SensorHub.hold`: a ride screen takes the launch's pick-up over; the picked-up
            // ride of another day pauses. (The world lets every ride screen hold the devices;
            // in the app the plain page of a ride that isn't ready to start doesn't.)
            if let pick = pickUp, pick.dayID != day.id { recording.pausePickedUp(dayID: pick.dayID, now: now) }
            pickUp = nil
        } else {
            screen = .strength(key)
            flow.screenOpened(dayID: day.id, isReadOnly: false, now: now)
            let store = SessionLogStore()
            self.store = store
            draftRestored = false
            lastSeenDraft = store.model.draft
            // `.task`: `materializeAllSets`, then `restoreDraftIfNeeded`.
            if !isReadOnly(day) { store.materializeSets(for: day, in: ctx) }
            strengthFlow(day).restoreDraft()
            draftRestored = true
        }
    }

    /// Back: the screen pops, its `@State` goes, the route's pop pauses the stopwatch.
    func leave() {
        guard let screen else { return }
        syncDraft()
        self.screen = nil
        store = nil
        // A ride left before its start has written nothing: the ready screen keeps its choices
        // to itself until the start (issue #677).
        switch screen {
        case .strength(let key), .ride(let key):
            if let id = dayIDs[key] { flow.screenClosed(dayID: id, isReadOnly: false, now: now) }
        }
    }

    // MARK: - Launch

    /// The app is ended (by iOS, a crash or a force quit) and launched again: views and unsaved
    /// changes are gone, the launch heals what the last run left behind.
    func relaunch() {
        screen = nil
        store = nil
        pickUp = nil
        context = ModelContext(container)
        context.autosaveEnabled = false
        reload()

        // `CapybaraIOSApp.resumeRideIfNeeded` → `SensorHub.resumeRideAtLaunch`.
        if let day = flow.rideToPickUpAtLaunch(), let picked = recording.pickUpAtLaunch(dayID: day.id, now: now) {
            pickUp = (day.id, picked.phase)
        }
        // `RootTabView`'s `.task`.
        flow.healOrphanedStopwatch(pickedUpRide: ridingPickedUpDayID, now: now)
        // `TodayScreen`: a slot whose day is gone heals itself.
        flow.releaseStaleSession(liveDayIDs: Set(liveDays.map(\.id)))
    }

    /// `SensorHub.followPickedUpRide`.
    func followPickedUpRide(isPedalling: Bool) {
        guard let pick = pickUp else { return }
        switch recording.followPickedUp(dayID: pick.dayID, phase: pick.phase, isPedalling: isPedalling, now: now) {
        case .wait:
            return
        case .resume, .follow:
            pickUp = (pick.dayID, .riding)
        case .end:
            pickUp = nil
        }
    }

    // MARK: - Strength session (TrainingSessionScreen)

    /// `TrainingSessionScreen.offersStart`.
    func offersStart(_ day: TrainingDay) -> Bool {
        strengthFlow(day).offersStart(now: now)
    }

    /// Start, or the take-over's confirmation (`TrainingSessionScreen.armStopwatch`); a
    /// take-over counts as confirmed.
    func armStopwatch(_ day: TrainingDay) {
        guard store != nil else { return }
        strengthFlow(day).arm(now: now)
    }

    /// `TrainingSessionScreen.toggleCompleted`, without the hold, the rest timer and the record
    /// prompt (none of them touches the slot or the store).
    func toggleCompleted(_ set: LoggedSet, exercise: PlannedExercise, day: TrainingDay) {
        guard store != nil else { return }
        let completing = !TrainingSessionModel.isCompleted(set)
        let outcome = strengthFlow(day).toggleCompleted(set, exercise: exercise, now: now)
        // The package stamps a logged set with the real clock; the world's time is its own.
        if completing, set.completedAt != nil {
            set.completedAt = now
            context.saveChanges()
        }
        if outcome.shouldAutoFinishDay { completeDay(day) }
    }

    /// `TrainingSessionScreen.skipExercise`.
    func skipExercise(_ exercise: PlannedExercise, day: TrainingDay) {
        guard let store else { return }
        let outcome = store.skipExercise(exercise, day: day, in: ctx)
        if outcome.shouldAutoFinishDay { completeDay(day) }
    }

    /// Finish and the auto-finish (`TrainingSessionScreen.completeDay`).
    func completeDay(_ day: TrainingDay) {
        guard store != nil else { return }
        strengthFlow(day).finish(now: now)
    }

    /// The session's Skip: marks the day missed and pops the screen.
    func skipDay(_ day: TrainingDay) {
        guard store != nil else { return }
        strengthFlow(day).skip()
        leave()
    }

    /// "Reopen" on a finished day.
    func reopenDay(_ day: TrainingDay) {
        guard store != nil else { return }
        strengthFlow(day).reopen(now: now)
    }

    /// `TrainingSessionScreen.canResetStart`.
    func canResetStart(_ day: TrainingDay) -> Bool {
        strengthFlow(day).canResetStart
    }

    /// `TrainingSessionScreen.resetStart`: the screen closes, then a fresh store lays the rows
    /// out again (the app does that 600 ms later, behind `SessionResetGate`).
    func resetStart(_ day: TrainingDay) {
        strengthFlow(day).releaseForReset()
        leave()
        flow.layOutAfterReset(dayID: day.id, in: ctx)
    }

    // MARK: - Today and the day's delete

    /// `TodayScreen.skip` on a missed day.
    func skipFromToday(_ day: TrainingDay) {
        guard day.status == .planned else { return }
        if day.isCycling {
            flow.skipRide(day)
            return
        }
        flow.strength(day, store: SessionLogStore(), in: ctx, isReadOnly: false).skip()
    }

    /// `SessionRemoval.delete`: closes the day's screens, deletes it, releases what it held.
    func deleteDay(_ key: DayKey) {
        guard let day = day(key) else { return }
        if screen == .strength(key) || screen == .ride(key) { leave() }
        let dayID = day.id
        guard TrainingDayRemoval.delete(day, context: context) else { return }
        dayCache[key] = nil
        release(dayID)
    }

    /// `SessionRemoval.release`.
    func release(_ dayID: UUID) {
        flow.release(dayID: dayID)
    }
}

// MARK: - Ride (RideDayScreen, RideSessionView)

extension SessionWalkWorld {

    /// "Start ride"; a take-over counts as confirmed.
    func startRide(_ day: TrainingDay) {
        if !flow.startRide(day, freeRide: nil, profile: nil, now: now) {
            flow.takeOverAndStartRide(day, freeRide: nil, profile: nil, now: now)
        }
    }

    /// Pause and Resume on the ride screen.
    func togglePause(_ day: TrainingDay) {
        flow.toggleRidePause(dayID: day.id, now: now)
    }

    /// "Skip interval"; skipping the last segment ends the plan, which the screen then pauses at
    /// (`RideSessionView.pauseAtPlanEnd`).
    func skipSegment(_ day: TrainingDay) {
        guard flow.skipRideInterval(dayID: day.id, now: now) != nil else { return }
        flow.pauseRideAtPlanEnd(dayID: day.id, planned: day.effectiveRideSegments.map(\.seconds), now: now)
    }

    /// The ride's end (`RideSessionView.end`), then the summary: saved, or cancelled
    /// (`RideDayScreen.summaryDismissed`, which lets a ride that still ran run on).
    func endRide(_ day: TrainingDay, save: Bool) {
        guard activeState(for: day) != nil else { return }
        let wasRunning = flow.pauseRideForEnd(dayID: day.id, now: now)
        // `SensorHub.saveRecording`.
        if wasRunning { recordingFiles.insert(day.id) }
        if save {
            finishRide(day, isLive: true, entry: RideDayActions.Entry(durationSeconds: liveElapsed(day)))
        } else if wasRunning {
            flow.resumeRideAfterCancelledEnd(dayID: day.id, now: now)
        }
    }

    /// The summary's Save (`RideDayScreen.finish`).
    func finishRide(_ day: TrainingDay, isLive: Bool, entry: RideDayActions.Entry) {
        _ = flow.finishRide(day, isLive: isLive, entry: entry, profile: nil, now: now)
    }

    /// "Discard ride": the started ride is thrown away and the screen pops.
    func discardRide(_ day: TrainingDay) {
        flow.discardRide(day)
        leave()
    }

    /// The ride page's status menu, "Skip ride".
    func menuSkipRide(_ day: TrainingDay) {
        flow.skipRide(day)
    }

    /// The ride page's status menu, "Log ride": the summary, saved with what it proposes.
    func menuLogRide(_ day: TrainingDay) {
        let duration = day.rideResult?.durationSeconds ?? TimeInterval(day.plannedRideSeconds)
        finishRide(day, isLive: false, entry: RideDayActions.Entry(durationSeconds: duration))
    }

    /// The ride page's status menu, "Reopen ride".
    func menuReopenRide(_ day: TrainingDay) {
        RideDayActions.reopen(day, context: context)
    }
}

// MARK: - What the app keeps outside the store

/// The session slots in memory.
final class WalkSlots: SessionSlots {
    var workoutRaw = ""
    var rideRaw = ""
}

/// The ride recordings as the days that have a file; the samples themselves play no part in the
/// rules.
final class WalkRecordings: RideRecordings {
    var files: Set<UUID> = []

    func recording(for dayID: UUID) -> RideSamples { RideSamples() }
    func startFreshRecording(dayID: UUID) { files.remove(dayID) }
    func clearRecording(dayID: UUID) { files.remove(dayID) }
}
