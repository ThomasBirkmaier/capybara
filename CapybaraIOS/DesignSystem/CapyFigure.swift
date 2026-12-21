import SwiftUI

/// One figure with its caption, free on its card ("52 min" over "Duration"): the one way to show
/// a number with a label in a row of figures (design language §6 "Figures", issue #1033), on a ride,
/// a trained day, an import, a block's "Done" page and Progress › Bike. Formerly `CapyFigure`;
/// the grey `KPITile` boxes gave way to it. The value renders as `ValueUnitText` (the number loud,
/// its unit small); `tint` colors only a figure that deviates (`cautionText`).
struct CapyFigure: View {
    let title: String
    let value: String
    var tint: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ValueUnitText(formatted: value, size: .prominent, tint: tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
                .capySingleLine(wrapsTo: 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
