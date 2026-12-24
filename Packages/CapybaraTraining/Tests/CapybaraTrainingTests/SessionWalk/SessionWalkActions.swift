import Foundation
import SwiftData
@testable import CapybaraTraining

/// One thing the athlete (or iOS) does. The session-screen actions act on the day whose screen
/// is open; a prompt that would come first (take-over, "Finish with open sets?") counts as
/// confirmed.
enum SessionWalkAction: Hashable, CustomStringConvertible {
    typealias DayKey = SessionWalkWorld.DayKey

    /// Opens the day's session screen (Today, Plan tab, peek bar, "Ride now").
    case open(DayKey)
    /// Back: the screen pops.
    case leave
    /// Time goes by.
    case wait(TimeInterval)
    /// The app is ended and launched again.
    case kill
    /// The rider pedals while a ride picked up at launch waits for exactly that.
    case pedal

    // On the strength screen
    case start
    /// Logs the next open set of the first unfinished exercise.
    case logNext
    /// Logs the next open set of the last unfinished exercise (jumping between exercises).
    case logLast
    /// "Reopen set" on the set logged last.
    case reopenSet
    /// Edits the set logged last (another RPE) and saves.
    case editSet
    /// Deletes the set logged last, else the next open row.
    case deleteSet
    case undoDelete
    case addSet
    case skipExercise
    case unskipExercise
    case finish
    case skipDay
    case reopenDay
    case resetStart

    // On the ride screen
    case startRide
    case togglePause
    case skipSegment
    /// "Finish ride", summary saved.
    case endAndSave
    /// "Finish ride", summary cancelled.
    case endAndCancel
    case discardRide

    // Without a session screen
    case menuSkipRide(DayKey)
    case menuLogRide(DayKey)
    case menuReopenRide(DayKey)
    /// Today's "Skip" on a missed day.
    case todaySkip(DayKey)
    case deleteDay(DayKey)

    static let shortWait: TimeInterval = 90
    /// Longer than the idle cap (30 min) and than the ride plan (15 min).
    static let longWait: TimeInterval = 45 * 60

    var description: String {
        switch self {
        case .open(let key): "open \(key.rawValue)"
        case .leave: "back"
        case .wait(let seconds): seconds >= 60 * 30 ? "wait \(Int(seconds / 60)) min" : "wait \(Int(seconds)) s"
        case .kill: "kill app"
        case .pedal: "pedal"
        case .start: "Start training"
        case .logNext: "log set"
        case .logLast: "log set of the last exercise"
        case .reopenSet: "reopen set"
        case .editSet: "edit set"
        case .deleteSet: "delete set"
        case .undoDelete: "undo delete"
        case .addSet: "add set"
        case .skipExercise: "skip exercise"
        case .unskipExercise: "undo skip exercise"
        case .finish: "Finish"
        case .skipDay: "Skip day"
        case .reopenDay: "Reopen day"
        case .resetStart: "Reset session"
        case .startRide: "Start ride"
        case .togglePause: "Pause/Resume"
        case .skipSegment: "Skip interval"
        case .endAndSave: "Finish ride, save"
        case .endAndCancel: "Finish ride, cancel"
        case .discardRide: "Discard ride"
        case .menuSkipRide(let key): "menu: Skip ride \(key.rawValue)"
        case .menuLogRide(let key): "menu: Log ride \(key.rawValue)"
        case .menuReopenRide(let key): "menu: Reopen ride \(key.rawValue)"
        case .todaySkip(let key): "Today: skip \(key.rawValue)"
        case .deleteDay(let key): "delete \(key.rawValue)"
        }
    }

    /// The rule's name without its day, so one finding stands for a kind of action.
    var kind: String {
        switch self {
        case .open: "open"
        case .wait(let seconds): seconds >= 60 * 30 ? "long wait" : "short wait"
        case .menuSkipRide: "menu: Skip ride"
        case .menuLogRide: "menu: Log ride"
        case .menuReopenRide: "menu: Reopen ride"
        case .todaySkip: "Today: skip"
        case .deleteDay: "delete"
        default: description
        }
    }
}

// MARK: - What is on offer

extension SessionWalkWorld {

    /// The next open set of the first (or last) exercise that still has one and isn't skipped.
    func openSet(_ day: TrainingDay, fromEnd: Bool = false) -> (set: LoggedSet, exercise: PlannedExercise)? {
        let exercises = fromEnd ? Array(day.sortedExercises.reversed()) : day.sortedExercises
        for exercise in exercises where exercise.status != .skipped {
            if let set = TrainingSessionModel.activeSet(in: exercise) { return (set, exercise) }
        }
        return nil
    }

    /// The set logged last on the day.
    func latestLoggedSet(_ day: TrainingDay) -> (set: LoggedSet, exercise: PlannedExercise)? {
        var latest: (set: LoggedSet, exercise: PlannedExercise)?
        for exercise in day.sortedExercises {
            for set in exercise.sortedLoggedSets {
                guard let stamp = set.completedAt else { continue }
                if let current = latest?.set.completedAt, current >= stamp { continue }
                latest = (set, exercise)
            }
        }
        return latest
    }

    /// Everything the app offers right now, in a fixed order.
    func enabledActions() -> [SessionWalkAction] {
        var actions: [SessionWalkAction] = []
        switch screen {
        case nil:
            for key in keys {
                guard let day = day(key) else { continue }
                actions.append(.open(key))
                if day.status == .planned { actions.append(.todaySkip(key)) }
                if key.isRide {
                    // Issue #1112: "Log ride" only on a ride that isn't under way, as the app offers it.
                    if day.status == .planned {
                        actions.append(.menuSkipRide(key))
                        if flow.offersLogRide(day) { actions.append(.menuLogRide(key)) }
                    } else {
                        actions.append(.menuReopenRide(key))
                    }
                }
                actions.append(.deleteDay(key))
            }
        case .strength(let key):
            actions.append(.leave)
            if let day = day(key) {
                actions += strengthActions(day)
                actions.append(.deleteDay(key))
            }
        case .ride(let key):
            actions.append(.leave)
            if let day = day(key) {
                actions += rideActions(day)
                actions.append(.deleteDay(key))
            }
        }
        if let pick = pickUp, case .waiting(let until) = pick.phase, now < until { actions.append(.pedal) }
        actions += [.wait(SessionWalkAction.shortWait), .wait(SessionWalkAction.longWait), .kill]
        return actions
    }

    private func strengthActions(_ day: TrainingDay) -> [SessionWalkAction] {
        guard !isReadOnly(day), let store else { return day.status == .completed ? [.reopenDay] : [] }
        var actions: [SessionWalkAction] = []
        if offersStart(day) { actions.append(.start) }
        let next = openSet(day)
        if next != nil { actions.append(.logNext) }
        if let last = openSet(day, fromEnd: true), last.set.id != next?.set.id { actions.append(.logLast) }
        if latestLoggedSet(day) != nil { actions += [.reopenSet, .editSet] }
        if latestLoggedSet(day) != nil || next != nil { actions.append(.deleteSet) }
        if day.sortedExercises.contains(where: { store.model.hasDeleted(exerciseID: $0.id) }) {
            actions.append(.undoDelete)
        }
        // One row beyond the plan is enough to see what an added set does.
        if let first = day.sortedExercises.first, first.sortedLoggedSets.count <= first.plannedSets {
            actions.append(.addSet)
        }
        if day.sortedExercises.contains(where: { !TrainingSessionModel.isExerciseResolved($0) }) {
            actions.append(.skipExercise)
        }
        if day.sortedExercises.contains(where: { $0.status == .skipped }) { actions.append(.unskipExercise) }
        actions.append(.finish)
        if day.status == .planned { actions.append(.skipDay) }
        if canResetStart(day) { actions.append(.resetStart) }
        return actions
    }

    private func rideActions(_ day: TrainingDay) -> [SessionWalkAction] {
        guard day.status == .planned else { return [] }
        guard isUnderWay(day), let state = activeState(for: day) else { return [.startRide] }
        var actions: [SessionWalkAction] = [.togglePause]
        if state.isRunning { actions.append(.skipSegment) }
        actions += [.endAndSave, .endAndCancel, .discardRide]
        return actions
    }

    // MARK: - State signature

    /// The state with its times reduced to what decides the app's next step. Two action
    /// sequences that end in the same signature are explored only once.
    func signature() -> String {
        var parts: [String] = []
        switch screen {
        case nil: parts.append("screen:-")
        case .strength(let key): parts.append("screen:\(key.rawValue)")
        case .ride(let key): parts.append("screen:\(key.rawValue)")
        }
        for key in DayKey.allCases {
            guard dayIDs[key] != nil else { continue }
            guard let day = day(key) else {
                parts.append("\(key.rawValue):gone")
                continue
            }
            var text = "\(key.rawValue):\(day.status.rawValue)"
            text += day.startedAt == nil ? "" : "+started"
            text += day.durationSeconds == nil ? "" : "+duration"
            if key.isRide {
                text += day.rideResult == nil ? "" : "+result"
                text += recordingFiles.contains(day.id) ? "+file" : ""
            } else {
                for exercise in day.sortedExercises {
                    let rows = exercise.sortedLoggedSets.map { set -> String in
                        if TrainingSessionModel.isCompleted(set) { return "L" }
                        return store?.model.pending[set.id] == nil ? "o" : "p"
                    }
                    text += "|" + (exercise.status == .skipped ? "x" : "") + rows.joined()
                    text += store?.model.hasDeleted(exerciseID: exercise.id) == true ? "~" : ""
                }
                text += drafts.load(dayID: day.id) == nil ? "" : "+draft"
                if let last = day.latestCompletedAt {
                    text += now.timeIntervalSince(last) > IdleSessionNormalizer.defaultIdleThreshold ? "+quiet" : ""
                }
            }
            parts.append(text)
        }
        if let state = slot {
            var text = "slot:\(key(of: state.dayId)?.rawValue ?? "?")"
            text += state.isRunning ? "+running" : "+paused"
            text += state.pausedByHand ? "+byHand" : ""
            text += state.pauses.last?.isIdleCap == true && state.pauses.last?.end == nil ? "+idleCap" : ""
            text += state.firstSetElapsed == nil ? "" : "+firstSet"
            let elapsed = state.elapsed(at: now)
            text += elapsed < 60 ? "+fresh" : (elapsed < 15 * 60 ? "+short" : (elapsed < 30 * 60 ? "+mid" : "+long"))
            if let since = state.runningSince {
                text += now.timeIntervalSince(since) > IdleSessionNormalizer.defaultIdleThreshold ? "+longRun" : ""
            }
            text += "+pauses\(min(state.pauses.count, 2))"
            parts.append(text)
        }
        if let ride = rideState {
            parts.append("ride:\(key(of: ride.dayId)?.rawValue ?? "?")+skips\(min(ride.skips.count, 2))"
                + (ride.lastSeenRunning == nil ? "" : "+seen"))
        }
        if let pick = pickUp {
            parts.append("pickUp:\(pick.phase == .riding ? "riding" : "waiting")")
        }
        return parts.joined(separator: " ")
    }
}
