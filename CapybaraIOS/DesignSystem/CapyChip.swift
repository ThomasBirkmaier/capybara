import SwiftUI

/// Small rounded label chip ("3 Sets", "Target RPE 8").
struct CapyChip: View {
    let label: String

    var body: some View {
        HStack(spacing: CapyTheme.space4) {
            Text(label)
                .foregroundStyle(.primary)
        }
        .font(.capyLabel)
        .padding(.horizontal, CapyTheme.space12)
        .padding(.vertical, CapyTheme.space4)
        .background(
            RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous)
                .fill(CapyTheme.surfaceRaised)
        )
    }
}
