import SwiftUI

/// The header every tab root shares (issue #572): today's date over the bold tab title,
/// with an optional trailing control (Today: the Settings gear). The tab roots hide their
/// navigation bar and put this header first with the same top padding, so all four start, and
/// show their title, at the same height; pushed screens keep their bar and back button. The
/// tab roots pad it by `screenMargin`, so the title starts at the one left edge (20 pt) the
/// section titles and cards share (issue #956).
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
                    .font(.capyTabDate)
                    .foregroundStyle(CapyTheme.muted)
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
