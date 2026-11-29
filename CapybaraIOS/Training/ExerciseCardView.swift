import SwiftUI
import SwiftData
import CapybaraTraining

/// Forwarded closures for one exercise card — see `ExerciseCardView`'s matching doc comments
/// for what each does.
struct ExerciseCardActions {
    /// Opens the set-logging half sheet for this set — swipe-right on the active row, "Complete
    /// set" context menu on an open non-active row.
    let openLog: (LoggedSet) -> Void
    /// Re-activates a completed set for re-logging — "Reopen set" context menu on a completed row.
    let reopen: (LoggedSet) -> Void
    /// Second parameter: Mail-style full swipe — the caller deletes without confirmation.
    let deleteSet: (LoggedSet, Bool) -> Void
    let addSet: () -> Void
    let undoDelete: () -> Void
    let substitute: () -> Void
    /// ▶︎ on the active `.time` row: starts the hold AND opens the log sheet.
    let startHoldAndLog: (LoggedSet) -> Void
    /// Issue #415: skip this whole exercise — the caller confirms before calling this.
    let skip: () -> Void
    /// Issue #415: reverse a skip — no confirmation, non-destructive.
    let unskip: () -> Void
    /// Issue #426: opens this exercise's statistics sheet — read-only, no session state touched.
    let showStatistics: () -> Void
    /// Issue #422: removes an empty gym-added exercise — the caller confirms before calling this.
    let remove: () -> Void
    /// Issue #508: a tap on an open set — logs it as shown, or opens the sheet when the tap
    /// can't know the value (`TrainingSessionModel.canQuickLog`). The caller decides.
    let quickLog: (LoggedSet) -> Void
    /// Issue #508: a tap on a logged set — edit its values without reopening it.
    let edit: (LoggedSet) -> Void
}

/// One exercise card in training mode: header (name via touch-&-hold substitutable, a gear menu
/// on the focused card — issue #270), column captions, set rows (the active row swipeable,
/// past/future rows reached via a touch-and-hold menu), "+ set" ghost row. Since issue #199 the
/// rows are display-only — value editing and the hold countdown live in `SetLogSheet`, which the
/// active-row swipe / the ▶︎ trigger / the context-menu "Complete set" all open.
/// In read-only mode (finished workout) every row renders in the dimmed completed style and
/// all editing affordances (swipes, touch-and-hold, + set, undo, substitution, the gear menu)
/// disappear. A **skipped** exercise (issue #415, `PlannedExercise.status`) renders similarly
/// inert — a quiet "Skipped" badge next to the name, rows dimmed and non-interactive (already-
/// logged rows stay `.completed`, open ones render `.upcoming`, never `.active`) — but the gear
/// stays available so the skip can be undone; the card is otherwise still shown (never hidden by
/// the #391 eye toggle).
/// Compact mode (issue #298, `isCollapsed`) instead draws a single header line — kind icon +
/// name, a right-aligned completed/total progress chip, and the gear on every interactive card —
/// that taps (`onToggleExpand`) to expand into the full card above; read-only collapsed cards keep
/// the chip but drop the gear.
struct ExerciseCardView: View {
    let exercise: PlannedExercise
    let model: TrainingSessionModel
    /// Exercise-level range (caption/header); rows use `suggestionFor` — per-set plans
    /// (top set/backoff) give each row its own range.
    let suggestion: WeightSuggestion.Range?
    let suggestionFor: (LoggedSet) -> WeightSuggestion.Range?
    /// The athlete's preferred display unit — see `SetRowView.unit`.
    let unit: UnitSystem
    /// True for the one snapped-to card in the stack — gates the header's gear menu (only the
    /// focused card shows it).
    let isFocused: Bool
    /// True when this exercise has deleted sets that the undo button can restore.
    let canUndoDelete: Bool
    /// True when the workout is finished — viewing it never edits anything.
    let isReadOnly: Bool
    let actions: ExerciseCardActions
    /// Compact collapsed rendering (issue #298): a single header line + progress chip instead of
    /// the full set-row card. Only the compact training stack ever sets it.
    var isCollapsed: Bool = false
    /// Toggles expand (collapsed card) / collapse (expanded card's header). `nil` outside compact
    /// mode — the header then carries no tap and behaves exactly as the pre-compact card.
    var onToggleExpand: (() -> Void)?
    /// The athlete's global weight step (kg) for the day-form hint (issue #511); nil hides it.
    var weightStepKg: Double?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Issue #734: the athlete's load curves, set by the session screen.
    @Environment(\.loadCurves) private var loadCurves
    @Environment(\.modelContext) private var modelContext

    private var activeSetID: UUID? {
        TrainingSessionModel.activeSet(in: exercise)?.id
    }

    /// Issue #415: whether this exercise was skipped for the session — drives the badge, the
    /// gear menu contents, and the inert/dimmed row rendering below.
    private var isSkipped: Bool {
        exercise.status == .skipped
    }

    /// The effective exercise's `SetTarget` — drives the middle column and captions.
    private var target: SetTarget {
        exercise.effectiveExercise?.target ?? .reps
    }

    /// The effective exercise's `SetLoad` — drives the middle column and captions. Loaded and
    /// bodyweight + weight (issue #430) share the Weight/Reps/RPE layout.
    private var load: SetLoad {
        exercise.effectiveExercise?.load ?? .loaded
    }

    /// The effective exercise's `ExerciseKind` — drives the header icon and tint.
    private var kind: ExerciseKind {
        exercise.effectiveExercise?.kind ?? .mainLift
    }

    var body: some View {
        CapyCard(padding: 12) {
            if isCollapsed {
                collapsedContent
            } else {
                fullContent
            }
        }
        // Issue #543: an answer given before a relaunch comes back (a taken suggestion re-stages
        // its weights on the open sets).
        .task(id: exercise.id) {
            guard let weightStepKg, !isReadOnly else { return }
            model.restoreDailyForm(
                for: exercise, stepKg: weightStepKg, curves: loadCurves,
                plannedWeight: dailyFormPlannedWeight, suggestion: suggestionFor
            )
        }
    }

    /// Issue #511: the day-form suggestion after the first working set — live sessions only,
    /// once per exercise (taken or dismissed retires it, and the answer is kept, issue #543).
    private var dailyForm: DailyForm.Suggestion? {
        guard let weightStepKg, !isReadOnly, !isSkipped,
              exercise.dailyFormDecision == nil,
              !model.dailyFormResolved.contains(exercise.id) else { return nil }
        return DailyForm.suggestion(
            for: exercise, stepKg: weightStepKg, excluding: model.touched, curves: loadCurves,
            plannedWeight: dailyFormPlannedWeight
        )
    }

    /// "Instead of" reads the plan (an explicit row target, else the range mid), never an
    /// athlete's own staged edit — those rows are excluded and keep their value.
    private func dailyFormPlannedWeight(_ set: LoggedSet) -> Double? {
        model.targetWeight(for: set, exercise: exercise) ?? suggestionFor(set)?.mid
    }

    private var fullContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let dailyForm {
                DailyFormHint(
                    suggestion: dailyForm, unit: unit,
                    onTake: {
                        model.applyDailyForm(dailyForm, exercise: exercise, suggestion: suggestionFor)
                        modelContext.saveChanges()
                    },
                    onDismiss: {
                        model.dismissDailyForm(for: exercise)
                        modelContext.saveChanges()
                    }
                )
                .transition(.capyHint(reduceMotion: reduceMotion))
            }
            // Issue #415: a skipped exercise's rows render exactly like read-only ones — no
            // swipe, no touch-and-hold menu — and the whole area is quietly dimmed; the header
            // (badge + gear) stays at full opacity so the card is still clearly there and the
            // skip is still discoverable/reversible.
            VStack(alignment: .leading, spacing: 10) {
                columnCaptions
                ForEach(exercise.sortedLoggedSets) { set in
                    if isReadOnly || isSkipped {
                        setRow(set)
                    } else if set.id == activeSetID {
                        // Only the active row is swipeable (right = open the log sheet, left =
                        // remove). Custom drag gestures are invisible to VoiceOver, so the same two
                        // outcomes are also exposed as named accessibility actions.
                        SwipeableRow(
                            rightSystemImage: "square.and.pencil",
                            rightTint: CapyTheme.accent,
                            rightActionLabel: String(localized: "Log set"),
                            leftActionLabel: String(localized: "Remove set")
                        ) {
                            actions.openLog(set)
                        } onSwipeLeft: { isFullSwipe in
                            actions.deleteSet(set, isFullSwipe)
                        } content: {
                            setRow(set)
                        }
                    } else {
                        // Past/future rows carry no swipe — a touch-and-hold reopens/logs
                        // or removes them instead.
                        setRow(set)
                            .contextMenu { setContextMenu(set) }
                    }
                }
            }
            .opacity(isSkipped ? 0.45 : 1)
            if !isReadOnly && !isSkipped {
                footerRow
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                // The leading name cluster carries the collapse tap in compact mode (issue #298) —
                // the gear stays OUTSIDE it so tapping the gear opens its menu, not a collapse.
                collapseTappable(fullHeaderLeading)
                if !isReadOnly {
                    // Always laid out, only shown on the focused card (issue #563): adding and
                    // removing the 44 pt button on a focus change resized the header mid-fling,
                    // after view-aligned snapping had picked its rest target, so a hard fling
                    // rested the next card ~16 pt under the top edge.
                    exerciseOptionsMenu
                        .opacity(isFocused ? 1 : 0)
                        .allowsHitTesting(isFocused)
                        .accessibilityHidden(!isFocused)
                }
            }
            if exercise.plannedSets == 0 {
                Text("Added at the gym")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !exercise.sortedLoggedSets.isEmpty {
                HStack(alignment: .bottom, spacing: CapyTheme.space12) {
                    setStrip(height: 22)
                    if let exerciseForTrend = exercise.effectiveExercise {
                        ExerciseTrendSparkline(
                            exercise: exerciseForTrend,
                            refreshKey: trendRefreshKey,
                            isLive: isFocused
                        )
                            .frame(width: 72, height: 22)
                    }
                }
            }
        }
    }

    /// Icon + name (with its substitution context menu) + "substituted" badge + a flexible spacer —
    /// the tappable-to-collapse region of the expanded card's header.
    private var fullHeaderLeading: some View {
        HStack(spacing: 8) {
            kindIcon
            nameText
                .contextMenu {
                    if !isReadOnly && !isSkipped {
                        substitutionMenu
                    }
                }
            substitutedBadge
            skippedBadge
            Spacer(minLength: 0)
        }
    }

    // MARK: - Collapsed variant (issue #298)

    /// One header line: kind icon + name, a right-aligned set-progress chip, then the gear. The
    /// whole line except the gear taps to expand; read-only sessions keep the chip but drop the
    /// gear (matching #265's corner rules).
    private var collapsedContent: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                kindIcon
                nameText
                    .lineLimit(1)
                substitutedBadge
                skippedBadge
                Spacer(minLength: 8)
                collapsedProgress
            }
            .contentShape(Rectangle())
            .onTapGesture { onToggleExpand?() }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onToggleExpand?() }
            .accessibilityHint(Text("Expands this exercise"))
            if !isReadOnly {
                exerciseOptionsMenu
            }
        }
    }

    // MARK: - Shared header pieces

    private var kindIcon: some View {
        CapyIconBadge(systemImage: kind.symbolName, tint: kind.tint)
    }

    private var nameText: some View {
        Text(exercise.displayName ?? String(localized: "Choose exercise"))
            .font(.capyCardHeading)
    }

    @ViewBuilder
    private var substitutedBadge: some View {
        if exercise.loggedExercise != nil {
            CapyTag(label: String(localized: "substituted"), tint: .orange)
        }
    }

    /// Issue #415: a quiet capsule marking a skipped exercise, styled like `progressChip` — shown
    /// next to the name in both the full and collapsed headers, and in read-only mode too (a
    /// skipped exercise stays labeled when viewed from History).
    @ViewBuilder
    private var skippedBadge: some View {
        if isSkipped {
            Text("Skipped")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, CapyTheme.space8)
                .padding(.vertical, CapyTheme.space4)
                .background(Capsule().fill(CapyTheme.surfaceRaised))
        }
    }

    /// Wraps the header's leading cluster with the collapse tap in compact mode (`onToggleExpand`
    /// set); outside compact it returns the content untouched, so the standard card's header is
    /// byte-for-byte as before. VoiceOver gets a matching named "Collapse" action.
    @ViewBuilder
    private func collapseTappable(_ content: some View) -> some View {
        if let onToggleExpand {
            content
                .contentShape(Rectangle())
                .onTapGesture { onToggleExpand() }
                .accessibilityAction(named: Text("Collapse")) { onToggleExpand() }
        } else {
            content
        }
    }

    private var substitutionMenu: some View {
        ExerciseSubstitutionItems(exercise: exercise, model: model, substitute: actions.substitute)
    }

    /// Top-right entry point to exercise actions (issue #270) — replaces the old "Set x of y"
    /// counter. On the focused full card, and on every interactive collapsed card in compact mode
    /// (issue #298). Not-skipped content is the name's long-press `substitutionMenu` plus "Add
    /// set" and "Skip exercise" (issue #415, `.destructive`, hidden once the exercise is already
    /// fully logged — nothing left to skip); a skipped card's menu collapses to just "Undo skip"
    /// so the gear stays the one way back. Both lead with "Exercise statistics" (issue #426),
    /// read-only and so offered whatever the exercise's state.
    private var exerciseOptionsMenu: some View {
        Menu {
            ExerciseOptionsMenuItems(exercise: exercise, model: model, actions: actions)
        } label: {
            Image(systemName: "ellipsis")
                .font(.headline)
                .foregroundStyle(.secondary)
                .frame(width: CapyTheme.minTarget, height: CapyTheme.minTarget)
                .background(Color.secondary.opacity(0.12), in: Circle())
        }
        .accessibilityLabel(Text("Exercise options"))
    }

    /// "Suggestion" only when a computed from–to range exists (planned main lifts); otherwise a
    /// single target value captioned for the measurement: "Target weight" (load), "Target reps"
    /// (reps/bodyweight) or "Target time" (time).
    private var targetCaption: LocalizedStringKey {
        if exercise.plannedSets > 0 && suggestion != nil { return "Suggestion" }
        if load.recordsWeight { return "Target weight" }
        if target == .time { return "Target time" }
        return "Target reps"
    }

    /// Weight/Reps/RPE for loaded exercises, Reps/RPE for bodyweight (`.reps`), Time/RPE for
    /// held-duration work (`.time`) — the RPE column is always present (Q4).
    private var columnCaptions: some View {
        HStack(spacing: 8) {
            Text(targetCaption)
                .frame(maxWidth: .infinity, alignment: .leading)
            if load.recordsWeight {
                Text("Weight")
                    .frame(width: SetColumnWidth.weight)
                Text("Reps")
                    .frame(width: SetColumnWidth.reps)
            } else if target == .time {
                // The caption sits flush over the fixed `.time` value cell; the trailing spacer
                // takes the place of the row's always-reserved hold-button slot.
                Text("Time")
                    .frame(width: SetColumnWidth.timeValue)
                Spacer()
                    .frame(width: CapyTheme.minTarget)
            } else {
                // The "BW" marker (weight slot) has no caption; "Reps" sits flush over the reps
                // stepper, mirroring the middle column's [BW | reps] split.
                Spacer()
                    .frame(width: SetColumnWidth.weight)
                Text("Reps")
                    .frame(width: SetColumnWidth.reps)
            }
            Text("RPE")
                .frame(width: SetColumnWidth.rpe)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
    }

    // MARK: - Rows

    private func setRow(_ set: LoggedSet) -> some View {
        // Only a completed row takes the dimmed completed style. A row that can't be logged any
        // more — read-only, or a skipped exercise (issue #415) — never renders `.active` (no ▶︎
        // hold trigger, no swipe target), and its never-completed rows show "—" rather than the
        // set's stored defaults, which would read as performed.
        let isLoggable = !isReadOnly && !isSkipped
        let state = SetRowPresentation.resolve(
            isCompleted: TrainingSessionModel.isCompleted(set),
            isActive: set.id == activeSetID,
            isLoggable: isLoggable
        )
        let showsValues = state.showsPendingValues(
            isTouched: model.touched.contains(set.id), isLoggable: isLoggable
        )
        let rowSuggestion = suggestionFor(set)
        return SetRowView(
            set: set,
            state: state,
            target: target,
            load: load,
            unit: unit,
            displayed: showsValues
                ? model.pendingValues(for: set, exercise: exercise, suggestion: rowSuggestion)
                : nil,
            plannedRange: rowSuggestion,
            plannedWeight: exercise.plannedSets == 0
                ? model.targetWeight(for: set, exercise: exercise)
                : exercise.plan(forSet: set.setIndex).weight,
            previousWeek: model.previousWeekSet(for: set, exercise: exercise),
            isAMRAP: exercise.plannedSets > 0 && exercise.plan(forSet: set.setIndex).isAMRAP(for: target),
            // The ▶︎ trigger only exists on the active `.time` row; it starts the hold and opens
            // the log sheet (all other value editing is inside the sheet now).
            onStartHold: state == .active && target == .time
                ? { actions.startHoldAndLog(set) }
                : nil,
            plannedRPE: exercise.plannedSets > 0 ? exercise.plan(forSet: set.setIndex).rpe : nil,
            onTapRow: isInteractive ? { rowTap(set, showsValues: showsValues) } : nil,
            onTapValues: isInteractive ? { valuesTap(set) } : nil
        )
    }

    /// Rows take taps only in a live, not skipped session (issue #508).
    private var isInteractive: Bool { !isReadOnly && !isSkipped }

    /// Issue #508: tap on the row — log an open set as shown, edit a logged one. A row that
    /// shows "—" (an untouched later set) opens the sheet instead: a tap only ever logs values
    /// the athlete can see.
    private func rowTap(_ set: LoggedSet, showsValues: Bool) {
        if TrainingSessionModel.isCompleted(set) {
            actions.edit(set)
        } else if showsValues {
            actions.quickLog(set)
        } else {
            actions.openLog(set)
        }
    }

    /// Issue #508: tap on a number — change it in the log sheet.
    private func valuesTap(_ set: LoggedSet) {
        if TrainingSessionModel.isCompleted(set) {
            actions.edit(set)
        } else {
            actions.openLog(set)
        }
    }

    /// Touch-and-hold menu for the non-active rows: past/future sets have no swipe, so a
    /// long-press opens the log sheet for an open set / reopens a completed one, or removes it
    /// (via the confirm dialog).
    @ViewBuilder
    private func setContextMenu(_ set: LoggedSet) -> some View {
        if TrainingSessionModel.isCompleted(set) {
            Button {
                actions.reopen(set)
            } label: {
                Label("Reopen set", systemImage: "arrow.uturn.backward")
            }
        } else {
            Button {
                actions.openLog(set)
            } label: {
                Label("Complete set", systemImage: "checkmark.circle")
            }
        }
        Button(role: .destructive) {
            actions.deleteSet(set, false)
        } label: {
            Label("Delete set", systemImage: "trash")
        }
    }

    /// "+ set" ghost row, joined by the undo button while deleted sets can be restored.
    private var footerRow: some View {
        HStack(spacing: 8) {
            addSetRow
            if canUndoDelete {
                undoButton
            }
        }
        .animation(.easeInOut(duration: 0.2), value: canUndoDelete)
    }

    private var undoButton: some View {
        Button(action: actions.undoDelete) {
            Image(systemName: "arrow.uturn.backward")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(CapyTheme.accent)
                .frame(width: 52)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(CapyTheme.accent.opacity(0.35), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Undo delete"))
    }

    private var addSetRow: some View {
        Button(action: actions.addSet) {
            Label("Add set", systemImage: "plus")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(CapyTheme.accent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(CapyTheme.accentTintQuiet)
                )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Set progress (issue #526)

extension ExerciseCardView {
    /// Issue #526: the sets as a profile strip (`CapyStepStrip`) — done purple, the next set white
    /// and breathing, open raised grey; heights follow the logged weight, else the weight the row
    /// shows (its target, else the suggestion's mid — a range-only plan has no plan weight).
    private func setStrip(height: CGFloat) -> some View {
        let sets = exercise.sortedLoggedSets
        let weights = sets.map { set -> Double in
            if TrainingSessionModel.isCompleted(set) { return set.weight }
            return dailyFormPlannedWeight(set) ?? set.weight
        }
        let peak = weights.max() ?? 0
        let steps = sets.enumerated().map { index, set in
            CapyStripStep(
                id: index,
                level: peak > 0 ? weights[index] / peak : 1,
                phase: TrainingSessionModel.isCompleted(set)
                    ? .done
                    : (set.id == activeSetID && isInteractive ? .current : .open)
            )
        }
        let progress = TrainingSessionModel.completedSetProgress(for: exercise)
        return CapyStepStrip(
            steps: steps, height: height,
            accessibilityLabel: Text("\(progress.completed) of \(progress.total) sets completed")
        )
    }

    /// Issue #526: a finished exercise shows a green "Done" tag, one in progress its sets as a
    /// mini strip; before any set is materialized it falls back to the "0/n" chip from the plan.
    @ViewBuilder
    private var collapsedProgress: some View {
        if TrainingSessionModel.isExerciseDone(exercise) && !isSkipped {
            CapyTag(label: String(localized: "Done"), tint: CapyTheme.success)
        } else if exercise.sortedLoggedSets.isEmpty {
            progressChip
        } else {
            setStrip(height: 20)
                .frame(width: 64)
        }
    }

    /// Completed/total sets as a capsule chip, styled like the session header's date/stopwatch
    /// chips (`SessionHeaderView`). "0/n" (from the plan) before any set is materialized.
    private var progressChip: some View {
        let progress = TrainingSessionModel.completedSetProgress(for: exercise)
        return Text("\(progress.completed)/\(progress.total)")
            .font(.capyNum)
            .foregroundStyle(.secondary)
            .padding(.horizontal, CapyTheme.space12)
            .padding(.vertical, CapyTheme.space4)
            .background(Capsule().fill(CapyTheme.surfaceRaised))
            .accessibilityLabel(Text("\(progress.completed) of \(progress.total) sets completed"))
    }
}

extension ExerciseCardView {
    /// Changes whenever a set of this exercise is logged, edited or reopened, so the sparkline
    /// recomputes its history then, and only then (issue #563).
    var trendRefreshKey: Int {
        var hasher = Hasher()
        for set in exercise.sortedLoggedSets where set.completedAt != nil {
            hasher.combine(set.id)
            hasher.combine(set.weight)
            hasher.combine(set.reps)
        }
        return hasher.finalize()
    }
}
