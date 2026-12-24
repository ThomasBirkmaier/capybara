import SwiftUI

/// A small ⓘ beside a title that shows a short explanation in a popover, in place of a caption
/// or footnote that would otherwise sit on the page for good (#1009). VoiceOver reads the
/// explanation as the button's hint, so it is never hidden from it.
struct CapyInfoButton: View {
    let label: LocalizedStringKey
    let lines: [LocalizedStringResource]

    @State private var isShown = false

    init(_ label: LocalizedStringKey, lines: LocalizedStringResource...) {
        self.label = label
        self.lines = lines
    }

    /// For lines that depend on what the card shows.
    init(_ label: LocalizedStringKey, lines: [LocalizedStringResource]) {
        self.label = label
        self.lines = lines
    }

    var body: some View {
        Button {
            isShown = true
        } label: {
            Image(systemName: "info.circle")
                .font(.footnote)
                .foregroundStyle(CapyTheme.muted)
                .frame(minWidth: CapyTheme.minTarget, minHeight: CapyTheme.minTarget)
                .contentShape(Rectangle())
                .padding(.vertical, -CapyTheme.space12)
        }
        .buttonStyle(.capyPress)
        .accessibilityLabel(Text(label))
        .accessibilityHint(Text(lines.map { String(localized: $0) }.joined(separator: " ")))
        .popover(isPresented: $isShown) {
            VStack(alignment: .leading, spacing: CapyTheme.space8) {
                ForEach(lines.indices, id: \.self) { index in
                    Text(lines[index])
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: 280, alignment: .leading)
            .padding(CapyTheme.space16)
            .presentationCompactAdaptation(.popover)
        }
    }
}
