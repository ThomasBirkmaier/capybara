import SwiftUI

/// Generic themed option picker presented as a `.medium` half sheet (issue #210): a titled list
/// of options where the current selection carries a checkmark; tapping an option applies it and
/// dismisses. Its chrome (NavigationStack → List of plain-style buttons, Cancel toolbar item,
/// medium detent + drag indicator) is the one every half-sheet picker mirrors so they read the same.
///
/// Labels arrive pre-formatted from the caller (via `String(localized:)` for word labels or the
/// `IOSFormat` helpers for values) so the sheet shows exactly what the launching row shows.
struct OptionPickerSheet<Value: Hashable>: View {
    /// One selectable option: the value plus its already-formatted display label.
    struct Option {
        let value: Value
        let label: String
    }

    let title: LocalizedStringKey
    let options: [Option]
    let selection: Value
    let onSelect: (Value) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(options, id: \.value) { option in
                        Button {
                            onSelect(option.value)
                            dismiss()
                        } label: {
                            row(option)
                        }
                        // Plain, else the borderless list style tints the whole label — the
                        // .primary label plus accent checkmark must resolve inside.
                        .buttonStyle(.capyPress)
                        .capyListRow()
                        .accessibilityAddTraits(option.value == selection ? .isSelected : [])
                    }
                }
            }
            .capyListBackground()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }

    private func row(_ option: Option) -> some View {
        HStack(spacing: CapyTheme.space12) {
            Text(verbatim: option.label)
                .foregroundStyle(CapyTheme.ink)
            Spacer(minLength: 0)
            if option.value == selection {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(CapyTheme.accentText)
            }
        }
        .frame(minHeight: CapyTheme.rowHeight)
        .contentShape(Rectangle())
    }
}
