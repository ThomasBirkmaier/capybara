import SwiftUI

/// The header every tab root shares (issue #572): today's date over the heavy rounded tab title,
/// with an optional trailing control (Today: the Settings gear). The tab roots hide their
/// navigation bar and put this header first with the same top padding, so all four start, and
/// show their title, at the same height; pushed screens keep their bar and back button.
struct CapyTabHeader<Trailing: View>: View {
    let title: LocalizedStringKey
    /// The day the date line shows. Today passes its own clock, refreshed on returning to the
    /// foreground; the other tabs take the moment they render.
    var date: Date = .now
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.capyTabTitle)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: CapyTheme.space8)
            trailing()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension CapyTabHeader where Trailing == EmptyView {
    init(title: LocalizedStringKey, date: Date = .now) {
        self.init(title: title, date: date) { EmptyView() }
    }
}
