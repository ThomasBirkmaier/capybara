import SwiftUI
import SwiftData
import CapybaraTraining

// MARK: - Set & exercise actions

extension TrainingSessionScreen {

    /// Complete an open set (commit pending values + stamp) or re-activate a completed one (values
    /// back to pending, row reopens). Reached from the sheet's Confirm (open sets) and the
    /// context-menu "Reopen set" (completed sets).
    func toggleCompleted(_ set: LoggedSet, exercise: PlannedExercise, confirmedTakeOver: Bool = false) {
        guard let day else { return }
        let completing = !TrainingSessionModel.isCompleted(set)
        // Confirming a `.time` set banks its hold's elapsed time as the pending duration: the full
        // target when the countdown had already reached 0 (`elapsed(at:)` clamps to the target), or
        // the partial elapsed for an early Confirm mid-count. Reps sets never have a running hold.
        // Before the take-over question below (review 28): the sheet closes under it and its
        // dismissal drops the hold, so a set logged after the answer had lost its time.
        if let hold = activeHold, hold.setID == set.id, !TrainingSessionModel.isCompleted(set) {
            let rowSuggestion = suggestion(for: exercise, set: set, on: day.date)
            store.model.setDuration(
                hold.countdown.elapsed(at: Date()), set: set, exercise: exercise,
                suggestion: rowSuggestion
            )
            activeHold = nil
        }
        // Issue #509: taking another day's running stopwatch asks first; the set waits.
        if completing, !confirmedTakeOver, firstSetTakesOver {
            pendingTakeOver = SetLogTarget(setID: set.id, exerciseID: exercise.id)
            return
        }
        // Issue #509: logging (not reopening) a set arms the stopwatch if it isn't yet, and
        // issue #268: the first set on a stopwatch that already ran marks its time. Both are
        // the package's (`StrengthSessionFlow.toggleCompleted`).
        let outcome = flow(day).toggleCompleted(set, exercise: exercise, now: Date())
        // Review L41: VoiceOver hears that the set went in, as a sighted athlete sees it.
        if completing, TrainingSessionModel.isCompleted(set) {
            AccessibilityNotification.Announcement(String(localized: "Set saved")).post()
        }
        // Issue #958: a saved set is felt; the last of its exercise as a success. The set that
        // finishes the session leaves it to the session's own cue (`completeDay`).
        if let cue = SetLogCue.after(
            completing: completing, isCompleted: TrainingSessionModel.isCompleted(set),
            exerciseResolved: TrainingSessionModel.isExerciseResolved(exercise),
            finishesSession: outcome.shouldAutoFinishDay
        ) {
            CapyHaptics.play(CapyHaptics.moment(for: cue))
        }
        if let record = outcome.newRecord {
            withAnimation(CapyTheme.Motion.tap) {
                pendingOneRMPrompt = OneRMPrompt(
                    exerciseId: record.exerciseId, exerciseName: record.exerciseName,
                    newValue: record.newValue, currentValue: record.currentValue,
                    sourceWeight: record.sourceWeight, sourceReps: record.sourceReps,
                    sourceRPE: record.sourceRPE
                )
            }
        }
        let next = applyAdvance(after: exercise, day: day)
        // Issue #514: a logged set starts the rest; reopening the set that started it voids it.
        if outcome.didReactivate {
            RestTimerController.shared.void(ifInvolving: set.id)
        } else if completing, !set.isSkipped, !outcome.shouldAutoFinishDay {
            startRest(after: set, exercise: exercise, advanceTo: next, day: day)
        }
        // Issue #43: this completion left the day fully logged — finish it in place, no dismiss.
        if outcome.shouldAutoFinishDay { completeDay(day) }
    }

    /// Shared by `toggleCompleted` and `skipExercise` (issue #415). Issue #565: only once the
    /// shown exercise is finished or skipped does the view move on, back to the exercise the
    /// athlete left while it was open, else to the next open one (`TrainingFocus`). Returns
    /// where it went, which also names the set the rest leads to.
    @discardableResult
    func applyAdvance(after exercise: PlannedExercise, day: TrainingDay) -> UUID? {
        let order = day.sortedExercises.map(\.id)
        // The shown exercise: the chosen one, or (none chosen, or it vanished) the fallback,
        // which before this log could have been this exercise.
        let isShown = scrolledExerciseID.map { $0 == exercise.id || !order.contains($0) } ?? true
        guard isShown, TrainingSessionModel.isExerciseResolved(exercise) else { return nil }
        let open = openExerciseIDs(in: day)
        guard let next = TrainingFocus.nextAfterResolving(
            exercise.id, previous: previousExerciseID, order: order, isOpen: { open.contains($0) }
        ) else { return nil }
        withAnimation(CapyTheme.Motion.move(reduceMotion: reduceMotion)) {
            scrolledExerciseID = next
            previousExerciseID = nil
        }
        return next
    }

    /// Issue #415: "Skip exercise" from the gear menu — non-destructive (logged sets stay
    /// intact), reversible via "Undo skip", and mirrors the advance/auto-finish plumbing
    /// `toggleCompleted` already drives. Discards a running hold belonging to this exercise's own
    /// sets first, the same way `deleteSet` does, so a skip can never leave an orphaned countdown
    /// pointing at a set the card no longer treats as active.
    func skipExercise(_ exercise: PlannedExercise) {
        guard let day else { return }
        if let hold = activeHold, exercise.sortedLoggedSets.contains(where: { $0.id == hold.setID }) {
            activeHold = nil
        }
        let outcome = store.skipExercise(exercise, day: day, in: makeCtx())
        RestTimerController.shared.void(ifLeadingTo: exercise.id)
        refreshEstimateOffers()
        applyAdvance(after: exercise, day: day)
        if outcome.shouldAutoFinishDay { completeDay(day) }
    }

    /// Issue #422: removes an empty gym-added exercise and, in the same transaction, retargets
    /// the expanded/scrolled ids off the vanished card (the #399 pattern), so `.viewAligned`
    /// never anchors on an id that no longer exists.
    func removeExtra(_ exercise: PlannedExercise, day: TrainingDay) {
        if let hold = activeHold, exercise.sortedLoggedSets.contains(where: { $0.id == hold.setID }) {
            activeHold = nil
        }
        let removedID = exercise.id
        let order = day.sortedExercises.map(\.id)
        guard store.removeExtra(exercise, in: makeCtx()) else { return }
        RestTimerController.shared.void(ifLeadingTo: removedID)
        // Issue #565: removing the current exercise moves on like finishing it does (back to the
        // exercise left open, else the next open one), never to a finished neighbour.
        let open = openExerciseIDs(in: day)
        withAnimation(CapyTheme.Motion.move(reduceMotion: reduceMotion)) {
            if scrolledExerciseID == removedID {
                scrolledExerciseID = TrainingFocus.nextAfterResolving(
                    removedID, previous: previousExerciseID, order: order, isOpen: { open.contains($0) }
                )
                previousExerciseID = nil
            } else if previousExerciseID == removedID {
                previousExerciseID = nil
            }
        }
    }

    // MARK: - Rest timer (issue #514)

    /// Starts the rest after `set`, labelled with the set that comes next. No next set means the
    /// exercise and everything after it is done, so there is nothing to rest for.
    func startRest(after set: LoggedSet, exercise: PlannedExercise, advanceTo: UUID?, day: TrainingDay) {
        guard let target = RestNextSet.target(after: exercise, advanceTo: advanceTo, in: day) else { return }
        RestTimerController.shared.start(
            dayID: dayID, setID: set.id, exerciseID: exercise.effectiveExercise?.id,
            kind: exercise.effectiveExercise?.kind,
            next: restNextUp(target, day: day)
        )
    }

    /// What the rest announces next, on screen, in the Live Activity and the notification.
    func restNextUp(_ target: RestNextSet.Target, day: TrainingDay) -> RestTimerController.NextUp {
        RestTimerController.NextUp(
            exerciseID: target.exercise.id, setID: target.set.id,
            exerciseName: target.exercise.displayName ?? "",
            nextSet: nextSetLabel(target, day: day)
        )
    }

    /// "Set 3 of 5 · 80 kg × 5", "Set 2 of 3 · 0:45" for a hold, "Set 1 of 3 · 12 reps" without weight.
    func nextSetLabel(_ target: RestNextSet.Target, day: TrainingDay) -> String {
        let values = store.model.pendingValues(
            for: target.set, exercise: target.exercise,
            suggestion: suggestion(for: target.exercise, set: target.set, on: day.date)
        )
        let position = String(localized: "Set \(target.position) of \(target.count)")
        let metric = target.exercise.effectiveExercise
        if metric?.target == .time {
            return position + " · " + IOSFormat.hold(values.durationSeconds ?? 0)
        }
        let load = metric?.load ?? .loaded
        let unit = prefs.unit
        if load.recordsWeight, let weight = values.weight, weight > 0 {
            let text = load.isAddedWeight
                ? IOSFormat.addedWeight(weight, unit: unit)
                : IOSFormat.weight(weight, unit: unit)
            return position + " · \(text) \(unit.unitLabel) × \(values.reps)"
        }
        return position + " · " + CountText.reps(values.reps)
    }

    // MARK: - Tap to log (issue #508)

    /// "Set logged · Undo", shown for a few seconds after a tap logged a set.
    var quickLogBanner: some View {
        HStack(spacing: CapyTheme.space12) {
            Label {
                Text("Set logged")
                    .foregroundStyle(CapyTheme.ink)
            } icon: {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(CapyTheme.success)
            }
            .font(.capyLabel.weight(.semibold))
            Button("Undo", action: undoQuickLog)
                .font(.capyLabel.weight(.semibold))
                .foregroundStyle(CapyTheme.accentText)
        }
        .padding(.horizontal, CapyTheme.space20)
        .padding(.vertical, CapyTheme.space12)
        // Issue #956: a hairline instead of a shadow, in the control shape (radius 14).
        .background(CapyTheme.controlShape.fill(CapyTheme.surfaceRaised))
        .overlay(CapyTheme.controlShape.strokeBorder(CapyTheme.hairline, lineWidth: CapyTheme.hairlineWidth))
    }

    /// A tap on an open set logs it with the values the row shows (suggested weight, planned
    /// reps, target RPE) through the same path as the sheet's Confirm, then offers Undo for a few
    /// seconds. When the tap can't know the value (AMRAP, a hold, no weight to propose) it opens
    /// the sheet instead.
    func quickLog(_ set: LoggedSet, _ exercise: PlannedExercise) {
        guard let day, !isReadOnly, pendingOneRMPrompt == nil else { return }
        let rowSuggestion = suggestion(for: exercise, set: set, on: day.date)
        guard store.model.canQuickLog(set, exercise: exercise, suggestion: rowSuggestion) else {
            openLog(set, exercise)
            return
        }
        let shownBefore = scrolledExerciseID
        let previousBefore = previousExerciseID
        toggleCompleted(set, exercise: exercise)
        // No banner when the tap was deferred (take-over question) or finished the day: Undo
        // could not take either back.
        guard TrainingSessionModel.isCompleted(set), day.status == .planned else { return }
        let logged = QuickLoggedSet(
            setID: set.id, exerciseID: exercise.id, current: shownBefore, previous: previousBefore
        )
        withAnimation(CapyTheme.Motion.tap) { quickLogged = logged }
        Task {
            try? await Task.sleep(for: .seconds(4))
            if quickLogged == logged {
                withAnimation(CapyTheme.Motion.tap) { quickLogged = nil }
            }
        }
    }

    /// Undo for the last tap-logged set: reopens it with the logged values pending, exactly like
    /// "Reopen set". Only while that set is still logged and the day still runs.
    func undoQuickLog() {
        guard let logged = quickLogged, let day, day.status == .planned,
              let exercise = day.sortedExercises.first(where: { $0.id == logged.exerciseID }),
              let set = exercise.sortedLoggedSets.first(where: { $0.id == logged.setID }),
              TrainingSessionModel.isCompleted(set) else {
            quickLogged = nil
            return
        }
        withAnimation(CapyTheme.Motion.tap) { quickLogged = nil }
        // A queued record celebration came from this very set; dropping the set drops it too.
        pendingOneRMPrompt = nil
        toggleCompleted(set, exercise: exercise)
        // Issue #565: the last set moved the view on; Undo brings back what was shown.
        withAnimation(CapyTheme.Motion.move(reduceMotion: reduceMotion)) {
            scrolledExerciseID = logged.current ?? exercise.id
            previousExerciseID = logged.previous
        }
    }

    /// A tap on a logged set edits it: its values go into the sheet while it stays logged, and
    /// Confirm saves the change (`SessionLogStore.amend`). Cancel changes nothing.
    func edit(_ set: LoggedSet, _ exercise: PlannedExercise) {
        guard !isReadOnly, pendingOneRMPrompt == nil else { return }
        store.model.beginEditing(set, exercise: exercise)
        loggingSet = SetLogTarget(setID: set.id, exerciseID: exercise.id, isEditing: true)
    }

    /// Records the adopted 1RM effective today, superseding the current tracked value.
    func adoptOneRM(_ prompt: OneRMPrompt) {
        guard let profile else { return }
        store.adoptRecord(
            SessionLogStore.OneRepMaxPR(
                exerciseId: prompt.exerciseId, exerciseName: prompt.exerciseName,
                newValue: prompt.newValue, currentValue: prompt.currentValue,
                sourceWeight: prompt.sourceWeight, sourceReps: prompt.sourceReps,
                sourceRPE: prompt.sourceRPE
            ),
            profile: profile, in: makeCtx()
        )
        withAnimation(CapyTheme.Motion.tap) { pendingOneRMPrompt = nil }
    }
}

// MARK: - Hold countdown

extension TrainingSessionScreen {
    /// Runs the active hold until its end: the in-app signal at the end (issue #514 / #403). Issue
    /// #918: a locked phone suspends the app and with it that signal, so the screen's automatic
    /// lock stays off while the hold runs, and a notification covers a lock the athlete pressed
    /// themselves.
    func runActiveHold() async {
        guard let hold = activeHold else { return }
        let left = hold.countdown.remaining(at: Date())
        guard left > 0 else { return }
        UIApplication.shared.isIdleTimerDisabled = hold.countdown.keepsScreenAwake(at: Date())
        await RestTimerController.shared.scheduleHoldEnd(
            id: hold.id, countdown: hold.countdown, exerciseName: hold.exerciseName
        )
        try? await Task.sleep(for: .seconds(left))
        guard !Task.isCancelled, activeHold?.id == hold.id else {
            // Stopped, confirmed or the screen closed: the hold's notification goes. A hold that
            // replaced this one owns the screen lock and its own notification.
            RestTimerController.shared.cancelHoldEnd(id: hold.id)
            if activeHold == nil || activeHold?.id == hold.id {
                UIApplication.shared.isIdleTimerDisabled = false
            }
            return
        }
        UIApplication.shared.isIdleTimerDisabled = false
        RestTimerController.shared.playEndSignal(
            endingAt: hold.countdown.startedAt.addingTimeInterval(hold.countdown.target)
        )
    }
}
