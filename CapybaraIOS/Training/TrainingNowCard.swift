import SwiftUI
import SwiftData
import CapybaraTraining

/// How strongly an exercise carries the accent in the live training view (issue #565): main
/// lifts fully (filled dot, purple set and rest bars), their variations quieter (a ring, paler
/// bars), everything else neutral. No colors per muscle group.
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
        case .mainLift: CapyTheme.accent.opacity(0.65)
        case .variation: CapyTheme.accent.opacity(0.38)
        case .neutral: Color.primary.opacity(0.32)
        }
    }

    /// The running rest's bar.
    var restFill: AnyShapeStyle {
        switch self {
        case .mainLift: AnyShapeStyle(CapyTheme.gradient)
        case .variation: AnyShapeStyle(CapyTheme.accent.opacity(0.55))
        case .neutral: AnyShapeStyle(Color.primary.opacity(0.45))
        }
    }

    /// The exercise name above the big numbers.
    var nameColor: Color {
        switch self {
        case .mainLift: CapyTheme.accent
        case .variation: CapyTheme.accent.opacity(0.75)
        case .neutral: Color.secondary
        }
    }
}

/// The accent mark in front of an exercise name: a filled dot for a main lift, a ring for a
/// variation, an empty slot (keeps names aligned) for everything else.
struct ExerciseAccentDot: View {
    let accent: ExerciseAccent
    /// A soft glow, only on the current exercise.
    var glows = false

    var body: some View {
        Group {
            switch accent {
            case .mainLift:
                Circle()
                    .fill(CapyTheme.accent)
                    .shadow(color: glows ? CapyTheme.accent.opacity(0.7) : .clear, radius: 4)
            case .variation:
                Circle()
                    .strokeBorder(CapyTheme.accent.opacity(0.75), lineWidth: 1.5)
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
    /// Destructive entries call into the host, which confirms first.
    let actions: ExerciseCardActions
    let backTo: TrainingBackTo?
    /// The athlete's global weight step (kg) for the day-form hint; nil hides it.
    var weightStepKg: Double?

    @ScaledMetric(relativeTo: .largeTitle) private var heroSize: CGFloat = RideTypography.heroSize
    /// Issue #606: the set bar the athlete tapped; its values show in a line below the strip
    /// until the same bar is tapped again.
    @State private var selectedSetID: UUID?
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
        // Issue #543: an answer given before a relaunch comes back (a taken suggestion re-stages
        // its weights on the open sets).
        .task(id: exercise.id) {
            guard let weightStepKg, !isSkipped else { return }
            model.restoreDailyForm(
                for: exercise, stepKg: weightStepKg, curves: loadCurves,
                plannedWeight: plannedWeight, suggestion: suggestionFor
            )
        }
    }

    // MARK: - Header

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
                exercise: exercise, model: model, actions: actions, includesUndoDelete: true
            )
        } label: {
            HStack(spacing: CapyTheme.space8) {
                ExerciseAccentDot(accent: accent, glows: true)
                Text(name)
                    .capyOverline()
                    .foregroundStyle(accent.nameColor)
                    .lineLimit(1)
                Spacer(minLength: CapyTheme.space8)
                Text(progressText)
                    .capyOverline()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Image(systemName: "ellipsis")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
            .frame(minHeight: CapyTheme.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(name), \(progressText)"))
        .accessibilityHint(Text("Exercise options"))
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
                            .font(.capyBody)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Change weight, reps and RPE"))
        } else {
            Text(statusTitle)
                .font(.system(.title, design: .rounded, weight: .bold))
                .foregroundStyle(.secondary)
        }
    }

    private var statusTitle: String {
        if isSkipped { return String(localized: "Skipped") }
        if exercise.sortedLoggedSets.isEmpty { return String(localized: "No sets yet") }
        return String(localized: "All sets logged")
    }

    private var heroFont: Font {
        .system(size: heroSize, weight: .bold, design: .rounded).monospacedDigit()
    }

    /// "122.5 kg × 5", "+10 kg × 8", "12 reps" or "0:45".
    private func heroValues(_ values: TrainingSessionModel.PendingSet) -> some View {
        let weight = values.weight ?? 0
        let showsWeight = target != .time && load.recordsWeight && weight > 0
        return HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
            if target == .time {
                Text(IOSFormat.hold(values.durationSeconds ?? 0))
                    .font(heroFont)
            } else {
                if showsWeight {
                    Text(load.isAddedWeight
                        ? IOSFormat.addedWeight(weight, unit: unit)
                        : IOSFormat.weight(weight, unit: unit))
                        .font(heroFont)
                    Text(unit.unitLabel)
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Text(verbatim: "×")
                        .font(.system(size: heroSize * 0.55, weight: .semibold, design: .rounded))
                        .foregroundStyle(.tertiary)
                }
                Text(values.reps, format: .number)
                    .font(heroFont)
                if !showsWeight {
                    Text("reps")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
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
        if exercise.plannedSets > 0 {
            let plan = exercise.plan(forSet: set.setIndex)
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

    /// The day-form suggestion after the first working set, once per exercise (taken or
    /// dismissed retires it, and the answer is kept, issue #543).
    private var dailyForm: DailyForm.Suggestion? {
        guard let weightStepKg, !isSkipped,
              exercise.dailyFormDecision == nil,
              !model.dailyFormResolved.contains(exercise.id) else { return nil }
        return DailyForm.suggestion(
            for: exercise, stepKg: weightStepKg, excluding: model.touched, curves: loadCurves,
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
    /// planned one; logged sets in the exercise's accent, the next set white and breathing,
    /// later sets raised grey. A tap on a bar folds out that set's values and actions below the
    /// strip (issue #606); a second tap on it folds them away.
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
        .frame(height: 28, alignment: .bottom)
    }

    @ViewBuilder
    private func setBar(_ set: LoggedSet, number: Int, level: Double) -> some View {
        let isDone = TrainingSessionModel.isCompleted(set)
        let isCurrent = set.id == activeSet?.id
        let fill = isDone ? accent.doneFill : (isCurrent ? Color.primary : CapyTheme.surfaceRaised)
        let height: CGFloat = isCurrent ? 28 : (isDone ? CGFloat(max(8, 28 * level)) : 18)
        let isSelected = set.id == selectedSetID
        let bar = RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(fill)
            .frame(height: height)
            .capyBreathe(isCurrent && !isSelected)
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.85), lineWidth: 1.5)
                        .padding(-3)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            // Review L40: 8 pt more to hit above and below, without moving the row.
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .padding(.vertical, -8)
        Button {
            withAnimation(reduceMotion ? nil : CapyTheme.Motion.tap) {
                selectedSetID = isSelected ? nil : set.id
            }
        } label: {
            bar
        }
        .buttonStyle(.plain)
        .accessibilityLabel(setLabel(set, number: number, isDone: isDone))
        .accessibilityHint(Text(isSelected ? "Hides this set's values" : "Shows this set's values"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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
                .foregroundStyle(.secondary)
            Text(verbatim: detailValues(set, isDone: isDone))
                .fontWeight(isDone ? .semibold : .regular)
                .foregroundStyle(isDone ? Color.primary : Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: CapyTheme.space4)
            if !isSkipped {
                Button {
                    if isDone { actions.edit(set) } else { actions.openLog(set) }
                } label: {
                    Text(isDone ? "Edit" : "Log")
                        .fontWeight(.semibold)
                        .foregroundStyle(CapyTheme.accent)
                        .frame(minHeight: CapyTheme.minTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Menu {
                    setMenu(set, isDone: isDone)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: CapyTheme.minTarget, height: CapyTheme.minTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Set options"))
            }
        }
        .font(.capyBody.monospacedDigit())
        .padding(.leading, CapyTheme.space12)
        .background(
            RoundedRectangle(cornerRadius: CapyTheme.radiusControl, style: .continuous)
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
            parts.append(String(localized: "\(values.reps) reps"))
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
            actions.deleteSet(set, false)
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
        return Text("Set \(number), \(set.reps) reps")
    }

    // MARK: - Back to

    private func backLine(_ backTo: TrainingBackTo) -> some View {
        Button(action: backTo.select) {
            HStack(spacing: CapyTheme.space8) {
                Text("Back to \(Text(backTo.name).foregroundStyle(.primary).fontWeight(.semibold)) · \(backTo.detail)")
                    .font(.capyBody)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: CapyTheme.space8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .frame(minHeight: CapyTheme.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
