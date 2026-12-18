import SwiftUI

/// Small label chip ("3 Sets", "Target RPE 8") in the chip shape (design language §6, issue
/// #956): radius 10, `surface` with a 0.5 pt hairline edge.
struct CapyChip: View {
    let label: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous)
        HStack(spacing: CapyTheme.space4) {
            Text(label)
                .foregroundStyle(CapyTheme.ink)
        }
        .font(.capyLabel)
        .padding(.horizontal, CapyTheme.space12)
        .padding(.vertical, 6)
        .background(CapyTheme.surface, in: shape)
        .overlay(shape.strokeBorder(CapyTheme.hairline, lineWidth: CapyTheme.hairlineWidth))
    }
}
