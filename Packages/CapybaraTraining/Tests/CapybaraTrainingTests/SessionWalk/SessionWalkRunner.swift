import Foundation
import SwiftData
@testable import CapybaraTraining

/// Plays actions into a `SessionWalkWorld` and, after each one, checks the rules that must hold
/// whatever the athlete does. Beside the world it keeps a ledger of what the athlete did on
/// purpose — which sets they logged with which values, which they reopened or deleted — and the
/// rules compare the app's state with that ledger.
///
/// The rules, by the name a finding carries:
/// - `logged-set-kept`: every set the athlete logged is in the store (as a fresh context reads
///   it, so only what was saved counts) with the values it was logged with, exactly once, until
///   they delete it, reopen it or reset the session.
/// - `no-phantom-set`: no set counts as logged that the athlete didn't log.
/// - `reopened-set-kept`: a reopened set keeps its values staged, on the screen or, without it,
///   in the stored draft, until it is logged again or the day ends.
/// - `others-time-kept`: an action on one day never takes time from another day. One exception
///   is decided: a ride taking over from another ride discards it (review R-11).
/// - `own-time-kept`: a day's time only shrinks where that is the point (reset, skip, discard,
///   the idle cap, a kill, a ride resumed past its plan's end).
/// - `kill-keeps-time`: ending the app costs at most the time since the day's last sign of life
///   (its last logged set, a ride's heartbeat), and never adds any.
/// - `slot-not-stranded`: the stopwatch, the ride state and a recording file only ever belong to
///   a day that exists and is still planned, so nothing blocks the next session.
/// - `stopwatch-sane`: the stored stopwatch is well-formed (no more time than has passed, pause
///   spans in order, a running one has no open pause).
/// - `running-needs-screen`: a stopwatch only runs while its session screen is open, or while a
///   ride picked up at launch is being ridden.
/// - `finished-has-duration`: a finished strength day whose stopwatch ever ran has a duration.
/// - `ride-result-sane`: a ridden day's result, duration, segment times and pauses agree.
final class SessionWalkRunner {
    typealias DayKey = SessionWalkWorld.DayKey

    let world: SessionWalkWorld
    private(set) var path: [SessionWalkAction] = []

    // MARK: Ledger

    private struct Logged: Equatable {
        var day: DayKey
        var exerciseID: UUID
        var weight: Double
        var reps: Int
        var rpe: Double?
    }

    private enum Deleted {
        case open
        case logged(Date, Logged)
    }

    private struct Staged {
        var day: DayKey
        var weight: Double?
        var reps: Int
        var rpe: Double
    }

    /// The logged sets by their stamp (every action takes a second, so stamps are unique).
    private var logged: [Date: Logged] = [:]
    /// What the athlete deleted, per exercise, newest last: what "Undo" brings back.
    private var deleted: [UUID: [Deleted]] = [:]
    /// The reopened sets by row id, with the values they were logged with.
    private var staged: [UUID: Staged] = [:]
    /// The strength days whose stopwatch ran since they were last reset or skipped.
    private var everArmed: Set<DayKey> = []

    init(world: SessionWalkWorld) {
        self.world = world
    }

    // MARK: - Playing

    /// Plays `action` and returns the rules it broke, each as "rule: what happened".
    @discardableResult
    func perform(_ action: SessionWalkAction, checking: Bool = true) -> [String] {
        let before = Snapshot(world)
        var problems: [String] = []
        apply(action, problems: &problems)
        world.endAction()
        path.append(action)
        noteArmed(after: action, before: before)
        guard checking else { return problems }
        return problems + check(action, before: before)
    }

    private func apply(_ action: SessionWalkAction, problems: inout [String]) {
        switch action {
        case .open(let key):
            world.open(key)
        case .leave:
            world.leave()
        case .wait(let seconds):
            world.pass(seconds)
        case .kill:
            world.relaunch()
        case .pedal:
            world.followPickedUpRide(isPedalling: true)
        case .todaySkip(let key):
            if let day = world.day(key) { world.skipFromToday(day) }
            dropStaged(key)
        case .deleteDay(let key):
            world.deleteDay(key)
            logged = logged.filter { $0.value.day != key }
            dropStaged(key)
        case .menuSkipRide(let key):
            if let day = world.day(key) { world.menuSkipRide(day) }
        case .menuLogRide(let key):
            if let day = world.day(key) { world.menuLogRide(day) }
        case .menuReopenRide(let key):
            if let day = world.day(key) { world.menuReopenRide(day) }
        case .startRide, .togglePause, .skipSegment, .endAndSave, .endAndCancel, .discardRide:
            applyRide(action)
        default:
            applyStrength(action, problems: &problems)
        }
    }

    private func applyRide(_ action: SessionWalkAction) {
        guard case .ride(let key) = world.screen, let day = world.day(key) else { return }
        switch action {
        case .startRide: world.startRide(day)
        case .togglePause: world.togglePause(day)
        case .skipSegment: world.skipSegment(day)
        case .endAndSave: world.endRide(day, save: true)
        case .endAndCancel: world.endRide(day, save: false)
        case .discardRide: world.discardRide(day)
        default: break
        }
    }

    private func applyStrength(_ action: SessionWalkAction, problems: inout [String]) {
        guard case .strength(let key) = world.screen, let day = world.day(key), let store = world.store else { return }
        switch action {
        case .start:
            world.armStopwatch(day)
        case .logNext:
            if let target = world.openSet(day) { log(target, day: day, key: key, store: store, problems: &problems) }
        case .logLast:
            if let target = world.openSet(day, fromEnd: true) {
                log(target, day: day, key: key, store: store, problems: &problems)
            }
        case .reopenSet:
            reopenSet(day: day, key: key)
        case .editSet:
            guard let target = world.latestLoggedSet(day), let stamp = target.set.completedAt else { return }
            let rpe: Double = target.set.rpe == 9 ? 7 : 9
            store.model.beginEditing(target.set, exercise: target.exercise)
            store.model.setRPE(rpe, set: target.set, exercise: target.exercise, suggestion: nil)
            store.amend(target.set, exercise: target.exercise, day: day, in: world.ctx)
            logged[stamp]?.rpe = rpe
        case .deleteSet:
            deleteSet(day: day, store: store)
        case .undoDelete:
            guard let exercise = day.sortedExercises.first(where: { store.model.hasDeleted(exerciseID: $0.id) })
            else { return }
            store.undoDeleteSet(for: exercise, in: world.ctx)
            var stack = deleted[exercise.id] ?? []
            let top = stack.popLast()
            deleted[exercise.id] = stack
            if let top, case .logged(let stamp, let entry) = top { logged[stamp] = entry }
        case .addSet:
            if let exercise = day.sortedExercises.first { store.addSet(to: exercise, day: day, in: world.ctx) }
        case .skipExercise:
            guard let exercise = day.sortedExercises.first(where: { !TrainingSessionModel.isExerciseResolved($0) })
            else { return }
            world.skipExercise(exercise, day: day)
            // Skipping the last open exercise finishes the day, and the day's staged values go.
            if day.status == .completed { dropStaged(key) }
        case .unskipExercise:
            if let exercise = day.sortedExercises.first(where: { $0.status == .skipped }) {
                store.unskipExercise(exercise, in: world.ctx)
            }
        case .finish:
            world.completeDay(day)
            dropStaged(key)
        case .skipDay:
            world.skipDay(day)
            dropStaged(key)
        case .reopenDay:
            world.reopenDay(day)
        case .resetStart:
            world.resetStart(day)
            logged = logged.filter { $0.value.day != key }
            dropStaged(key)
        default:
            break
        }
    }

    private func log(
        _ target: (set: LoggedSet, exercise: PlannedExercise), day: TrainingDay, key: DayKey,
        store: SessionLogStore, problems: inout [String]
    ) {
        // What the log sheet shows and "Save set" therefore has to store.
        let values = store.effectiveValues(for: target.set, exercise: target.exercise, day: day, in: world.ctx)
        staged[target.set.id] = nil
        world.toggleCompleted(target.set, exercise: target.exercise, day: day)
        guard let stamp = target.set.completedAt else {
            problems.append("logged-set-kept: \"Save set\" left the set of day \(key.rawValue) open")
            return
        }
        logged[stamp] = Logged(
            day: key, exerciseID: target.exercise.id, weight: values.weight ?? 0, reps: values.reps, rpe: values.rpe
        )
    }

    private func reopenSet(day: TrainingDay, key: DayKey) {
        guard let target = world.latestLoggedSet(day), let stamp = target.set.completedAt else { return }
        let entry = logged.removeValue(forKey: stamp)
        world.toggleCompleted(target.set, exercise: target.exercise, day: day)
        guard let entry else { return }
        staged[target.set.id] = Staged(
            day: key, weight: entry.weight > 0 ? entry.weight : nil, reps: entry.reps,
            rpe: entry.rpe ?? target.exercise.plan(forSet: target.set.setIndex).rpe
        )
    }

    private func deleteSet(day: TrainingDay, store: SessionLogStore) {
        guard let target = world.latestLoggedSet(day) ?? world.openSet(day) else { return }
        if let stamp = target.set.completedAt, let entry = logged.removeValue(forKey: stamp) {
            deleted[target.exercise.id, default: []].append(.logged(stamp, entry))
        } else {
            deleted[target.exercise.id, default: []].append(.open)
        }
        staged[target.set.id] = nil
        store.deleteSet(target.set, exercise: target.exercise, in: world.ctx)
    }

    private func dropStaged(_ key: DayKey) {
        staged = staged.filter { $0.value.day != key }
    }

    private func noteArmed(after action: SessionWalkAction, before: Snapshot) {
        switch action {
        case .resetStart, .skipDay:
            if let key = before.screenKey { everArmed.remove(key) }
        case .todaySkip(let key), .deleteDay(let key):
            everArmed.remove(key)
        default:
            break
        }
        if let owner = world.slot.flatMap({ world.key(of: $0.dayId) }), !owner.isRide { everArmed.insert(owner) }
    }

    // MARK: - Rules

    /// What the rules compare the state after an action with.
    private struct Snapshot {
        let now: Date
        let slot: ActiveWorkoutState?
        let owner: DayKey?
        let screenKey: DayKey?
        var credited: [DayKey: TimeInterval] = [:]
        /// The slot owner's last sign of life: its last logged set, else a ride's heartbeat.
        let lastSign: Date?

        init(_ world: SessionWalkWorld) {
            now = world.now
            slot = world.slot
            owner = world.slot.flatMap { world.key(of: $0.dayId) }
            switch world.screen {
            case .strength(let key), .ride(let key): screenKey = key
            case nil: screenKey = nil
            }
            for key in world.keys {
                if let day = world.day(key) { credited[key] = world.credited(day) }
            }
            if let state = world.slot {
                lastSign = world.day(id: state.dayId)?.latestCompletedAt
                    ?? ActiveRideState.lastSeenRunning(in: world.rideRaw, forDayID: state.dayId)
            } else {
                lastSign = nil
            }
        }

        /// The day an action is about; time passing and a kill are about the stopwatch's owner.
        func actor(of action: SessionWalkAction) -> DayKey? {
            switch action {
            case .open(let key), .menuSkipRide(let key), .menuLogRide(let key), .menuReopenRide(let key),
                 .todaySkip(let key), .deleteDay(let key):
                key
            case .wait, .kill, .pedal:
                owner
            default:
                screenKey
            }
        }
    }

    private func check(_ action: SessionWalkAction, before: Snapshot) -> [String] {
        var problems: [String] = []
        checkLoggedSets(&problems)
        checkStagedValues(&problems)
        checkTime(action, before: before, problems: &problems)
        checkHoldings(&problems)
        checkStopwatchShape(&problems)
        checkDays(&problems)
        return problems
    }

    private func checkLoggedSets(_ problems: inout [String]) {
        // A fresh context reads what was saved, as a relaunch would.
        let saved = ModelContext(world.container)
        var byStamp: [Date: [LoggedSet]] = [:]
        for set in (try? saved.fetch(FetchDescriptor<LoggedSet>())) ?? [] {
            if let stamp = set.completedAt { byStamp[stamp, default: []].append(set) }
        }
        for (stamp, entry) in logged {
            let matches = byStamp[stamp] ?? []
            guard let set = matches.first, matches.count == 1 else {
                let what = matches.isEmpty ? "is gone" : "is there \(matches.count) times"
                problems.append("logged-set-kept: a logged set of day \(entry.day.rawValue) \(what)")
                continue
            }
            if set.exercise?.id != entry.exerciseID {
                problems.append("logged-set-kept: a logged set of day \(entry.day.rawValue) moved to another exercise")
            }
            if set.weight != entry.weight || set.reps != entry.reps || set.rpe != entry.rpe {
                problems.append(
                    "logged-set-kept: a logged set of day \(entry.day.rawValue) reads "
                        + "\(set.weight) kg × \(set.reps) @ \(set.rpe.map { "\($0)" } ?? "-"), logged was "
                        + "\(entry.weight) kg × \(entry.reps) @ \(entry.rpe.map { "\($0)" } ?? "-")"
                )
            }
        }
        if byStamp.keys.contains(where: { logged[$0] == nil }) {
            problems.append("no-phantom-set: a set counts as logged that the athlete didn't log")
        }
    }

    private func checkStagedValues(_ problems: inout [String]) {
        for (id, expected) in staged {
            guard let day = world.day(expected.day), day.status != .completed else { continue }
            let onScreen = world.screen == .strength(expected.day)
            let pending = onScreen ? world.store?.model.pending[id] : world.drafts.load(dayID: day.id)?.pending[id]
            if pending?.weight != expected.weight || pending?.reps != expected.reps || pending?.rpe != expected.rpe {
                let place = onScreen ? "on the screen" : "in the stored draft"
                problems.append(
                    "reopened-set-kept: a reopened set of day \(expected.day.rawValue) lost its values \(place)"
                )
            }
        }
    }

    private func checkTime(_ action: SessionWalkAction, before: Snapshot, problems: inout [String]) {
        let actor = before.actor(of: action)
        for key in world.keys {
            guard let day = world.day(key), let was = before.credited[key] else { continue }
            let credited = world.credited(day)
            guard credited < was - 0.5 else { continue }
            let lost = Int((was - credited).rounded())
            if key != actor {
                // Decided (review R-11): a ride that takes over from another ride discards it,
                // once it ran under a minute; a longer one is saved as ridden (issue #1058).
                if key.isRide, action == .startRide, was < RideDayActions.displacedRideKeptFrom { continue }
                problems.append(
                    "others-time-kept: \"\(action)\" on \(actor?.rawValue ?? "nothing") took \(lost) s from day \(key.rawValue)"
                )
            } else if stoppedWherePlanEnded(day, before: before) {
                continue
            } else if !Self.mayCostOwnTime(action, isRide: key.isRide) {
                problems.append("own-time-kept: \"\(action)\" took \(lost) s from its own day \(key.rawValue)")
            }
        }
        guard action == .kill, let owner = before.owner, let state = before.slot, let day = world.day(owner),
              let was = before.credited[owner] else { return }
        let credited = world.credited(day)
        var floor = was
        if let running = state.runningSince {
            let sign = min(max(before.lastSign ?? running, running), before.now)
            floor = state.accumulated + sign.timeIntervalSince(running)
        }
        if credited < floor - 0.5 {
            problems.append(
                "kill-keeps-time: day \(owner.rawValue) had \(Int(floor)) s at its last sign of life, "
                    + "after the relaunch \(Int(credited)) s"
            )
        }
        if credited > was + 0.5 {
            problems.append("kill-keeps-time: the relaunch added time to day \(owner.rawValue)")
        }
    }

    /// Decided (review R-7): a ride resumed after its plan had ended stops again where it was
    /// resumed, so what it ran since doesn't count.
    private func stoppedWherePlanEnded(_ day: TrainingDay, before: Snapshot) -> Bool {
        guard day.isCycling, let was = before.slot, was.dayId == day.id, was.isRunning,
              let state = world.slot, state.dayId == day.id, !state.isRunning,
              abs(state.accumulated - was.accumulated) < 0.5 else { return false }
        return RideTimeline.position(
            planned: day.effectiveRideSegments.map(\.seconds),
            skips: ActiveRideState.skips(in: world.rideRaw, forDayID: day.id), at: was.accumulated
        ).isFinished
    }

    private static func mayCostOwnTime(_ action: SessionWalkAction, isRide: Bool) -> Bool {
        switch action {
        case .kill, .todaySkip:
            true
        case .resetStart, .skipDay:
            !isRide
        // The idle cap takes back time nobody trained through (issue #352).
        case .wait:
            !isRide
        case .discardRide, .menuSkipRide, .menuReopenRide:
            isRide
        default:
            false
        }
    }

    private func checkHoldings(_ problems: inout [String]) {
        if let state = world.slot {
            if let day = world.day(id: state.dayId) {
                if day.status != .planned {
                    let key = world.key(of: state.dayId)?.rawValue ?? "?"
                    problems.append(
                        "slot-not-stranded: the stopwatch belongs to day \(key), which is \(day.status.rawValue)"
                    )
                }
            } else {
                problems.append("slot-not-stranded: the stopwatch belongs to a day that is gone")
            }
            if state.isRunning, let key = world.key(of: state.dayId) {
                let onScreen = world.screen == .strength(key) || world.screen == .ride(key)
                let pickedUp = world.pickUp?.dayID == state.dayId && world.pickUp?.phase == .riding
                if !onScreen, !pickedUp {
                    problems.append("running-needs-screen: the stopwatch of day \(key.rawValue) runs without its screen")
                }
            }
        }
        if let ride = world.rideState {
            let day = world.day(id: ride.dayId)
            if day == nil || day?.status != .planned || day.map(world.owns) != true {
                problems.append("slot-not-stranded: the ride state belongs to a ride that isn't under way")
            }
        }
        for id in world.recordingFiles {
            let day = world.day(id: id)
            if day == nil || day.map(world.isUnderWay) != true {
                problems.append("slot-not-stranded: a recording file belongs to a ride that isn't under way")
            }
        }
    }

    private func checkStopwatchShape(_ problems: inout [String]) {
        guard let state = world.slot else { return }
        let total = world.now.timeIntervalSince(SessionWalkWorld.epoch)
        let elapsed = state.elapsed(at: world.now)
        if state.accumulated < 0 || elapsed > total + 1 {
            problems.append("stopwatch-sane: the stopwatch shows \(Int(elapsed)) s after \(Int(total)) s of app time")
        }
        if let first = state.firstSetElapsed, first > elapsed + 0.5 {
            problems.append("stopwatch-sane: the first set is stamped later than the stopwatch shows")
        }
        if state.isRunning, state.pauses.contains(where: { $0.end == nil }) {
            problems.append("stopwatch-sane: the stopwatch runs with a pause still open")
        }
        if !state.isRunning, state.pauses.last?.end != nil || state.pauses.isEmpty {
            problems.append("stopwatch-sane: the stopwatch is paused without an open pause")
        }
        var previousEnd: Date?
        for span in state.pauses {
            if let end = span.end, end < span.start {
                problems.append("stopwatch-sane: a pause ends before it starts")
            }
            if let previousEnd, span.start < previousEnd.addingTimeInterval(-0.5) {
                problems.append("stopwatch-sane: the pauses overlap or are out of order")
            }
            previousEnd = span.end ?? span.start
        }
    }

    private func checkDays(_ problems: inout [String]) {
        let total = world.now.timeIntervalSince(SessionWalkWorld.epoch)
        for key in world.keys {
            guard let day = world.day(key) else { continue }
            if key.isRide {
                checkRide(day, key: key, problems: &problems)
                continue
            }
            if let duration = day.durationSeconds, duration < 0 || duration > total + 1 {
                problems.append("stopwatch-sane: day \(key.rawValue) stores \(Int(duration)) s after \(Int(total)) s")
            }
            if day.status == .completed, everArmed.contains(key), day.durationSeconds == nil {
                problems.append("finished-has-duration: day \(key.rawValue) is finished, its stopwatch ran, no duration")
            }
        }
    }

    private func checkRide(_ day: TrainingDay, key: DayKey, problems: inout [String]) {
        guard day.status == .completed else { return }
        guard let result = day.rideResult else {
            problems.append("ride-result-sane: ride \(key.rawValue) is ridden without a result")
            return
        }
        if day.durationSeconds != result.durationSeconds {
            problems.append("ride-result-sane: ride \(key.rawValue)'s day and result disagree on the duration")
        }
        if !result.segments.isEmpty {
            let planned = day.effectiveRideSegments.count
            let sum = result.segments.reduce(0) { $0 + $1.seconds }
            if result.segments.count != planned {
                problems.append("ride-result-sane: ride \(key.rawValue) has \(result.segments.count) segment results")
            }
            if Double(sum) > result.durationSeconds + Double(planned) {
                problems.append("ride-result-sane: ride \(key.rawValue)'s segments are longer than the ride")
            }
        }
        var previous = 0.0
        for pause in result.pauses ?? [] {
            if pause.seconds <= 0 || pause.start < previous || pause.start > result.durationSeconds + 0.5 {
                problems.append("ride-result-sane: ride \(key.rawValue) stores a pause outside the ride")
            }
            previous = pause.start
        }
    }
}
