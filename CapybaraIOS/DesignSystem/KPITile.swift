import SwiftUI

/// Icon + value + caption tile, used for the Start-screen footer KPIs and the
/// training-header chips. Values render in the rounded numeral roles (§2.1).
struct KPITile: View {
    let systemImage: String
    let value: String
    let caption: LocalizedStringKey
    var tint: Color = CapyTheme.accent
    /// Tighter metrics for narrow rows (training header, three tiles per row): smaller
    /// value font, icon and paddings so a five-digit value ("99999.5 lb") stays on one
    /// line in a third of the screen width without scaling artifacts.
    var compact = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: compact ? CapyTheme.space8 : CapyTheme.space12) {
            Image(systemName: systemImage)
                .font(compact ? .subheadline : .title3)
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(compact ? .capyNum : .capyNumL)
                    // At standard sizes, shrink to fit one line (a five-digit value in a
                    // compact third-width tile). At accessibility sizes, wrap at full size
                    // instead — shrinking a 310%-scaled value back down would defeat Dynamic Type.
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 1 : 0.6)
                Text(caption)
                    .font(.capyCaption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, compact ? CapyTheme.space8 : CapyTheme.space12)
        .padding(.vertical, CapyTheme.space8)
        // maxHeight fills the row so sibling tiles in an HStack come out equal — the
        // background below stretches with it. Under an unspecified proposal (ScrollView)
        // the tile stays content-sized.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous)
                .fill(CapyTheme.surfaceRaised)
        )
    }
}
