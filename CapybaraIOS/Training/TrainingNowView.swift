import SwiftUI
import CapybaraTraining

/// The live strength session in the language of the ride (issue #565): only what is due now.
/// The current exercise as one calm card (`TrainingNowCard`), every other open exercise as a
/// plain row a tap switches to (also mid-rest; the athlete jumps to whichever machine is free),
/// finished exercises folded into one line, and one button at the bottom: "Start training" until
/// the stopwatch runs (issue #600), then "Set done", which turns into the running rest at the
/// same spot. Which exercise is current, and the "back to" memory,
/// belong to `TrainingSessionScreen` (`TrainingFocus` decides); this view only shows them and
/// forwards intent.
struct TrainingNowView: View {
    let day: TrainingDay
    let model: TrainingSessionModel
    let unit: UnitSystem
    /// The exercise shown in the card; nil or a vanished id falls back to the first open one.
    let currentID: UUID?
    /// The exercise the athlete left while it was still open ("Back to …").
    let previousID: UUID?
    /// Per-set suggestion range.
    let suggestionForSet: (PlannedExercise, LoggedSet) -> WeightSuggestion.Range?
    let actions: TrainingCardStackActions
    /// A tap on an open or finished exercise (or on "Back to …").
    let onSelect: (PlannedExercise) -> Void
    /// The athlete's global weight step (kg), for the day-form hint (issue #511).
    var weightStepKg: Double?
    /// Issue #600: set while the session can still be started; the bottom button then reads
    /// "Start training" and arms the stopwatch, so the warm-up counts. nil once it runs.
    var onStart: (() -> Void)?
    /// Issue #664: main lifts with a due offer to plan with their running 1RM estimate. Shown
    /// above the card only until the session starts (`onStart` set).
    var estimateOffers: [OneRepMaxEstimate.LiftEstimate] = []
    var onAdoptEstimate: (OneRepMaxEstimate.LiftEstimate) -> Void = { _ in }
    var onDeclineEstimate: (OneRepMaxEstimate.LiftEstimate) -> Void = { _ in }
    var restController = RestTimerController.shared

    @State private var confirmations = TrainingConfirmationState()
    @State private var showsDone = false
    @ScaledMetric(relativeTo: .largeTitle) private var restSize: CGFloat = 44
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Issue #734: the athlete's load curves, set by the session screen.
    @Environment(\.loadCurves) private var loadCurves

    private var exercises: [PlannedExercise] { day.sortedExercises }

    var body: some View {
        let all = exercises
        let order = all.map(\.id)
        let open = Set(all.filter { !TrainingSessionModel.isExerciseResolved($0) }.map(\.id))
        let isOpen: (UUID) -> Bool = { open.contains($0) }
        let shownID = currentID.flatMap { id in order.contains(id) ? id : nil }
            ?? TrainingFocus.fallback(order: order, isOpen: isOpen)
        let current = all.first { $0.id == shownID }
        let back = TrainingFocus.visiblePrevious(current: shownID, previous: previousID, isOpen: isOpen)
            .flatMap { id in all.first { $0.id == id } }
        let queue = TrainingFocus.openQueue(order: order, current: shownID, previous: previousID, isOpen: isOpen)
            .compactMap { id in all.first { $0.id == id } }
        let done = all.filter { !open.contains($0.id) && $0.id != shownID }

        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: CapyTheme.sectionGap) {
                        Color.clear
                            .frame(height: 0)
                            .id(Self.topAnchor)
                        if onStart != nil, !estimateOffers.isEmpty {
                            OneRepMaxEstimateOffers(
                                offers: estimateOffers, unit: unit,
                                onAccept: onAdoptEstimate, onDecline: onDeclineEstimate
                            )
                        }
                        if let current {
                            card(for: current, backTo: back)
                        }
                        openSection(queue)
                        if !done.isEmpty {
                            doneSection(done)
                        }
                    }
                    .padding(.horizontal, CapyTheme.screenMargin)
                    .padding(.top, CapyTheme.space8)
                    .padding(.bottom, CapyTheme.space24)
                    .animation(reduceMotion ? nil : CapyTheme.Motion.move, value: shownID)
                }
                // A switch from a row further down brings the new current card into view.
                .onChange(of: shownID) {
                    withAnimation(reduceMotion ? nil : CapyTheme.Motion.move) {
                        proxy.scrollTo(Self.topAnchor, anchor: .top)
                    }
                }
            }
            bottomBar(current)
        }
        .trainingConfirmations($confirmations, actions: actions)
        .task(id: day.id) { restoreDailyForms() }
    }

    private static let topAnchor = "now-top"

    /// Issue #543: after a relaunch, a day-form answer comes back for every exercise at once,
    /// not only the one shown, so the open rows and the rest's "Next" read the adjusted weights.
    /// Runs once per exercise (`restoreDailyForm` remembers it).
    private func restoreDailyForms() {
        guard let weightStepKg else { return }
        for exercise in day.sortedExercises where exercise.status != .skipped {
            let suggestion: (LoggedSet) -> WeightSuggestion.Range? = { suggestionForSet(exercise, $0) }
            model.restoreDailyForm(
                for: exercise, stepKg: weightStepKg, curves: loadCurves,
                plannedWeight: { model.targetWeight(for: $0, exercise: exercise) ?? suggestion($0)?.mid },
                suggestion: suggestion
            )
        }
    }

    // MARK: - Current exercise

    private func card(for exercise: PlannedExercise, backTo: PlannedExercise?) -> some View {
        TrainingNowCard(
            exercise: exercise,
            model: model,
            unit: unit,
            suggestionFor: { set in suggestionForSet(exercise, set) },
            actions: cardActions(for: exercise),
            backTo: backTo.map { back in
                TrainingBackTo(
                    name: back.displayName ?? "",
                    detail: nextSetText(back),
                    select: { onSelect(back) }
                )
            },
            weightStepKg: weightStepKg
        )
        // A new identity per exercise: the card's day-form task and breathing restart cleanly.
        .id(exercise.id)
    }

    private func cardActions(for exercise: PlannedExercise) -> ExerciseCardActions {
        ExerciseCardActions(
            openLog: { set in actions.openLog(set, exercise) },
            reopen: { set in actions.reopen(set, exercise) },
            deleteSet: { set, _ in
                confirmations.deletion = PendingSetDeletion(set: set, exercise: exercise)
            },
            addSet: { actions.addSet(exercise) },
            undoDelete: { actions.undoDelete(exercise) },
            substitute: { actions.substitute(exercise) },
            startHoldAndLog: { set in actions.startHoldAndLog(set, exercise) },
            skip: { confirmations.skip = exercise },
            unskip: { actions.unskipExercise(exercise) },
            showStatistics: { actions.showStatistics(exercise) },
            remove: {
                confirmations.removal = PendingExerciseRemoval(
                    exercise: exercise, name: exercise.displayName ?? ""
                )
            },
            quickLog: { set in actions.quickLog(set, exercise) },
            edit: { set in actions.edit(set, exercise) }
        )
    }

    // MARK: - Open exercises

    private func openSection(_ queue: [PlannedExercise]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !queue.isEmpty {
                Text("Open")
                    .capyOverline()
                    .foregroundStyle(.secondary)
                    .padding(.bottom, CapyTheme.space4)
                ForEach(queue) { exercise in
                    Button {
                        onSelect(exercise)
                    } label: {
                        HStack(spacing: CapyTheme.space12) {
                            ExerciseAccentDot(accent: ExerciseAccent(exercise.effectiveExercise?.kind))
                            // Name over values at the accessibility sizes (#698).
                            CapyAdaptiveStack(spacing: CapyTheme.space8) {
                                Text(exercise.displayName ?? String(localized: "Choose exercise"))
                                    .font(.body.weight(.medium))
                                    .capySingleLine(wrapsTo: 2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(remainingText(exercise))
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .capySingleLine(wrapsTo: 2)
                            }
                        }
                        .frame(minHeight: 56)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(Text("Switches to this exercise"))
                    Divider()
                }
            }
            Button {
                actions.addExercise()
            } label: {
                Label("Add exercise", systemImage: "plus")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(CapyTheme.accent)
                    .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Finished exercises

    private func doneSection(_ done: [PlannedExercise]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : CapyTheme.Motion.move) { showsDone.toggle() }
            } label: {
                HStack {
                    Text(done.count == 1
                        ? String(localized: "1 exercise done")
                        : String(localized: "\(done.count) exercises done"))
                    Spacer(minLength: CapyTheme.space8)
                    Image(systemName: showsDone ? "chevron.up" : "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(minHeight: CapyTheme.minTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(showsDone ? .isSelected : [])
            if showsDone {
                ForEach(done) { exercise in
                    Button {
                        onSelect(exercise)
                    } label: {
                        CapyAdaptiveStack(spacing: CapyTheme.space8) {
                            Text(exercise.displayName ?? String(localized: "Choose exercise"))
                                .capySingleLine(wrapsTo: 2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(doneText(exercise))
                                .monospacedDigit()
                                .capySingleLine(wrapsTo: 2)
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(minHeight: CapyTheme.minTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Bottom: one button, or the rest at the same spot

    private func bottomBar(_ current: PlannedExercise?) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let rest = restController.runningRest(for: day.id, at: context.date) {
                restPanel(rest, now: context.date, accent: ExerciseAccent(current?.effectiveExercise?.kind))
            } else if let onStart {
                GradientPillButton(title: "Start training", systemImage: "play.fill", expands: true, action: onStart)
            } else if let current, let primary = primaryAction(for: current) {
                GradientPillButton(title: primary.title, expands: true, action: primary.run)
            }
        }
        .padding(.horizontal, CapyTheme.screenMargin)
        .padding(.top, CapyTheme.space12)
        .padding(.bottom, CapyTheme.space8)
    }

    private struct PrimaryAction {
        let title: LocalizedStringKey
        let run: () -> Void
    }

    /// "Set done" opens the log sheet for the next set (issue #606): weight, reps and RPE are
    /// checked there and only its Save logs the set and starts the rest, so a tap, even an
    /// accidental one, never logs anything by itself. A hold starts its countdown. An exercise
    /// without sets offers its first one.
    private func primaryAction(for exercise: PlannedExercise) -> PrimaryAction? {
        guard exercise.status != .skipped else { return nil }
        guard let set = TrainingSessionModel.activeSet(in: exercise) else {
            guard exercise.sortedLoggedSets.isEmpty else { return nil }
            return PrimaryAction(title: "Add set") { actions.addSet(exercise) }
        }
        if exercise.effectiveExercise?.target == .time {
            return PrimaryAction(title: "Start hold") { actions.startHoldAndLog(set, exercise) }
        }
        return PrimaryAction(title: "Set done") { actions.openLog(set, exercise) }
    }

    /// The running rest where the button was: big time left, a bar that empties in the current
    /// exercise's accent, and what comes next. Only its own "End rest" button ends it (live
    /// review K-4: the whole panel used to be the button, so a palm picking the phone up ended
    /// the rest); touch and hold offers −15 s / +15 s.
    private func restPanel(_ rest: RestTimer, now: Date, accent: ExerciseAccent) -> some View {
        let left = rest.remaining(at: now)
        return VStack(alignment: .leading, spacing: CapyTheme.space8) {
            restHeader
            Text(timerInterval: now...max(now, rest.endsAt), countsDown: true)
                .font(.system(size: restSize, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(left <= 10 ? CapyTheme.caution : Color.primary)
                .lineLimit(1)
            restBar(rest, now: now, accent: accent)
            if let next = restController.next {
                Text("Next: \(next.exerciseName) · \(next.nextSet)")
                    .font(.capyCaption)
                    .foregroundStyle(.secondary)
                    .capySingleLine(wrapsTo: 2)
            }
            if restController.notificationsUndecided {
                notificationsRequest
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .contextMenu {
            Button {
                restController.adjust(by: -RestTimer.adjustmentStep)
            } label: {
                Label("15 seconds less", systemImage: "minus")
            }
            Button {
                restController.adjust(by: RestTimer.adjustmentStep)
            } label: {
                Label("15 seconds more", systemImage: "plus")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Rest, \(IOSFormat.hold(left)) left"))
        .accessibilityAction(named: Text("15 seconds less")) {
            restController.adjust(by: -RestTimer.adjustmentStep)
        }
        .accessibilityAction(named: Text("15 seconds more")) {
            restController.adjust(by: RestTimer.adjustmentStep)
        }
    }

    /// Review L36: before iOS asks, one line says what the notifications are for.
    private var notificationsRequest: some View {
        Button {
            restController.allowNotifications()
        } label: {
            Label("Allow notifications to hear the end of a rest with the screen locked", systemImage: "bell")
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.accent)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// "End rest" sits top right, away from where "Save set" was, so the grace a tap on the whole
    /// panel once needed (a double tap on Save) is gone with it.
    private var restHeader: some View {
        HStack(alignment: .center) {
            Text("Rest")
                .capyOverline()
                .foregroundStyle(.secondary)
            Spacer(minLength: CapyTheme.space8)
            Button {
                restController.skip()
            } label: {
                Text("End rest")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CapyTheme.accent)
                    .padding(.horizontal, CapyTheme.space12)
                    .frame(minHeight: CapyTheme.minTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Ends the rest"))
        }
    }

    /// The bar that empties over the rest, in the current exercise's accent.
    private func restBar(_ rest: RestTimer, now: Date, accent: ExerciseAccent) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(CapyTheme.surfaceRaised)
                Capsule()
                    .fill(accent.restFill)
                    .frame(width: proxy.size.width * (1 - rest.progress(at: now)))
                    .animation(reduceMotion ? nil : .linear(duration: 1), value: now)
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }

    // MARK: - Texts

    /// "3 × 5 · 90 kg": open sets × the next set's reps (or hold) and weight.
    private func remainingText(_ exercise: PlannedExercise) -> String {
        let openSets = exercise.sortedLoggedSets.filter { !TrainingSessionModel.isCompleted($0) }
        guard let next = openSets.first else { return "" }
        return "\(openSets.count) × " + valuesText(next, exercise: exercise)
    }

    /// "Set 3" of the exercise's next open set.
    private func nextSetText(_ exercise: PlannedExercise) -> String {
        guard let progress = TrainingSessionModel.setProgress(for: exercise) else { return "" }
        return String(localized: "Set \(progress.current)")
    }

    /// "5 · 90 kg", "8 · +10 kg", "12" or "0:45" for a set's pending values.
    private func valuesText(_ set: LoggedSet, exercise: PlannedExercise) -> String {
        let values = model.pendingValues(
            for: set, exercise: exercise, suggestion: suggestionForSet(exercise, set)
        )
        let metric = exercise.effectiveExercise
        if metric?.target == .time {
            return IOSFormat.hold(values.durationSeconds ?? 0)
        }
        let load = metric?.load ?? .loaded
        if load.recordsWeight, let weight = values.weight, weight > 0 {
            return "\(values.reps) · " + weightText(weight, load: load)
        }
        return "\(values.reps)"
    }

    /// "3 × 5 · 100 kg" (logged sets × reps of the heaviest, at its weight) or "skipped".
    private func doneText(_ exercise: PlannedExercise) -> String {
        if exercise.status == .skipped { return String(localized: "skipped") }
        let performed = exercise.performedSets
        let metric = exercise.effectiveExercise
        guard let top = performed.max(by: { $0.weight < $1.weight }) else { return "" }
        if metric?.target == .time {
            return "\(performed.count) × " + IOSFormat.hold(top.durationSeconds ?? 0)
        }
        let load = metric?.load ?? .loaded
        if load.recordsWeight, top.weight > 0 {
            return "\(performed.count) × \(top.reps) · " + weightText(top.weight, load: load)
        }
        return "\(performed.count) × \(top.reps)"
    }

    private func weightText(_ kilograms: Double, load: SetLoad) -> String {
        let number = load.isAddedWeight
            ? IOSFormat.addedWeight(kilograms, unit: unit)
            : IOSFormat.weight(kilograms, unit: unit)
        return "\(number) \(unit.unitLabel)"
    }
}
