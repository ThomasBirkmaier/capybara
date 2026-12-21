import SwiftUI

/// A read-only numeric value with an optional unit suffix, drawn as a `ValueUnitText` (value
/// semibold with tabular digits, unit small and muted, issue #955). In `accentText` when
/// highlighted, which reads on a card in every scheme.
/// Shared by `ValueStepCell`'s read-only state and the plan editor's rows (`PlanExerciseCardView`)
/// so a value restyle reaches both call sites (issue #237).
struct ReadOnlyValueLabel: View {
    let text: String
    var unit: String?
    /// Optional quiet second line under the value (issue #408: an AMRAP row's "5+" base reps).
    var detail: String?
    var isHighlighted = false
    /// Display rows hide the unit while the value is the "—" placeholder (no dangling
    /// "— kg"); `ValueStepCell`'s editable weight cell keeps the unit visible even when unset, so it
    /// opts out with `false`. Preserves each call site's rendering (issue #237).
    var hidesUnitForEmptyValue = true
    /// Issue #526: the training rows' larger value (`.title3` size). `ValueStepCell` keeps the
    /// row size.
    var isProminent = false
    /// Issue #955: a plan or target reads quiet (muted, regular), a done value strong. A
    /// highlighted value always reads strong.
    var emphasis: CapyValueEmphasis = .done

    private var size: CapyValueSize {
        isProminent ? .custom(20, relativeTo: .title3) : .row
    }

    private var shownUnit: String? {
        hidesUnitForEmptyValue && text == "—" ? nil : unit
    }

    var body: some View {
        // The detail sits on its own line beneath the value: side by side, "AMRAP" + "8+" overflow
        // the 60pt reps column of a loaded plan row and truncate to "AMR…" (issue #408).
        VStack(spacing: 0) {
            ValueUnitText(
                text, unit: shownUnit, size: size,
                emphasis: isHighlighted ? .done : emphasis,
                tint: isHighlighted ? CapyTheme.accentText : nil
            )
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            if let detail {
                Text(verbatim: detail)
                    .font(.caption)
                    .foregroundStyle(CapyTheme.muted)
            }
        }
    }
}
