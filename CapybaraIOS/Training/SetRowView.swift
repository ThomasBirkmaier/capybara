import SwiftUI
import CapybaraTraining

/// Fixed widths for the three actual columns, shared by the set rows and the caption row in
/// `ExerciseCardView` so the captions sit flush over the values.
enum SetColumnWidth {
    static let weight: CGFloat = 76
    static let reps: CGFloat = 60
    static let rpe: CGFloat = 60
    /// The `.time` value cell: the combined weight+reps span minus the always-reserved
    /// hold-button slot (`CapyTheme.minTarget`) and the 8 pt inner spacing before it.
    static let timeValue: CGFloat = weight + reps - CapyTheme.minTarget - 8
}

/// One set row — a calm, **display-only** surface since issue #199 moved all set-value editing
/// (weight/reps/RPE steppers, the hold countdown) into `SetLogSheet`. It shows the target/suggestion,
/// the pending or logged values and the completion state; the active row glows softly (issue #526),
/// completed rows carry a green check, later rows step back to 50 %, untouched future rows show "—". The single interactive affordance
/// left on the card is the ▶︎ on the active `.time` row (`onStartHold`), which starts the hold and
/// opens the sheet — every other logging action is a swipe or context menu handled by
/// `ExerciseCardView`.
///
/// Issue #413: every value cell reserves a second, quiet line beneath it for the same value
/// logged last week (`previousWeek`). The reservation is per-row, all-or-nothing (`hasReference`)
/// — either every cell in the row grows a second line (blank where that particular cell has
/// nothing of its own) or none do, so a week-1 card renders byte-for-byte as before.
struct SetRowView: View {
    /// Resolved by the pure `SetRowPresentation` (package): only a completed set is `.completed`
    /// — a never-completed row on a read-only or skipped card is `.upcoming` and shows "—".
    typealias RowState = SetRowPresentation

    let set: LoggedSet
    let state: RowState
    /// What the middle column shows — the effective exercise's `SetTarget`.
    let target: SetTarget
    /// The effective exercise's `SetLoad` — loaded and bodyweight + weight (issue #430) share the
    /// three-column weight/reps/RPE layout; the latter shows its weight as "+N" (or "BW").
    let load: SetLoad
    /// The athlete's preferred display unit — storage stays kg; this only converts at display
    /// (see `WeightUnitPreference`).
    let unit: UnitSystem
    /// nil when the row shows no values yet ("—").
    let displayed: TrainingSessionModel.PendingSet?
    let plannedRange: WeightSuggestion.Range?
    /// Resolved target for this row (per-set for gym-added exercises, plan weight otherwise).
    let plannedWeight: Double?
    /// This set's logged values from last week (same exercise, previous cycle); nil ⇒ the row
    /// shows no history line at all.
    let previousWeek: SessionSuggestions.PreviousWeekSet?
    /// True for an AMRAP plan row (issue #408): an open (active/upcoming) row reads "AMRAP" instead
    /// of its base reps; a completed row keeps the reps actually logged.
    let isAMRAP: Bool
    /// ▶︎ trigger — non-nil only on the active `.time` row: starts the hold and opens the log sheet.
    let onStartHold: (() -> Void)?
    /// The plan's target RPE for this row (issue #508/#404): a logged row shows it next to the
    /// actual RPE when they differ, so plan and actual are visible together. nil/0 = no target.
    var plannedRPE: Double?
    /// Issue #508: a tap on the row (outside the values) — log it as shown (open row).
    var onTapRow: (() -> Void)?
    /// Issue #508: a tap on weight, reps or RPE — open the log sheet to change them.
    var onTapValues: (() -> Void)?

    /// Whether this row has ANY previous-week value to show — gates whether every cell reserves
    /// a second line (see the type doc comment).
    private var hasReference: Bool { previousWeek != nil }

    private var isAddedWeight: Bool { load.isAddedWeight }

    var body: some View {
        HStack(spacing: 8) {
            targetColumn
            valueColumns
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(rowBackground)
        .contentShape(Rectangle())
        .onTapGesture { onTapRow?() }
        // Issue #526: later sets step back; logged ones stay readable behind their check.
        .opacity(state == .upcoming ? 0.5 : 1)
        .accessibilityActions {
            if let onTapRow {
                Button(state == .completed ? "Edit set" : "Log set", action: onTapRow)
            }
            if let onTapValues, state != .completed {
                Button("Change values", action: onTapValues)
            }
        }
    }

    /// Weight/reps (or the held time) and RPE. With `onTapValues` they are one tap target of
    /// their own that wins over the row's tap: a tap on a number changes it, the rest of the row
    /// logs (issue #508).
    @ViewBuilder
    private var valueColumns: some View {
        let columns = HStack(spacing: 8) {
            middleColumn
            withHistory(
                valueLabel(rpeText),
                history: previousWeek?.rpe.map { IOSFormat.rpe($0) }
            )
            .frame(width: SetColumnWidth.rpe)
        }
        if let onTapValues {
            columns
                .contentShape(Rectangle())
                .onTapGesture(perform: onTapValues)
        } else {
            columns
        }
    }

    /// The measurement-dependent column between the target and RPE: a weight value for loaded
    /// exercises, bodyweight reps for `.reps`, the held duration for `.time`. Read-only — the active
    /// `.time` row additionally carries the ▶︎ that opens the log sheet.
    @ViewBuilder
    private var middleColumn: some View {
        if load.recordsWeight {
            withHistory(
                valueLabel(weightText, unit: showsWeightUnit ? unit.unitLabel : nil),
                history: previousWeek?.weight.map {
                    isAddedWeight ? IOSFormat.addedWeight($0, unit: unit) : IOSFormat.weight($0, unit: unit)
                }
            )
            .frame(width: SetColumnWidth.weight)
            withHistory(
                valueLabel(repsText),
                history: previousWeek?.reps.map { "\($0)" }
            )
            .frame(width: SetColumnWidth.reps)
        } else if target == .time {
            HStack(spacing: 8) {
                withHistory(
                    valueLabel(durationText),
                    history: previousWeek?.durationSeconds.map { IOSFormat.hold($0) }
                )
                .frame(width: SetColumnWidth.timeValue)
                // The trailing slot is always reserved so the value cell never shifts between row
                // states: the ▶︎ on the active row, an invisible placeholder otherwise.
                if let onStartHold {
                    startHoldButton(onStartHold)
                } else {
                    Color.clear.frame(width: CapyTheme.minTarget)
                }
            }
            .frame(width: SetColumnWidth.weight + SetColumnWidth.reps)
        } else {
            withHistory(
                Text("BW")
                    .font(.subheadline)
                    .foregroundStyle(CapyTheme.muted),
                history: nil
            )
            .frame(width: SetColumnWidth.weight)
            withHistory(
                valueLabel(repsText),
                history: previousWeek?.reps.map { "\($0)" }
            )
            .frame(width: SetColumnWidth.reps)
        }
    }

    /// The flexible target column: the row's target/suggestion. Bodyweight and held-duration
    /// exercises have no weight target, so the column stays empty for them; the flexible frame is
    /// kept either way so the middle and RPE columns stay aligned. The target text never shows a
    /// previous-week value of its own (that reference lives under the weight cell instead), but
    /// still reserves the row's blank second line when a sibling cell has one, so its baseline
    /// stays level with the rest of the row.
    private var targetColumn: some View {
        HStack(spacing: 8) {
            if state == .completed {
                withHistory(doneCheck, history: nil)
            }
            if load.recordsWeight {
                withHistory(
                    Text(rangeText)
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(CapyTheme.muted),
                    history: nil
                )
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A read-only value: accent on the active row, strong when logged, quiet while planned, with an optional unit
    /// suffix (weight). Delegates to the shared `ReadOnlyValueLabel` so a value restyle reaches both
    /// this card and `ValueStepCell`'s read-only state (issue #237); the active row maps to highlight.
    private func valueLabel(_ text: String, unit: String? = nil) -> some View {
        ReadOnlyValueLabel(
            text: text,
            unit: unit,
            isHighlighted: state == .active,
            isProminent: true,
            // Issue #955: what was done reads strong, what is still planned quiet.
            emphasis: state == .completed ? .done : .planned
        )
    }

    /// Wraps `value` with a quiet second line beneath it when this row has ANY previous-week
    /// reference to show (`hasReference`) — `history` nil means THIS cell has nothing of its own
    /// to report, so the line is reserved but rendered empty, keeping every cell in the row's
    /// second line at the same height and the outer row centered as before. When the row has no
    /// reference at all, `value` renders with no second line, byte-for-byte as pre-#413.
    @ViewBuilder
    private func withHistory(_ value: some View, history: String?) -> some View {
        if hasReference {
            VStack(spacing: 2) {
                value
                historyLine(history)
            }
        } else {
            value
        }
    }

    /// The quiet history line itself: `.caption2`, monospaced digits (matching the numeric
    /// value family), `muted` and smaller than the row's own value, no unit suffix. `nil`
    /// renders an invisible placeholder that still occupies the line's height.
    private func historyLine(_ text: String?) -> some View {
        Group {
            if let text {
                Text(text)
                    .accessibilityLabel(Text("Last time \(text)"))
            } else {
                Text(verbatim: " ")
                    .accessibilityHidden(true)
            }
        }
        .font(.caption2)
        .monospacedDigit()
        .foregroundStyle(CapyTheme.muted)
        .lineLimit(1)
    }

    /// Issue #526: a logged set's green check on 16 % green, like the ride's done states.
    private var doneCheck: some View {
        Image(systemName: "checkmark")
            .font(.caption.weight(.semibold))
            .foregroundStyle(CapyTheme.success)
            .frame(width: 22, height: 22)
            .background(Circle().fill(CapyTheme.successTint))
            .accessibilityLabel(Text("Done"))
    }

    /// Issue #526: the next set is selected — the quiet `tint` wash with a steady edge in
    /// `accentText` (issue #957) — instead of the former gradient outline; the screen's one primary
    /// is the Finish button. Rows sit on the card, so their corners take the in-card radius (10).
    @ViewBuilder
    private var rowBackground: some View {
        let shape = RoundedRectangle(cornerRadius: CapyTheme.radiusControlInCard, style: .continuous)
        switch state {
        case .active:
            shape
                .fill(CapyTheme.tint)
                .overlay(
                    shape
                        .strokeBorder(CapyTheme.accentText, lineWidth: 1.5)
                )
        case .completed:
            shape.fill(CapyTheme.surfaceRaised)
        case .upcoming:
            shape.fill(.clear)
        }
    }

    // MARK: - Texts

    private var rangeText: String {
        if isAddedWeight {
            // Bodyweight + weight: the plan is the athlete's own added weight — no 1RM range.
            guard let plannedWeight, plannedWeight > 0 else { return "BW" }
            return IOSFormat.addedWeight(plannedWeight, unit: unit)
        }
        if let plannedRange {
            let min = IOSFormat.weight(plannedRange.min, unit: unit)
            let max = IOSFormat.weight(plannedRange.max, unit: unit)
            return "\(min)–\(max)"
        }
        if let plannedWeight {
            return IOSFormat.weight(plannedWeight, unit: unit)
        }
        return "—"
    }

    /// The weight this row currently shows, or nil when it shows no value yet ("—") — a completed
    /// set reads its stored weight (0 = none), a pending one the buffered value.
    private var shownWeight: Double? {
        switch state {
        case .completed: set.weight
        case .active, .upcoming: displayed?.weight
        }
    }

    /// Bodyweight + weight with no added weight renders "BW" without a unit suffix.
    private var showsWeightUnit: Bool {
        !isAddedWeight || (shownWeight ?? 0) > 0
    }

    private var weightText: String {
        if isAddedWeight {
            if state == .upcoming && displayed == nil { return "—" }
            guard let weight = shownWeight, weight > 0 else { return "BW" }
            return IOSFormat.addedWeight(weight, unit: unit)
        }
        switch state {
        case .completed:
            return set.weight > 0 ? IOSFormat.weight(set.weight, unit: unit) : "—"
        case .active, .upcoming:
            guard let weight = displayed?.weight else { return "—" }
            return IOSFormat.weight(weight, unit: unit)
        }
    }

    private var repsText: String {
        switch state {
        case .completed:
            return "\(set.reps)"
        case .active, .upcoming:
            guard let displayed else { return "—" }
            return isAMRAP ? String(localized: "AMRAP") : "\(displayed.reps)"
        }
    }

    private var rpeText: String {
        switch state {
        case .completed:
            guard let actual = set.rpe else { return "—" }
            // Issue #404: actual and plan side by side when they differ ("8.5/8").
            if let plannedRPE, plannedRPE > 0, abs(plannedRPE - actual) >= 0.25 {
                return "\(IOSFormat.rpe(actual))/\(IOSFormat.rpe(plannedRPE))"
            }
            return IOSFormat.rpe(actual)
        case .active, .upcoming:
            guard let displayed else { return "—" }
            return IOSFormat.rpe(displayed.rpe)
        }
    }

    private var durationText: String {
        switch state {
        case .completed:
            guard let duration = set.durationSeconds, duration > 0 else { return "—" }
            return IOSFormat.hold(duration)
        case .active, .upcoming:
            guard let duration = displayed?.durationSeconds else { return "—" }
            return IOSFormat.hold(duration)
        }
    }

    // MARK: - Hold trigger

    /// ▶︎ on the active `.time` row: starts the hold and opens the log sheet (`SetLogSheet` shows
    /// the running countdown). Disabled while the pending target is 0/unset — nothing to count down.
    private func startHoldButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "play.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CapyTheme.accentText)
                .frame(width: CapyTheme.minTarget, height: CapyTheme.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled((displayed?.durationSeconds ?? 0) <= 0)
        .accessibilityLabel(Text("Start hold timer"))
    }
}
