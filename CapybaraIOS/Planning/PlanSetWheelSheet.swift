import SwiftUI
import CapybaraTraining

/// What one wheel sheet of the plan day edits: the planned exercise, its rows (every set from the
/// card's one line, or one single set) and which wheels its targets need.
struct PlanWheelRequest: Identifiable {
    let exercise: PlannedExercise
    let scope: PlanWheelEdit.Scope
    let initial: PlanWheelEdit.Values
    /// The weight wheel — a manual planned weight; main lifts and variations carry the computed
    /// range instead.
    let showsWeight: Bool
    /// Reps for a reps target, the hold time for a time target.
    let isTimed: Bool
    let load: SetLoad
    let weightStepKg: Double

    var id: String {
        switch scope {
        case .allSets: "\(exercise.id)-all"
        case let .set(index): "\(exercise.id)-\(index)"
        }
    }
}

/// The plan day's wheel sheet, the planning twin of the set-logging sheet (#606) and drawn like
/// it (issue #1096): the scope centred on top, sets, weight or hold time, reps and RPE on
/// `SnapWheel`s on one card, with a haptic tick per row, the AMRAP switch under them for a reps
/// target, and nothing written until "Apply". The card underneath stays where it is while the
/// wheels turn; the change lands in one write once the sheet closes.
struct PlanSetWheelSheet: View {
    let request: PlanWheelRequest
    let unit: UnitSystem
    let onApply: (PlanWheelEdit.Values) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var values: PlanWheelEdit.Values
    @State private var setsMoving = false
    @State private var weightMoving = false
    @State private var repsMoving = false
    @State private var rpeMoving = false

    init(request: PlanWheelRequest, unit: UnitSystem, onApply: @escaping (PlanWheelEdit.Values) -> Void) {
        self.request = request
        self.unit = unit
        self.onApply = onApply
        _values = State(initialValue: request.initial)
    }

    private var editsAllSets: Bool { request.scope == .allSets }

    private var wheelsMoving: Bool { setsMoving || weightMoving || repsMoving || rpeMoving }

    var body: some View {
        NavigationStack {
            VStack(spacing: CapyTheme.space24) {
                Text(scopeTitle)
                    .font(.capyRowSubtitle)
                    .foregroundStyle(CapyTheme.muted)
                    .frame(maxWidth: .infinity, alignment: .center)
                VStack(spacing: CapyTheme.space12) {
                    wheels
                    if values.isAMRAP != nil { amrapSwitch }
                }
                Spacer(minLength: 0)
                applyButton
            }
            .padding(CapyTheme.space20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(CapyTheme.background)
            .navigationTitle(request.exercise.displayName ?? String(localized: "Plan sets"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.fraction(0.65), .large])
        .presentationDragIndicator(.visible)
        // Issue #909: a wheel resting on its first row is a scroll view at its top edge, and by
        // default iOS hands an upward drag there to the sheet (resize), so the wheel stuck. Drags
        // in the content always turn the wheels; the grabber still resizes the sheet.
        .presentationContentInteraction(.scrolls)
    }

    private var scopeTitle: String {
        switch request.scope {
        case .allSets: String(localized: "All sets")
        case let .set(index): String(localized: "Set \(index + 1) of \(request.initial.sets)")
        }
    }

    // MARK: - Wheels

    private var wheels: some View {
        // From the bottom: a caption shrunk to fit is lower than its neighbours (issue #1133).
        HStack(alignment: .bottom, spacing: CapyTheme.space8) {
            if editsAllSets {
                wheel(String(localized: "Sets")) {
                    SnapWheel(
                        values: SetWheelOptions.sets(current: values.sets),
                        selection: $values.sets,
                        isMoving: $setsMoving,
                        accessibilityName: String(localized: "sets"),
                        label: { "\($0)" }
                    )
                }
            }
            if request.showsWeight {
                wheel(String(localized: "Weight \(unit.unitLabel)")) { weightWheel }
            }
            if request.isTimed {
                wheel(String(localized: "Time")) {
                    SnapWheel(
                        values: SetWheelOptions.durations(current: values.durationSeconds),
                        selection: Binding(
                            get: { values.durationSeconds ?? 0 },
                            set: { values.durationSeconds = $0 }
                        ),
                        isMoving: $repsMoving,
                        accessibilityName: String(localized: "hold time"),
                        label: { IOSFormat.hold($0) }
                    )
                }
            } else {
                wheel(String(localized: "Reps")) {
                    SnapWheel(
                        values: SetWheelOptions.plannedReps(current: values.reps),
                        selection: $values.reps,
                        isMoving: $repsMoving,
                        accessibilityName: String(localized: "reps"),
                        label: { "\($0)" }
                    )
                }
            }
            wheel(String(localized: "RPE")) { rpeWheel }
        }
        .padding(.horizontal, CapyTheme.space8)
        .padding(.vertical, CapyTheme.space12)
        .capyRimSurface()
    }

    /// AMRAP for the sets in scope (issue #1096, formerly a touch-and-hold on the reps cell): on,
    /// the reps above are the minimum ("8+").
    private var amrapSwitch: some View {
        Toggle(isOn: Binding(
            get: { values.isAMRAP ?? false },
            set: { values.isAMRAP = $0 }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("AMRAP")
                    .font(.capyRowTitle)
                    .foregroundStyle(CapyTheme.ink)
                Text(editsAllSets
                     ? String(localized: "As many reps as possible on every set")
                     : String(localized: "As many reps as possible on this set"))
                    .font(.capyRowSubtitle)
                    .foregroundStyle(CapyTheme.muted)
            }
        }
        .tint(CapyTheme.controlTint)
        .padding(.horizontal, CapyTheme.space16)
        .padding(.vertical, CapyTheme.space12)
        .capyRimSurface()
    }

    private var weightWheel: some View {
        SnapWheel(
            values: SetWheelOptions.weights(current: values.weight, stepKg: request.weightStepKg),
            selection: Binding(
                get: { SetWheelOptions.rounded(values.weight ?? 0) },
                set: { values.weight = $0 }
            ),
            isMoving: $weightMoving,
            accessibilityName: request.load.isAddedWeight
                ? String(localized: "added weight") : String(localized: "weight"),
            label: weightRowText
        )
    }

    /// "—" for an unplanned weight, "BW" for bodyweight + weight without added weight, matching
    /// the card's cells.
    private func weightRowText(_ kilograms: Double) -> String {
        if request.load.isAddedWeight {
            return kilograms > 0 ? IOSFormat.addedWeight(kilograms, unit: unit) : "BW"
        }
        return kilograms > 0 ? IOSFormat.weight(kilograms, unit: unit) : "—"
    }

    /// RPE 6–10 in halves; a set without an RPE shows "—" as its own row, which can't be chosen
    /// back once a value is picked.
    private var rpeWheel: some View {
        SnapWheel(
            values: SetWheelOptions.rpes(current: values.rpe),
            selection: Binding(
                get: { SetWheelOptions.rounded(values.rpe) },
                set: { value in
                    guard value >= RPETable.minRPE else { return }
                    values.rpe = value
                }
            ),
            isMoving: $rpeMoving,
            accessibilityName: String(localized: "RPE"),
            label: { $0 > 0 ? IOSFormat.rpe($0) : "—" }
        )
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

    private var applyButton: some View {
        // Never while a wheel still turns, so Apply writes what the wheels show.
        PrimaryTintButton(title: "Apply", expands: true) {
            onApply(values)
            dismiss()
        }
        .disabled(wheelsMoving)
    }
}
