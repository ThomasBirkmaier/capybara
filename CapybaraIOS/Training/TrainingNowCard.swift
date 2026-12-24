import SwiftUI
import SwiftData
import CapybaraTraining

/// How strongly an exercise carries the strength color in the live training view (issues #565,
/// #957): main lifts fully (filled dot, the fuller set bars), their variations quieter (a ring,
/// paler bars), everything else grey. Sets are strength data, so their color is `strength`, never
/// the accent (design language §1.3). No colors per muscle group.
enum ExerciseAccent {
    case mainLift, variation, neutral

    init(_ kind: ExerciseKind?) {
        switch kind ?? .accessory {
        case .mainLift: self = .mainLift
        case .variation: self = .variation
        default: self = .neutral
        }
    }

    /// A logged set's bar.
    var doneFill: Color {
        switch self {
        case .mainLift: CapyStrip.doneFill
        case .variation: CapyTheme.strength.opacity(0.35)
        case .neutral: CapyTheme.muted.opacity(0.45)
        }
    }
}

/// The strength mark in front of an exercise name: a filled dot for a main lift, a ring for a
/// variation, an empty slot (keeps names aligned) for everything else.
struct ExerciseAccentDot: View {
    let accent: ExerciseAccent
    /// Formerly a soft glow on the current exercise; no glow anywhere since #803 and #956, so the
    /// flag is kept for its call sites only.
    var glows = false

    var body: some View {
        Group {
            switch accent {
            case .mainLift:
                Circle()
                    .fill(CapyTheme.strength)
            case .variation:
                Circle()
                    .strokeBorder(CapyTheme.strength.opacity(0.75), lineWidth: 1.5)
            case .neutral:
                Color.clear
            }
        }
        .frame(width: 7, height: 7)
        .accessibilityHidden(true)
    }
}

/// "Back to Squat · Set 3": the exercise the athlete left while it was still open.
struct TrainingBackTo {
    let name: String
    let detail: String
    let select: () -> Void
}

/// The current exercise of the live training view (issue #565), in the language of the ride's
/// interval card: name and "Set n of m" as a quiet overline (a tap opens the exercise actions),
/// the next set's values in hero digits (a tap opens the log sheet), target RPE and suggestion
/// in one quiet line, the sets as a profile strip (a tap on a bar opens that set's actions), the
/// day-form hint (issue #511) and "Back to …". No controls are drawn; the one button sits at the
/// bottom of the screen.
struct TrainingNowCard: View {
    let exercise: PlannedExercise
    let model: TrainingSessionModel
    let unit: UnitSystem
    /// Per-set suggestion range (top set/backoff plans give each set its own).
    let suggestionFor: (LoggedSet) -> WeightSuggestion.Range?
    /// The 1RM the planned weights derive from; the day-form hint (issue #1091) reads the day's
    /// level against it. nil hides the hint.
    let plannedOneRM: Double?
    /// Destructive entries call into the host, which confirms first.
    let actions: ExerciseCardActions
    let backTo: TrainingBackTo?
    /// The athlete's global weight step (kg) for the day-form hint; nil hides it.
    var weightStepKg: Double?

    @ScaledMetric(relativeTo: .largeTitle) private var heroSize: CGFloat = CapyType.heroCompactSize
    /// Half the cap height of the exercise's name (17 pt headline: 12 pt caps).
    @ScaledMetric(relativeTo: .headline) private var capMiddle: CGFloat = 6
    /// Issue #606: the set bar the athlete tapped; its values show in a line below the strip
    /// until the same bar is tapped again.
    @State private var selectedSetID: UUID?
    /// Issue #1095: the questions this card asks at its own menus before it skips the exercise,
    /// removes it, or deletes a set. The name is kept up front: the dialog re-renders while it
    /// closes, after a removed exercise is already gone.
    @State private var asksSkip = false
    @State private var removalName: String?
    @State private var setToDelete: (set: LoggedSet, number: Int)?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Issue #734: the athlete's load curves, set by the session screen.
    @Environment(\.loadCurves) private var loadCurves
    @Environment(\.modelContext) private var modelContext

    private var accent: ExerciseAccent { ExerciseAccent(exercise.effectiveExercise?.kind) }
    private var target: SetTarget { exercise.effectiveExercise?.target ?? .reps }
    private var load: SetLoad { exercise.effectiveExercise?.load ?? .loaded }
    private var isSkipped: Bool { exercise.status == .skipped }
    /// The set "Set done" logs next; nil once everything is logged or the exercise is skipped.
    private var activeSet: LoggedSet? {
        isSkipped ? nil : TrainingSessionModel.activeSet(in: exercise)
    }
    private var name: String {
        exercise.displayName ?? String(localized: "Choose exercise")
    }

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space16) {
                header
                hero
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
                if !exercise.sortedLoggedSets.isEmpty {
                    VStack(alignment: .leading, spacing: CapyTheme.space8) {
                        setBars
                            // Issue #1095: asked at the strip, which stays while the set's line folds away.
                            .confirmationDialog(
                                Text("Delete set \(setToDelete?.number ?? 0)?"),
                                isPresented: Binding(
                                    get: { setToDelete != nil }, set: { if !$0 { setToDelete = nil } }
                                ),
                                titleVisibility: .visible
                            ) {
                                Button("Delete", role: .destructive) {
                                    CapyHaptics.play(.deleteConfirmed)
                                    if let pending = setToDelete { actions.deleteSet(pending.set, false) }
                                    setToDelete = nil
                                }
                            }
                        if let selected = selectedSet {
                            setDetail(selected)
                                .transition(.capyHint(reduceMotion: reduceMotion))
                        }
                    }
                }
                if let backTo {
                    backLine(backTo)
                }
            }
        }
    }

    // MARK: - Hero

    @ViewBuilder
    private var hero: some View {
        if let activeSet {
            let values = model.pendingValues(
                for: activeSet, exercise: exercise, suggestion: suggestionFor(activeSet)
            )
            Button {
                actions.openLog(activeSet)
            } label: {
                VStack(alignment: .leading, spacing: CapyTheme.space8) {
                    heroValues(values)
                    if let quiet = quietLine(activeSet) {
                        Text(quiet)
                            .font(.capyRowSubtitle)
                            .foregroundStyle(CapyTheme.muted)
                    }
                    if let lastWeek = lastWeekLine(activeSet) {
                        HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space4) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.capyCaption)
                                .accessibilityHidden(true)
                            Text(lastWeek)
                        }
                        .font(.capyRowSubtitle)
                        .foregroundStyle(CapyTheme.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.capyPress)
            .accessibilityHint(Text("Change weight, reps and RPE"))
        } else {
            Text(statusTitle)
                .font(.system(.title, weight: .semibold))
                .foregroundStyle(CapyTheme.muted)
        }
    }

    private var statusTitle: String {
        if isSkipped { return String(localized: "Skipped") }
        if exercise.sortedLoggedSets.isEmpty { return String(localized: "No sets yet") }
        return String(localized: "All sets logged")
    }

    /// The set in focus is a hero number (§3): SF Pro Expanded, unit small and muted.
    private var heroValueSize: CapyValueSize { .hero(size: CapyType.heroCompactSize) }

    /// "122.5 kg × 5", "+10 kg × 8", "12 reps" or "0:45".
    private func heroValues(_ values: TrainingSessionModel.PendingSet) -> some View {
        let weight = values.weight ?? 0
        let showsWeight = target != .time && load.recordsWeight && weight > 0
        return HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
            if target == .time {
                ValueUnitText(IOSFormat.hold(values.durationSeconds ?? 0), size: heroValueSize)
            } else {
                if showsWeight {
                    ValueUnitText(
                        load.isAddedWeight
                            ? IOSFormat.addedWeight(weight, unit: unit)
                            : IOSFormat.weight(weight, unit: unit),
                        unit: unit.unitLabel, size: heroValueSize
                    )
                    Text(verbatim: "×")
                        // A symbol or label sized to its fixed frame, not to the text around it.
                        // swiftlint:disable:next fixed_font_size
                        .font(.system(size: heroSize * 0.55))
                        .foregroundStyle(CapyTheme.faint)
                }
                ValueUnitText(
                    values.reps.formatted(),
                    unit: showsWeight ? nil : CountCaption.reps(values.reps),
                    size: heroValueSize
                )
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .capyNumericText()
        .animation(reduceMotion ? nil : CapyTheme.Motion.tap, value: values)
    }

    /// "AMRAP · RPE 8 · Suggestion 120–125 kg" — whatever of it the plan has.
    private func quietLine(_ set: LoggedSet) -> String? {
        var parts: [String] = []
        // Review 28: a set added beyond the plan has no plan line of its own.
        if let plan = exercise.displayedPlan(for: set) {
            if plan.isAMRAP(for: target) {
                parts.append(String(localized: "AMRAP"))
            }
            if plan.rpe > 0 {
                parts.append(String(localized: "RPE \(IOSFormat.rpe(plan.rpe))"))
            }
        }
        if load.recordsWeight, !load.isAddedWeight, let range = suggestionFor(set) {
            let min = IOSFormat.weight(range.min, unit: unit)
            let max = IOSFormat.weight(range.max, unit: unit)
            parts.append(String(localized: "Suggestion \(min)–\(max) \(unit.unitLabel)"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: - Day form (issue #511)

    /// The day-form suggestion after the sets logged so far (issue #1091): read again after
    /// every set, quiet while it matches what the open sets show, and gone for the rest of the
    /// exercise once dismissed (the answer is kept, issue #543).
    private var dailyForm: DailyForm.Suggestion? {
        guard let weightStepKg else { return nil }
        return model.dailyForm(
            for: exercise, oneRM: plannedOneRM, stepKg: weightStepKg, curves: loadCurves,
            plannedWeight: plannedWeight
        )
    }

    /// The plan's weight for a set (an explicit row target, else the range mid), never an
    /// athlete's own staged edit.
    private func plannedWeight(_ set: LoggedSet) -> Double? {
        model.targetWeight(for: set, exercise: exercise) ?? suggestionFor(set)?.mid
    }

    // MARK: - Set bars

    /// The sets as a profile strip like the ride's: height follows the logged weight, else the
    /// planned one; logged sets in the strength color by the exercise's rank, the next set in
    /// `ink`, later sets low and raised grey (issue #957: flatter, squarer bars). A
    /// tap on a bar folds out that set's values and actions below the strip (issue #606); a
    /// second tap on it folds them away.
    private var setBars: some View {
        let sets = exercise.sortedLoggedSets
        let weights = sets.map { set -> Double in
            TrainingSessionModel.isCompleted(set) ? set.weight : (plannedWeight(set) ?? set.weight)
        }
        let peak = weights.max() ?? 0
        return HStack(alignment: .bottom, spacing: CapyTheme.space4) {
            ForEach(Array(sets.enumerated()), id: \.element.id) { index, set in
                setBar(set, number: index + 1, level: peak > 0 ? weights[index] / peak : 1)
            }
        }
        .frame(height: Self.barHeight, alignment: .bottom)
        // Issue #1092: picking or letting go of a set's bar clicks, as a picker does.
        .capyHaptic(.toggle, trigger: selectedSetID)
    }

    /// The strip's height: the next set stands this tall, a later one `laterBarHeight`.
    private static let barHeight: CGFloat = 14
    private static let laterBarHeight: CGFloat = 6
    /// Extra hit room above and below each bar, so a bar is a 44 pt target without a taller row.
    private static let barHitSlop: CGFloat = 15

    @ViewBuilder
    private func setBar(_ set: LoggedSet, number: Int, level: Double) -> some View {
        let isDone = TrainingSessionModel.isCompleted(set)
        let isCurrent = set.id == activeSet?.id
        let height: CGFloat = isCurrent
            ? Self.barHeight
            : (isDone ? CGFloat(max(Self.laterBarHeight, Self.barHeight * level)) : Self.laterBarHeight)
        let isSelected = set.id == selectedSetID
        let bar = setBarFill(isDone: isDone, isCurrent: isCurrent)
            .frame(height: height)
            // Issue #961: a saved set's bar settles to its height and the next one rises with the
            // one spring (no movement under Reduce Motion).
            .animation(
                reduceMotion ? nil : CapyTheme.Motion.move, value: Self.barPhase(isDone: isDone, isCurrent: isCurrent)
            )
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(CapyTheme.ink.opacity(0.85), lineWidth: 1.5)
                        .padding(-3)
                }
            }
            // Issue #1092: the picked bar lifts a little, like a thing taken out of a row.
            .offset(y: isSelected && !reduceMotion ? -2 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            // Review L40: more to hit above and below, without moving the row.
            .padding(.vertical, Self.barHitSlop)
            .contentShape(Rectangle())
            .padding(.vertical, -Self.barHitSlop)
        Button {
            withAnimation(reduceMotion ? nil : CapyTheme.Motion.tap) {
                selectedSetID = isSelected ? nil : set.id
            }
        } label: {
            bar
        }
        .buttonStyle(.capyPress)
        .accessibilityLabel(setLabel(set, number: number, isDone: isDone))
        .accessibilityHint(Text(isSelected ? "Hides this set's values" : "Shows this set's values"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Issue #961: a saved set fills its bar. The strength fill grows up from the bar's foot
    /// with the one spring while the "next" ink fades; Reduce Motion fades the fill in instead.
    private func setBarFill(isDone: Bool, isCurrent: Bool) -> some View {
        let phase = Self.barPhase(isDone: isDone, isCurrent: isCurrent)
        return ZStack(alignment: .bottom) {
            CapyStrip.barShape
                .fill(isDone ? Color.clear : (isCurrent ? CapyTheme.ink : CapyTheme.surfaceRaised))
            CapyStrip.barShape
                .fill(accent.doneFill)
                .scaleEffect(x: 1, y: isDone || reduceMotion ? 1 : 0.001, anchor: .bottom)
                .opacity(isDone ? 1 : 0)
        }
        .animation(CapyTheme.Motion.move(reduceMotion: reduceMotion), value: phase)
    }

    /// Open, next or logged, the state a bar's motion answers to.
    private static func barPhase(isDone: Bool, isCurrent: Bool) -> Int {
        isDone ? 2 : (isCurrent ? 1 : 0)
    }

    /// The tapped set, while it still exists (a deleted set folds the line away by itself).
    private var selectedSet: LoggedSet? {
        guard let selectedSetID else { return nil }
        return exercise.sortedLoggedSets.first { $0.id == selectedSetID }
    }

    /// "Set 2 · 122.5 kg × 5 · RPE 7.5" with Edit (logged) or Log (open) and the other set
    /// actions in a menu. An open set shows its staged values, quieter.
    private func setDetail(_ set: LoggedSet) -> some View {
        let isDone = TrainingSessionModel.isCompleted(set)
        let number = (exercise.sortedLoggedSets.firstIndex { $0.id == set.id } ?? 0) + 1
        return HStack(spacing: CapyTheme.space8) {
            Text("Set \(number)")
                .fontWeight(.semibold)
                .foregroundStyle(CapyTheme.muted)
            Text(verbatim: detailValues(set, isDone: isDone))
                .fontWeight(isDone ? .semibold : .regular)
                .foregroundStyle(isDone ? CapyTheme.ink : CapyTheme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: CapyTheme.space4)
            if !isSkipped {
                Button {
                    if isDone { actions.edit(set) } else { actions.openLog(set) }
                } label: {
                    Text(isDone ? "Edit" : "Log")
                        .fontWeight(.semibold)
                        .foregroundStyle(CapyTheme.accentText)
                        .frame(minHeight: CapyTheme.minTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.capyPress)
                Menu {
                    setMenu(set, isDone: isDone)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.capyCaption.weight(.semibold))
                        .foregroundStyle(CapyTheme.muted)
                        .frame(width: CapyTheme.minTarget, height: CapyTheme.minTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.capyPress)
                .accessibilityLabel(Text("Set options"))
            }
        }
        .font(.capyRowTitle.monospacedDigit())
        .padding(.leading, CapyTheme.space12)
        // A tile on the card: radius 10 (§4).
        .background(
            RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous)
                .fill(CapyTheme.surfaceRaised)
        )
        .accessibilityElement(children: .contain)
    }

    /// "122.5 kg × 5 · RPE 7.5", "+10 kg × 8", "12 reps" or "0:45 · RPE 8": the logged values,
    /// or for an open set the values staged for it.
    private func detailValues(_ set: LoggedSet, isDone: Bool) -> String {
        let values = isDone
            ? TrainingSessionModel.PendingSet(
                weight: set.weight, reps: set.reps, rpe: set.rpe ?? 0, durationSeconds: set.durationSeconds
            )
            : model.pendingValues(for: set, exercise: exercise, suggestion: suggestionFor(set))
        var parts: [String] = []
        if target == .time {
            parts.append(IOSFormat.hold(values.durationSeconds ?? 0))
        } else if load.recordsWeight, let weight = values.weight, weight > 0 || load.isAddedWeight {
            let text = load.isAddedWeight
                ? IOSFormat.addedWeight(weight, unit: unit)
                : IOSFormat.weight(weight, unit: unit)
            parts.append("\(text) \(unit.unitLabel) × \(values.reps)")
        } else {
            parts.append(CountText.reps(values.reps))
        }
        if values.rpe > 0 {
            parts.append(String(localized: "RPE \(IOSFormat.rpe(values.rpe))"))
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func setMenu(_ set: LoggedSet, isDone: Bool) -> some View {
        if isDone {
            Button {
                actions.edit(set)
            } label: {
                Label("Edit set", systemImage: "square.and.pencil")
            }
            Button {
                actions.reopen(set)
            } label: {
                Label("Reopen set", systemImage: "arrow.uturn.backward")
            }
        } else {
            Button {
                actions.openLog(set)
            } label: {
                Label("Log set", systemImage: "square.and.pencil")
            }
        }
        Button(role: .destructive) {
            confirmingActions.deleteSet(set, false)
        } label: {
            Label("Delete set", systemImage: "trash")
        }
    }

    private func setLabel(_ set: LoggedSet, number: Int, isDone: Bool) -> Text {
        guard isDone else { return Text("Set \(number), open") }
        if target == .time {
            return Text("Set \(number), \(IOSFormat.hold(set.durationSeconds ?? 0))")
        }
        if load.recordsWeight, set.weight > 0 {
            let weight = load.isAddedWeight
                ? IOSFormat.addedWeight(set.weight, unit: unit)
                : IOSFormat.weight(set.weight, unit: unit)
            return Text("Set \(number), \(weight) \(unit.unitLabel) × \(set.reps)")
        }
        return Text("Set \(number), \(CountText.reps(set.reps))")
    }

    // MARK: - Back to

    private func backLine(_ backTo: TrainingBackTo) -> some View {
        Button(action: backTo.select) {
            let name = Text(backTo.name).foregroundStyle(CapyTheme.ink).fontWeight(.semibold)
            HStack(spacing: CapyTheme.space8) {
                Text("Back to \(name) · \(backTo.detail)")
                    .font(.capyRowTitle)
                    .foregroundStyle(CapyTheme.muted)
                    .lineLimit(1)
                Spacer(minLength: CapyTheme.space8)
                CapyRowChevron()
            }
            .frame(minHeight: CapyTheme.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.capyPress)
    }
}

// MARK: - Header (issue #1095), outside the struct so its body stays within the lint limit

extension TrainingNowCard {
    private var progressText: String {
        if isSkipped { return String(localized: "Skipped") }
        if TrainingSessionModel.isExerciseDone(exercise) { return String(localized: "Done") }
        guard let progress = TrainingSessionModel.setProgress(for: exercise) else {
            return String(localized: "No sets yet")
        }
        return String(localized: "Set \(progress.current) of \(progress.total)")
    }

    private var header: some View {
        Menu {
            ExerciseOptionsMenuItems(
                exercise: exercise, model: model, actions: confirmingActions, includesUndoDelete: true
            )
        } label: {
            headerLabel
                .frame(minHeight: CapyTheme.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.capyPress)
        .accessibilityLabel(Text("\(name), \(progressText)"))
        .accessibilityHint(Text("Exercise options"))
        .confirmationDialog(Text("Skip \(name)?"), isPresented: $asksSkip, titleVisibility: .visible) {
            Button("Skip", role: .destructive) { actions.skip() }
        } message: {
            Text("Logged sets are kept; undo it from this menu.")
        }
        .confirmationDialog(
            Text("Remove \(removalName ?? name)?"),
            isPresented: Binding(get: { removalName != nil }, set: { if !$0 { removalName = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                // The name stays until the dialog has closed: it re-renders after the exercise is gone.
                CapyHaptics.play(.deleteConfirmed)
                actions.remove()
            }
        } message: {
            Text("It was added in this session and has no logged sets.")
        }
    }

    /// Name and "Set 1 of 3" side by side; at the accessibility sizes the name wraps and the set
    /// stands under it, so neither is cut to "Bench…" or "Set 1 of…" (issue #1095).
    @ViewBuilder
    private var headerLabel: some View {
        if dynamicTypeSize.isAccessibilitySize {
            HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                VStack(alignment: .leading, spacing: CapyTheme.space4) {
                    HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                        onNameLine(ExerciseAccentDot(accent: accent, glows: true))
                        headerName
                    }
                    headerProgress
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                onNameLine(headerMenuMark)
            }
        } else {
            HStack(spacing: CapyTheme.space8) {
                ExerciseAccentDot(accent: accent, glows: true)
                headerName
                Spacer(minLength: CapyTheme.space8)
                headerProgress
                headerMenuMark
            }
        }
    }

    /// Puts a mark on the middle of the name's first line, however many lines the name takes.
    private func onNameLine(_ mark: some View) -> some View {
        let lift = capMiddle
        return mark.alignmentGuide(.firstTextBaseline) { dimension in dimension[VerticalAlignment.center] + lift }
    }

    private var headerName: some View {
        Text(name)
            .font(.capyCardTitle)
            .foregroundStyle(CapyTheme.ink)
            .capySingleLine(wrapsTo: 3)
            .multilineTextAlignment(.leading)
    }

    private var headerProgress: some View {
        Text(progressText)
            .font(.capyRowSubtitle)
            .foregroundStyle(CapyTheme.muted)
            .capySingleLine(wrapsTo: 2)
    }

    private var headerMenuMark: some View {
        Image(systemName: "ellipsis")
            .font(.capyCaption.weight(.semibold))
            .foregroundStyle(CapyTheme.muted)
    }

    /// The host's actions, with skip, remove and a set's delete asked first, here (issue #1095).
    private var confirmingActions: ExerciseCardActions {
        ExerciseCardActions(
            openLog: actions.openLog,
            reopen: actions.reopen,
            deleteSet: { set, _ in
                let number = (exercise.sortedLoggedSets.firstIndex { $0.id == set.id } ?? 0) + 1
                setToDelete = (set, number)
            },
            addSet: actions.addSet,
            undoDelete: actions.undoDelete,
            substitute: actions.substitute,
            startHoldAndLog: actions.startHoldAndLog,
            skip: { asksSkip = true },
            unskip: actions.unskip,
            showStatistics: actions.showStatistics,
            remove: { removalName = name },
            quickLog: actions.quickLog,
            edit: actions.edit
        )
    }
}

// The last-week line, outside the struct so its body stays within the lint limit.
extension TrainingNowCard {
    /// "Last week 120 kg × 5 · RPE 8", "Last week 12 reps", "Last week 0:45 · RPE 9": the same
    /// set on the same day of the week before, a quiet reference (SR-115378); nil in a block's
    /// first week, for a set added this week or one skipped last week.
    private func lastWeekLine(_ set: LoggedSet) -> String? {
        guard let last = model.previousWeekSet(for: set, exercise: exercise) else { return nil }
        var parts: [String] = []
        if target == .time {
            if let seconds = last.durationSeconds { parts.append(IOSFormat.hold(seconds)) }
        } else if let reps = last.reps {
            if load.recordsWeight, let weight = last.weight {
                let shown = load.isAddedWeight
                    ? IOSFormat.addedWeight(weight, unit: unit)
                    : IOSFormat.weight(weight, unit: unit)
                parts.append("\(shown) \(unit.unitLabel) × \(reps)")
            } else {
                parts.append(CountText.reps(reps))
            }
        }
        if let rpe = last.rpe, rpe > 0 {
            parts.append(String(localized: "RPE \(IOSFormat.rpe(rpe))"))
        }
        guard !parts.isEmpty else { return nil }
        return String(localized: "Last week \(parts.joined(separator: " · "))")
    }
}
