import SwiftUI

/// A read-only numeric value: accent + bold when highlighted, plain otherwise, with an optional
/// unit suffix. Shared by `ValueStepCell`'s read-only state and `SetRowView`'s display rows so a
/// value restyle reaches both call sites (issue #237).
struct ReadOnlyValueLabel: View {
    let text: String
    var unit: LocalizedStringKey?
    /// Optional quiet second line under the value (issue #408: an AMRAP row's "5+" base reps).
    var detail: String?
    var isHighlighted = false
    /// `SetRowView`'s display rows hide the unit while the value is the "—" placeholder (no dangling
    /// "— kg"); `ValueStepCell`'s editable weight cell keeps the unit visible even when unset, so it
    /// opts out with `false`. Preserves each call site's pixel-for-pixel rendering (issue #237).
    var hidesUnitForEmptyValue = true
    /// Issue #526: the training rows' ride-style value — heavy rounded `.title3`. `ValueStepCell`
    /// keeps the default `capyNum`.
    var isProminent = false

    private var valueFont: Font {
        if isProminent {
            return .system(.title3, design: .rounded, weight: .heavy).monospacedDigit()
        }
        return isHighlighted ? .capyNum.weight(.bold) : .capyNum
    }

    var body: some View {
        // The detail sits on its own line beneath the value: side by side, "AMRAP" + "8+" overflow
        // the 60pt reps column of a loaded plan row and truncate to "AMR…" (issue #408).
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(text)
                    .font(valueFont)
                    .foregroundStyle(isHighlighted ? CapyTheme.accent : .primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let unit, !(hidesUnitForEmptyValue && text == "—") {
                    Text(unit)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if let detail {
                Text(verbatim: detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
