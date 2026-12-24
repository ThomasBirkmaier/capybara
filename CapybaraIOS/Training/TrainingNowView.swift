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
    /// The 1RM an exercise's planned weights derive from, for the day-form hint (issue #1091).
    let oneRMFor: (PlannedExercise) -> Double?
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

    @State private var showsDone = false
    @ScaledMetric(relativeTo: .largeTitle) private var restSize: CGFloat = CapyType.heroCompactSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
            // Issue #1098: the list fades out above the button and the rest card.
            bottomBar(current)
                .capySoftEdge()
        }
    }

    private static let topAnchor = "now-top"

    // MARK: - Current exercise

    private func card(for exercise: PlannedExercise, backTo: PlannedExercise?) -> some View {
        TrainingNowCard(
            exercise: exercise,
            model: model,
            unit: unit,
            suggestionFor: { set in suggestionForSet(exercise, set) },
            plannedOneRM: oneRMFor(exercise),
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
        // A new identity per exercise: the card's state restarts cleanly.
        .id(exercise.id)
    }

    private func cardActions(for exercise: PlannedExercise) -> ExerciseCardActions {
        ExerciseCardActions(
            openLog: { set in actions.openLog(set, exercise) },
            reopen: { set in actions.reopen(set, exercise) },
            // Issue #1095: the card asks at its own menus before these three run.
            deleteSet: { set, _ in actions.deleteSet(set, exercise) },
            addSet: { actions.addSet(exercise) },
            undoDelete: { actions.undoDelete(exercise) },
            substitute: { actions.substitute(exercise) },
            startHoldAndLog: { set in actions.startHoldAndLog(set, exercise) },
            skip: { actions.skipExercise(exercise) },
            unskip: { actions.unskipExercise(exercise) },
            showStatistics: { actions.showStatistics(exercise) },
            remove: { actions.removeExercise(exercise) },
            quickLog: { set in actions.quickLog(set, exercise) },
            edit: { set in actions.edit(set, exercise) }
        )
    }

    // MARK: - Open exercises

    /// "Open" with the plus that adds an exercise at its right (as Plan's sections add, design
    /// language §6), over one list card of the other open exercises, each a row with its
    /// remaining sets and a chevron. Without open exercises the title stays for the plus.
    private func openSection(_ queue: [PlannedExercise]) -> some View {
        VStack(alignment: .leading, spacing: CapyTheme.sectionTitleGap) {
            HStack {
                Text("Open")
                    .capySubhead()
                    .foregroundStyle(CapyTheme.muted)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: CapyTheme.space8)
                CapyAddButton(label: String(localized: "Add exercise")) { actions.addExercise() }
            }
            if !queue.isEmpty {
                CapyRowGroup {
                    ForEach(Array(queue.enumerated()), id: \.element.id) { index, exercise in
                        if index > 0 {
                            CapyRowDivider()
                        }
                        openRow(exercise)
                    }
                }
            }
        }
    }

    private func openRow(_ exercise: PlannedExercise) -> some View {
        Button {
            onSelect(exercise)
        } label: {
            HStack(spacing: CapyTheme.space12) {
                ExerciseAccentDot(accent: ExerciseAccent(exercise.effectiveExercise?.kind))
                // Name over values at the accessibility sizes (#698).
                CapyAdaptiveStack(spacing: CapyTheme.space8) {
                    Text(exercise.displayName ?? String(localized: "Choose exercise"))
                        .font(.capyRowTitle)
                        .foregroundStyle(CapyTheme.ink)
                        .capySingleLine(wrapsTo: 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    // What is still to do is a plan: quiet, its unit small (§3).
                    ValueUnitText(
                        formatted: remainingText(exercise), size: .rowValue, emphasis: .planned
                    )
                    .capySingleLine(wrapsTo: 2)
                }
                CapyRowChevron()
            }
            .capyGroupRow()
        }
        .buttonStyle(.capyPress)
        .accessibilityHint(Text("Switches to this exercise"))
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
                        .capySubhead()
                        .foregroundStyle(CapyTheme.muted)
                    Spacer(minLength: CapyTheme.space8)
                    Image(systemName: showsDone ? "chevron.up" : "chevron.down")
                        .font(.capyCaption.weight(.semibold))
                        .foregroundStyle(CapyTheme.faint)
                }
                .frame(minHeight: CapyTheme.minTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.capyPress)
            .accessibilityAddTraits(showsDone ? .isSelected : [])
            if showsDone {
                CapyRowGroup {
                    ForEach(Array(done.enumerated()), id: \.element.id) { index, exercise in
                        if index > 0 {
                            CapyRowDivider()
                        }
                        doneRow(exercise)
                    }
                }
            }
        }
    }

    private func doneRow(_ exercise: PlannedExercise) -> some View {
        Button {
            onSelect(exercise)
        } label: {
            CapyAdaptiveStack(spacing: CapyTheme.space8) {
                Text(exercise.displayName ?? String(localized: "Choose exercise"))
                    .font(.capyRowTitle)
                    .foregroundStyle(CapyTheme.muted)
                    .capySingleLine(wrapsTo: 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(doneText(exercise))
                    .font(.capyRowValue)
                    .foregroundStyle(CapyTheme.muted)
                    .capySingleLine(wrapsTo: 2)
            }
            .capyGroupRow()
        }
        .buttonStyle(.capyPress)
    }

    // MARK: - Bottom: one button, or the rest at the same spot

    /// Issue #961: the rest card slides up from the bottom edge when a saved set starts the rest
    /// and back down when it ends, over the button it replaces (a fade under Reduce Motion).
    /// Nothing waits for the motion: "End rest" takes a tap from the first frame.
    private func bottomBar(_ current: PlannedExercise?) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let rest = restController.runningRest(for: day.id, at: context.date)
            ZStack(alignment: .bottom) {
                if let rest {
                    restPanel(rest, now: context.date)
                        .transition(.capyFromBottom(reduceMotion: reduceMotion))
                } else if let onStart {
                    PrimaryTintButton(
                        title: "Start training", systemImage: "play.fill", expands: true, isFilled: true,
                        action: onStart
                    )
                    .transition(.opacity)
                } else if let current, let primary = primaryAction(for: current) {
                    // Issue #1095: the session's one full accent, so it stands out on black.
                    PrimaryTintButton(title: primary.title, expands: true, isFilled: true, action: primary.run)
                        .transition(.opacity)
                }
            }
            .animation(CapyTheme.Motion.move(reduceMotion: reduceMotion), value: rest != nil)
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

    /// The running rest where the button was, as one card: big time left with the whole rest
    /// small beside it and "−15 s" / "+15 s" at its end (issue #1096), a bar in the accent that
    /// empties, and what comes next. Only its own "End rest" button ends it (live review K-4: the
    /// whole panel used to be the button, so a palm picking the phone up ended the rest).
    private func restPanel(_ rest: RestTimer, now: Date) -> some View {
        let left = rest.remaining(at: now)
        return VStack(alignment: .leading, spacing: CapyTheme.space8) {
            restHeader
            restTime(rest, now: now, left: left)
            restBar(rest, now: now)
            if let next = restController.next {
                Text("Next: \(next.exerciseName) · \(next.nextSet)")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
                    .capySingleLine(wrapsTo: 2)
            }
            if restController.notificationsUndecided {
                notificationsRequest
            }
        }
        .padding(.horizontal, CapyTheme.cardPadding)
        .padding(.top, CapyTheme.space4)
        .padding(.bottom, CapyTheme.space12)
        .frame(maxWidth: .infinity, alignment: .leading)
        // As tall as its text: the list above otherwise keeps half the screen and the card's
        // sentences are cut off at the accessibility sizes (issue #1133).
        .fixedSize(horizontal: false, vertical: true)
        .capyRimSurface()
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Rest, \(IOSFormat.hold(left)) left"))
    }

    /// The time left as the hero number, the whole rest small and grey beside it ("2:14 of 3:00"),
    /// and the two quiet steps that move its end (issue #1096) at the trailing edge, beside the
    /// time they change and away from where "Save set" was; under it at the accessibility sizes.
    private func restTime(_ rest: RestTimer, now: Date, left: TimeInterval) -> some View {
        CapyAdaptiveStack(spacing: CapyTheme.space8, stackedSpacing: CapyTheme.space8) {
            restClock(rest, now: now, left: left)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: CapyTheme.space8) {
                adjustButton("−15 s", label: "15 seconds less", by: -RestTimer.adjustmentStep)
                adjustButton("+15 s", label: "15 seconds more", by: RestTimer.adjustmentStep)
            }
        }
    }

    /// A quiet step of the rest card: `ink` on `surfaceRaised`, the in-card radius, a full target.
    private func adjustButton(
        _ title: LocalizedStringKey, label: LocalizedStringKey, by step: TimeInterval
    ) -> some View {
        Button {
            restController.adjust(by: step)
        } label: {
            Text(title)
                .font(.capyLabel.weight(.semibold).monospacedDigit())
                .foregroundStyle(CapyTheme.ink)
                .lineLimit(1)
                .padding(.horizontal, CapyTheme.space12)
                .frame(minWidth: CapyTheme.minTarget, minHeight: CapyTheme.minTarget)
                .background(
                    CapyTheme.surfaceRaised,
                    in: RoundedRectangle(cornerRadius: CapyTheme.radiusControlInCard, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.capyPress)
        .accessibilityLabel(Text(label))
    }

    private func restClock(_ rest: RestTimer, now: Date, left: TimeInterval) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
            Text(timerInterval: now...max(now, rest.endsAt), countsDown: true)
                .font(.capyHero(size: restSize))
                .foregroundStyle(left <= 10 ? CapyTheme.cautionText : CapyTheme.ink)
                .lineLimit(1)
                .layoutPriority(1)
            Text("of \(IOSFormat.hold(rest.duration))")
                .font(.capyRowValue.weight(.medium))
                .foregroundStyle(CapyTheme.muted)
                .lineLimit(1)
                .accessibilityHidden(true)
        }
        .minimumScaleFactor(0.5)
    }

    /// Review L36: before iOS asks, one line says what the notifications are for.
    private var notificationsRequest: some View {
        Button {
            restController.allowNotifications()
        } label: {
            Label("Allow notifications to hear the end of a rest with the screen locked", systemImage: "bell")
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.accentText)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.capyPress)
    }

    /// "End rest" sits top right, away from where "Save set" was, so the grace a tap on the whole
    /// panel once needed (a double tap on Save) is gone with it.
    private var restHeader: some View {
        HStack(alignment: .center) {
            Text("Rest")
                .font(.capyRowSubtitle.weight(.semibold))
                .foregroundStyle(CapyTheme.muted)
            Spacer(minLength: CapyTheme.space8)
            Button {
                restController.skip()
            } label: {
                Text("End rest")
                    .font(.capyLabel.weight(.semibold))
                    .foregroundStyle(CapyTheme.accentText)
                    .padding(.leading, CapyTheme.space12)
                    .frame(minHeight: CapyTheme.minTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.capyPress)
            .accessibilityHint(Text("Ends the rest"))
        }
    }

    /// The bar that empties over the rest: a flat track with the time left in the accent
    /// (issue #957, the mockup's rest card: no gradient, no per-exercise color).
    private func restBar(_ rest: RestTimer, now: Date) -> some View {
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        return GeometryReader { proxy in
            ZStack(alignment: .leading) {
                shape.fill(CapyTheme.surfaceRaised)
                shape
                    .fill(CapyTheme.accent)
                    .frame(width: proxy.size.width * (1 - rest.progress(at: now)))
                    .animation(reduceMotion ? nil : .linear(duration: 1), value: now)
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

// MARK: - Texts

// Kept in an extension so the texts don't count toward the view's type body length.
extension TrainingNowView {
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
