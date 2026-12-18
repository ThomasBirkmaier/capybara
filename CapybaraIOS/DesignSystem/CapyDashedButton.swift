import SwiftUI

/// The button that adds something to a list (design language §6: adding is dashed, issue #956):
/// a 16 pt semibold `accentText` label in a 1.5 pt dashed outline in `ink` at 18 %, 48 pt tall
/// over the full width at the control radius (14), like "Ride from the library" and "Add week".
struct CapyDashedButton: View {
    let title: LocalizedStringKey
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.callout.weight(.semibold))
                .foregroundStyle(CapyTheme.accentText)
                .frame(maxWidth: .infinity, minHeight: 48)
                .overlay(
                    RoundedRectangle(cornerRadius: CapyTheme.radiusControl, style: .continuous)
                        .strokeBorder(CapyTheme.ink.opacity(0.18), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
