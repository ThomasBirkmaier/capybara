import SwiftUI

/// The button that adds something to a list (design spec: adding is dashed): an accent label in
/// a dashed outline over the full width, like "Ride from the library" and "Add week".
struct CapyDashedButton: View {
    let title: LocalizedStringKey
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CapyTheme.accent)
                .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget)
                .overlay(
                    RoundedRectangle(cornerRadius: CapyTheme.radiusControl, style: .continuous)
                        .strokeBorder(CapyTheme.accent.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
