import SwiftUI
import SwiftData
import CapybaraTraining

/// The set-logging half sheet (issue #199): all set-value editing and the `.time` hold countdown
/// live here, so the cards stay calm display-only surfaces. Since issue #606 "Set done" opens it
/// for every set, weight, reps and RPE sit on three wheels, and only "Save set" logs the set, so
/// a tap never logs values the athlete hasn't seen. Chrome mirrors `OptionPickerSheet` (detent +
/// drag indicator, Cancel toolbar item, CapyTheme).
///
/// The wheels (`SnapWheel`, live review K-1) drive `TrainingSessionModel` directly (staged in
/// `model.pending`, committed by the store on Save); `onConfirm` runs the screen's existing `toggleCompleted` path, which starts the
/// rest, then always dismisses the sheet. A resulting 1RM celebration renders at the screen
/// level once the sheet has closed (`TrainingSessionScreen`'s overlay).
struct SetLogSheet: View {
    let set: LoggedSet
    let exercise: PlannedExercise
    let model: TrainingSessionModel
    /// What the sheet edits — the effective exercise's `SetTarget`.
    let target: SetTarget
    /// The effective exercise's `SetLoad` — gates the weight cell (loaded, or bodyweight + weight
    /// whose weight shows as "+N", issue #430).
    let load: SetLoad
    let unit: UnitSystem
    /// The athlete's global weight step (kg) from the settings. The sheet steps with the
    /// exercise's own step when it has one (`weightStepKg`, issue #510).
    let globalWeightStepKg: Double
    let suggestion: WeightSuggestion.Range?
    /// "Set x of y" for this set's exercise; nil hides it.
    let setProgress: (current: Int, total: Int)?
    /// Non-nil ⇒ this set's hold is counting down right now — the live countdown replaces the
    /// editable duration cell and Confirm banks the elapsed time.
    let holdCountdown: HoldCountdown?
    /// ▶︎ — starts the hold for this `.time` set (seeds `activeHold` on the screen).
    let onStartHold: () -> Void
    /// ⏹ — cancels the running hold, back to the editable target (logs nothing).
    let onStopHold: () -> Void
    /// Commit: runs the screen's `toggleCompleted`, then dismisses the sheet.
    let onConfirm: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Issue #606: the typed-weight prompt for a value off the wheel's plate grid.
    @State private var typesWeight = false
    @State private var typedWeight = ""
    /// Live review K-1: wheels still turning; Save waits until they have settled.
    @State private var weightMoving = false
    @State private var repsMoving = false
    @State private var rpeMoving = false
    @Environment(\.modelContext) private var modelContext

    /// The working-weight step this sheet's arrows use: the effective exercise's own step, else
    /// the global one (issue #510).
    private var weightStepKg: Double {
        exercise.effectiveExercise?.resolvedWeightStepKg(global: globalWeightStepKg) ?? globalWeightStepKg
    }

    private var pending: TrainingSessionModel.PendingSet {
        model.pendingValues(for: set, exercise: exercise, suggestion: suggestion)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: CapyTheme.space24) {
                if let setProgress {
                    Text("Set \(setProgress.current) of \(setProgress.total)")
                        .font(.capyRowSubtitle)
                        .foregroundStyle(CapyTheme.muted)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                VStack(spacing: CapyTheme.space4) {
                    editor
                    weightToolsRow
                }
                Spacer(minLength: 0)
                confirmButton
            }
            .padding(CapyTheme.space20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(CapyTheme.background)
            .navigationTitle(exercise.displayName ?? String(localized: "Log set"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        // Issue #606: the wheels need more room than the old value cells.
        // At the accessibility sizes the editor doesn't fit the smaller detent (#698).
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.fraction(0.65), .large])
        .presentationDragIndicator(.visible)
        // Issue #909: a wheel resting on its first row is a scroll view at its top edge, and by
        // default iOS hands an upward drag there to the sheet (resize), so the wheel stuck. Drags
        // in the content always turn the wheels; the grabber still resizes the sheet.
        .presentationContentInteraction(.scrolls)
    }

    // MARK: - Editor

    @ViewBuilder
    private var editor: some View {
        if target == .time {
            timeEditor
        } else {
            VStack(spacing: CapyTheme.space12) {
                // Gym-added exercises (no plan) carry an editable per-set target weight; planned
                // sets take their target from the plan and hide it here.
                if exercise.plannedSets == 0 && load.recordsWeight { targetColumn }
                wheels
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// "+10" for a bodyweight + weight set (always signed, "+0" when none), plain "100" otherwise.
    private func formattedWeight(_ kilograms: Double) -> String {
        load.isAddedWeight
            ? IOSFormat.addedWeight(kilograms, unit: unit)
            : IOSFormat.weight(kilograms, unit: unit)
    }

    // MARK: - Wheels (issue #606)

    /// Weight, reps and RPE as three wheels side by side on one card (issue #957). The weight
    /// wheel runs on the exercise's plate grid (`weightStepKg`); every wheel keeps the staged
    /// value as a row even when it is off the grid, so opening the sheet never changes a value by
    /// itself.
    private var wheels: some View {
        // From the bottom: a caption shrunk to fit is lower than its neighbours (issue #1133).
        HStack(alignment: .bottom, spacing: CapyTheme.space8) {
            if load.recordsWeight {
                wheel(String(localized: "Weight \(unit.unitLabel)")) { weightWheel }
            }
            wheel(isAMRAP ? String(localized: "AMRAP") : String(localized: "Reps")) { repsWheel }
            wheel(String(localized: "RPE")) { rpeWheel }
        }
        .padding(.horizontal, CapyTheme.space8)
        .padding(.vertical, CapyTheme.space12)
        .capyRimSurface()
    }

    private func wheel(_ caption: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: CapyTheme.space4) {
            Text(caption)
                .capySubhead()
                .foregroundStyle(CapyTheme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            content()
                .font(.capyNumL)
                .frame(maxWidth: .infinity)
                .frame(height: 160)
                // Wheels side by side otherwise steal each other's drags.
                .clipped()
                .contentShape(Rectangle())
        }
        .frame(maxWidth: .infinity)
    }

    private var weightWheel: some View {
        SnapWheel(
            values: SetWheelOptions.weights(current: pending.weight, stepKg: weightStepKg),
            selection: Binding(
                get: { SetWheelOptions.rounded(pending.weight ?? 0) },
                set: { model.setWeight($0, set: set, exercise: exercise, suggestion: suggestion) }
            ),
            isMoving: $weightMoving,
            accessibilityName: load.isAddedWeight ? String(localized: "added weight") : String(localized: "weight"),
            label: weightRowText
        )
        // A new step is a new grid: the wheel's frozen rows start over.
        .id(weightStepKg)
    }

    /// "—" for a loaded set's 0 row (no weight yet), "+0" for bodyweight + weight.
    private func weightRowText(_ kilograms: Double) -> String {
        kilograms <= 0 && !load.isAddedWeight ? "—" : formattedWeight(kilograms)
    }

    /// "Type": an exact weight off the plate grid (micro plates, a machine's own steps).
    private var typeWeightButton: some View {
        Button {
            // Review 24: without grouping, so an unchanged "1050" isn't read back as 1.05.
            typedWeight = pending.weight.map { IOSFormat.editableWeight($0, unit: unit) } ?? ""
            typesWeight = true
        } label: {
            Text("Type")
                .font(.capyLabel.weight(.semibold))
                .foregroundStyle(CapyTheme.accentText)
                .padding(.trailing, CapyTheme.space16)
                .frame(minHeight: CapyTheme.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.capyPress)
        .accessibilityLabel(Text("Type weight"))
        .alert("Weight", isPresented: $typesWeight) {
            TextField(unit.unitLabel, text: $typedWeight)
                .keyboardType(.decimalPad)
            Button("Cancel", role: .cancel) {}
            // Live review K-9: an entry that isn't a weight keeps "Set" disabled instead of
            // being dropped silently.
            Button("Set") {
                guard let value = SetWheelOptions.typedWeight(typedWeight) else { return }
                model.setWeight(unit.toKg(value), set: set, exercise: exercise, suggestion: suggestion)
            }
            .disabled(SetWheelOptions.typedWeight(typedWeight) == nil)
        }
    }

    /// A weight-recording set with load (not bodyweight + weight) needs a weight, every reps set
    /// at least one rep (live review K-9); a 0 would read as a skipped set (CLAUDE.md: disable
    /// Save while required fields are empty).
    private var lacksRequiredValues: Bool {
        !SetWheelOptions.canSave(target: target, load: load, weight: pending.weight, reps: pending.reps)
    }

    /// Live review K-1: a wheel still turning hasn't settled on its value yet.
    private var wheelsMoving: Bool {
        weightMoving || repsMoving || rpeMoving
    }

    private var repsWheel: some View {
        SnapWheel(
            values: SetWheelOptions.reps(current: pending.reps),
            selection: Binding(
                get: { pending.reps },
                set: { model.setReps($0, set: set, exercise: exercise, suggestion: suggestion) }
            ),
            isMoving: $repsMoving,
            accessibilityName: String(localized: "reps"),
            label: { "\($0)" }
        )
    }

    /// RPE 6–10 in halves. A set without an RPE yet shows "—" as its own row; it can't be
    /// chosen back once a value is picked (the model keeps RPE within 6–10).
    private var rpeWheel: some View {
        SnapWheel(
            values: SetWheelOptions.rpes(current: pending.rpe),
            selection: Binding(
                get: { SetWheelOptions.rounded(pending.rpe) },
                set: { value in
                    guard value >= RPETable.minRPE else { return }
                    model.setRPE(value, set: set, exercise: exercise, suggestion: suggestion)
                }
            ),
            isMoving: $rpeMoving,
            accessibilityName: String(localized: "RPE"),
            label: { $0 > 0 ? IOSFormat.rpe($0) : "—" }
        )
    }

    /// Per-set target weight for gym-added exercises (`exercise.plannedSets == 0`). Steps only this
    /// row's target via `stepTargetWeight`; there's no exact-set setter, so no `onEditValue` keypad.
    /// Values are kg end-to-end (`weightStepKg` is kg); `IOSFormat.weight(_:unit:)` converts for
    /// display.
    private var targetColumn: some View {
        column(String(localized: "Target")) {
            ValueStepCell(
                text: targetWeightText,
                unit: showsTargetUnit ? unit.unitLabel : nil,
                isHighlighted: true,
                fieldName: String(localized: "target weight"),
                onStep: { delta in
                    model.stepTargetWeight(delta, set: set, exercise: exercise, stepKg: weightStepKg)
                }
            )
        }
    }

    /// Whether this set's plan row is AMRAP (issue #408) — only captions the column; the value is
    /// still pre-filled with the base reps and stepped like any other.
    private var isAMRAP: Bool {
        exercise.plannedSets > 0 && exercise.plan(for: set).isAMRAP(for: target)
    }

    /// "BW" for a bodyweight + weight target without added weight, matching the card's row.
    private var targetWeightText: String {
        let target = model.targetWeight(for: set, exercise: exercise)
        if load.isAddedWeight, target == nil { return "BW" }
        return target.map { formattedWeight($0) } ?? "—"
    }

    private var showsTargetUnit: Bool {
        !(load.isAddedWeight && model.targetWeight(for: set, exercise: exercise) == nil)
    }

    private var rpeColumn: some View {
        column(String(localized: "RPE")) {
            ValueStepCell(
                text: IOSFormat.rpe(pending.rpe),
                isHighlighted: true,
                fieldName: String(localized: "RPE"),
                onStep: { delta in
                    model.stepRPE(delta, set: set, exercise: exercise, suggestion: suggestion)
                }
            )
        }
    }

    // MARK: - Weight step (issue #510)

    /// Below the wheels: "Type" on the left, the weight step quiet on the right (issue #957).
    @ViewBuilder
    private var weightToolsRow: some View {
        if target != .time, load.recordsWeight {
            HStack(spacing: CapyTheme.space8) {
                typeWeightButton
                Spacer(minLength: 0)
                stepRow
            }
            .padding(.horizontal, CapyTheme.space4)
        }
    }

    /// "Step  2.5 kg ⌃⌄" — the exercise's own weight step, picked from a menu right where the
    /// athlete notices that a machine moves in other steps than the barbell. Stored on the
    /// exercise actually performed (a substitute keeps its own step); like the global step it is
    /// read live, so suggestions, these arrows, the plan editor and the statistics all round to
    /// it. The step is physical (a 1 lb pin stays 0.45 kg after a unit switch), so a value off
    /// the active unit's list is kept and shown as its own checked entry. Weight-recording sets
    /// only.
    @ViewBuilder
    private var stepRow: some View {
        if target != .time, load.recordsWeight, let metric = exercise.effectiveExercise {
            Menu {
                let choice = unit.exerciseWeightStepChoice(forStoredKg: metric.weightStepKg)
                Button {
                    setWeightStep(nil, on: metric)
                } label: {
                    stepMenuLabel(
                        String(localized: "Default (\(stepLabel(kilograms: globalWeightStepKg)))"),
                        isSelected: metric.weightStepKg == nil
                    )
                }
                if let stored = metric.weightStepKg, choice == nil {
                    Button {} label: {
                        stepMenuLabel(stepLabel(kilograms: stored), isSelected: true)
                    }
                }
                ForEach(unit.exerciseWeightStepOptions, id: \.self) { option in
                    Button {
                        setWeightStep(option, on: metric)
                    } label: {
                        stepMenuLabel(
                            TrainingSettingsScreen.weightStepLabel(option, unit: unit),
                            isSelected: metric.weightStepKg != nil && choice == option
                        )
                    }
                }
            } label: {
                HStack(spacing: CapyTheme.space4) {
                    Text("Step")
                    Text(verbatim: stepLabel(kilograms: weightStepKg))
                        .monospacedDigit()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.capyCaption.weight(.semibold))
                }
                .font(.capyLabel.weight(.medium))
                .foregroundStyle(CapyTheme.muted)
                .frame(minHeight: CapyTheme.minTarget)
                .contentShape(Rectangle())
            }
            .tint(CapyTheme.muted)
            .accessibilityLabel(Text("Weight step"))
            .accessibilityValue(Text(verbatim: stepLabel(kilograms: weightStepKg)))
        }
    }

    /// A kg step shown in the active unit, e.g. "2.5 kg" or "5 lb".
    private func stepLabel(kilograms: Double) -> String {
        TrainingSettingsScreen.weightStepLabel(unit.fromKg(kilograms), unit: unit)
    }

    @ViewBuilder
    private func stepMenuLabel(_ title: String, isSelected: Bool) -> some View {
        if isSelected {
            Label(title, systemImage: "checkmark")
        } else {
            Text(verbatim: title)
        }
    }

    /// Stores the picked step (in the active unit) as kg on the library exercise; nil follows
    /// the global step again.
    private func setWeightStep(_ valueInUnit: Double?, on metric: Exercise) {
        metric.weightStepKg = valueInUnit.map { unit.toKg($0) }
        modelContext.saveChanges()
    }

    // MARK: - Time editor

    /// Music-player style: TIME and RPE sit as two equal-height cells (`column(_:content:)`, same
    /// as the reps/loaded layout), and the hold's play/stop control lives BELOW them, centered,
    /// instead of stacked inside the TIME cell — that used to make TIME taller than RPE.
    @ViewBuilder
    private var timeEditor: some View {
        VStack(spacing: CapyTheme.space16) {
            HStack(alignment: .top, spacing: CapyTheme.space16) {
                timeColumn
                rpeColumn
            }
            holdControl
        }
        .frame(maxWidth: .infinity)
    }

    private var timeColumn: some View {
        column(String(localized: "Time")) {
            if let holdCountdown {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(verbatim: IOSFormat.hold(holdCountdown.remaining(at: context.date)))
                        .font(.capyNumL)
                        .foregroundStyle(CapyTheme.accentText)
                        .monospacedDigit()
                }
            } else {
                ValueStepCell(
                    text: pending.durationSeconds.map { IOSFormat.hold($0) } ?? "—",
                    isHighlighted: true,
                    fieldName: String(localized: "hold time"),
                    onStep: { delta in
                        model.stepDuration(delta, set: set, exercise: exercise, suggestion: suggestion)
                    },
                    onEditValue: { seconds in
                        model.setDuration(seconds, set: set, exercise: exercise, suggestion: suggestion)
                    },
                    parsesDuration: true
                )
            }
        }
    }

    /// The centered play/stop circle below the value cells — Start seeds `activeHold` on the
    /// screen (disabled while there's nothing to count down), Stop cancels the running hold. The
    /// 56pt circle lives inside the button's label (with `.contentShape(Circle())`) so the whole
    /// circle is the tap target, not just the small glyph. Each button carries its own
    /// accessibility label — the icon-only glyphs otherwise announce as bare "Play"/"Stop" with no
    /// hint that this starts or cancels the hold countdown.
    private var holdControl: some View {
        Group {
            if holdCountdown != nil {
                Button(action: onStopHold) { holdGlyph("stop.fill") }
                    .accessibilityLabel(Text("Stop hold timer"))
            } else {
                Button(action: onStartHold) { holdGlyph("play.fill") }
                    .disabled((pending.durationSeconds ?? 0) <= 0)
                    .accessibilityLabel(Text("Start hold timer"))
            }
        }
        .buttonStyle(.capyPress)
        .frame(maxWidth: .infinity)
    }

    /// A round symbol button in the primary's colors: `tint` with the symbol in `accentText`
    /// (design language §6), so it reads in every scheme, Graphite's white accent included.
    private func holdGlyph(_ name: String) -> some View {
        Image(systemName: name)
            .font(.title2.weight(.semibold))
            .foregroundStyle(CapyTheme.accentText)
            .frame(width: 56, height: 56)
            .background(CapyTheme.tint, in: Circle())
            .overlay(Circle().strokeBorder(CapyTheme.hairline, lineWidth: CapyTheme.hairlineWidth))
            .contentShape(Circle())
    }

    // MARK: - Building blocks

    private func column(_ caption: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: CapyTheme.space8) {
            Text(caption)
                .capySubhead()
                .foregroundStyle(CapyTheme.muted)
            content()
                .frame(maxWidth: .infinity)
                .padding(.vertical, CapyTheme.space12)
                .capyRimSurface(radius: CapyTheme.radiusControl)
        }
        .frame(maxWidth: .infinity)
    }

    private var confirmButton: some View {
        // Issue #606: "Set done" only opens this sheet; this button is what logs the set (and
        // starts the rest), or saves an edit of a logged one.
        // Live review K-1: never while a wheel still turns, so Save logs what the wheels show.
        let blocked = lacksRequiredValues || wheelsMoving
        return PrimaryTintButton(
            title: TrainingSessionModel.isCompleted(set) ? "Save" : "Save set",
            expands: true, action: onConfirm
        )
        .disabled(blocked)
    }
}
