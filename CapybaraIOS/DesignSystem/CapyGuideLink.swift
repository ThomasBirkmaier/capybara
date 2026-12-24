import SwiftUI
import UIKit

/// A hint that leads where it points (issue #1098): instead of a sentence saying where something
/// lives ("Enter your power profile in Progress › Bike"), the sentence itself is the way there,
/// in `accentText` with a 44 pt target. The mark at its end follows `CapyLinkMark`: none for a
/// sheet that opens on top, the chevron for a page on the same tab, `arrow.up.right` for one on
/// another tab or outside the app. Like Today's "Enter your 1-rep maxes" link.
struct CapyGuideLink: View {
    enum Mark {
        /// A sheet opens on top of the page: no mark.
        case sheet
        /// A page pushed on the same tab.
        case chevron
        /// Another tab, or the Settings app.
        case leaves
    }

    private let title: Text
    private let systemImage: String?
    private let mark: Mark
    private let hint: Text?
    private let action: () -> Void

    init(
        _ title: LocalizedStringKey, systemImage: String? = nil, mark: Mark = .sheet,
        hint: LocalizedStringKey? = nil, action: @escaping () -> Void
    ) {
        self.title = Text(title)
        self.systemImage = systemImage
        self.mark = mark
        self.hint = hint.map { Text($0) }
        self.action = action
    }

    init(
        verbatim title: String, systemImage: String? = nil, mark: Mark = .sheet,
        hint: LocalizedStringKey? = nil, action: @escaping () -> Void
    ) {
        self.title = Text(verbatim: title)
        self.systemImage = systemImage
        self.mark = mark
        self.hint = hint.map { Text($0) }
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .accessibilityHidden(true)
                }
                title
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if mark != .sheet {
                    CapyLinkMark(switchesTab: mark == .leaves)
                        .font(.capyCaption.weight(.semibold))
                        .foregroundStyle(CapyTheme.faint)
                }
            }
            .font(.capyCaption)
            .foregroundStyle(CapyTheme.accentText)
            .frame(minHeight: CapyTheme.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.capyPress)
        .accessibilityHint(hint ?? Text(verbatim: ""))
    }
}

/// "Open Settings" for a permission iOS keeps (issue #1098): Photos, Bluetooth, notifications and
/// calendars are switched on in the Settings app, so a hint about them opens Capybara's page there
/// instead of naming the way. Notifications open their own page.
struct OpenSystemSettingsButton: View {
    enum Page {
        case app
        case notifications
    }

    var page: Page = .app

    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            if let url = Self.url(page) { openURL(url) }
        } label: {
            HStack(spacing: 2) {
                Text("Open Settings")
                CapyLinkMark(switchesTab: true)
            }
            .font(.capyCaption.weight(.semibold))
            .foregroundStyle(CapyTheme.accentText)
            .frame(minHeight: CapyTheme.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.capyPress)
        .accessibilityHint(Text("Opens Capybara in the Settings app"))
    }

    static func url(_ page: Page) -> URL? {
        switch page {
        case .app: URL(string: UIApplication.openSettingsURLString)
        case .notifications: URL(string: UIApplication.openNotificationSettingsURLString)
        }
    }
}

extension View {
    /// A confirmation about `item` that hangs on this view (issue #1098): iOS 26 shows it as a
    /// bubble pointing at the view it is attached to, so a row's question goes on that row, not on
    /// the whole list, and appears next to the finger that asked. Shown while `pending` holds `item`;
    /// backing out clears it.
    func rowConfirmation<Item: Identifiable, Actions: View, Message: View>(
        _ title: Text,
        pending: Binding<Item?>,
        for item: Item,
        @ViewBuilder actions: @escaping () -> Actions,
        @ViewBuilder message: @escaping () -> Message
    ) -> some View {
        confirmationDialog(
            title,
            isPresented: Binding(
                get: { pending.wrappedValue?.id == item.id },
                set: { if !$0 { pending.wrappedValue = nil } }
            ),
            titleVisibility: .visible,
            actions: actions,
            message: message
        )
    }

    /// `rowConfirmation` without a message: the title and the buttons say it all.
    func rowConfirmation<Item: Identifiable, Actions: View>(
        _ title: Text,
        pending: Binding<Item?>,
        for item: Item,
        @ViewBuilder actions: @escaping () -> Actions
    ) -> some View {
        rowConfirmation(title, pending: pending, for: item, actions: actions) { EmptyView() }
    }
}

extension Binding {
    /// A request many rows share, as the row of `item` sees it (issue #1098): the request while it
    /// is about `item`, nil otherwise, so its question opens at the row that asked.
    func only<Item: Identifiable>(_ item: Item) -> Binding<Item?> where Value == Item? {
        Binding<Item?>(
            get: { wrappedValue?.id == item.id ? wrappedValue : nil },
            set: { wrappedValue = $0 }
        )
    }
}
