import SwiftUI
import SwiftData
import CapybaraTraining

/// Issue #751: picks the accent an athlete's printed week sheets use, from the short list of
/// calm print colors in `ExportAccent`. One row of swatches; the picked one carries a ring and a
/// checkmark. Saves on tap.
struct ExportAccentPicker: View {
    let profile: AthleteProfile

    @Environment(\.modelContext) private var modelContext

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ExportAccent.allCases) { accent in
                swatch(accent)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func swatch(_ accent: ExportAccent) -> some View {
        let isSelected = profile.exportAccent == accent
        let color = ExportStyle.color(for: accent)
        return Button {
            guard !isSelected else { return }
            profile.exportAccent = accent
            modelContext.saveChanges()
        } label: {
            Circle()
                .fill(color)
                .frame(width: 28, height: 28)
                .overlay {
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                }
                .padding(3)
                .overlay {
                    Circle().strokeBorder(isSelected ? color : Color.clear, lineWidth: 2)
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.capyPress)
        .accessibilityLabel(Self.name(of: accent))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    static func name(of accent: ExportAccent) -> String {
        switch accent {
        case .purple: String(localized: "Purple")
        case .blue: String(localized: "Blue")
        case .teal: String(localized: "Teal")
        case .green: String(localized: "Green")
        case .orange: String(localized: "Orange")
        case .raspberry: String(localized: "Raspberry")
        case .graphite: String(localized: "Graphite")
        }
    }
}
