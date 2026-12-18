import SwiftUI

/// The one empty state of the app (issue #960, design language §6 "Empty states"). Every empty
/// area says in one sentence what appears there and offers at most one way forward, in one of
/// three fixed shapes:
///
/// - `.card`: a card with nothing yet ("No block running"): title, one sentence, one primary
///   button, a small faint capybara line at the top right.
/// - `.row`: a small gap in a list or inside a card ("Your rides appear here."): a quiet row with
///   a grey SF Symbol, no button. `framed` draws it as a one-row card of its own.
/// - `.page`: a whole page without content ("No coach notes yet"): the fine capybara line of the
///   app icon at 96 pt in `faint`, title, one sentence, one tinted button. It replaces the
///   system's `ContentUnavailableView` with an SF Symbol. Search screens keep the system's
///   `ContentUnavailableView.search`, the iOS pattern for "no results" under a search field.
///
/// The button is optional: a state whose way forward already stands on the screen (an "Add" row
/// below, the toolbar) or that has none ("Ride not found") shows no button. The mark is
/// decoration and hidden from VoiceOver; the title is a header.
struct CapyEmptyState: View {
    enum Style {
        case card
        case row
        case page
    }

    /// The one way forward: a primary button in the `.card` and `.page` styles.
    struct Action {
        let title: LocalizedStringKey
        let systemImage: String?
        let perform: () -> Void

        init(_ title: LocalizedStringKey, systemImage: String? = nil, perform: @escaping () -> Void) {
            self.title = title
            self.systemImage = systemImage
            self.perform = perform
        }
    }

    let style: Style
    let title: LocalizedStringKey?
    let message: LocalizedStringKey
    let systemImage: String?
    let action: Action?
    let framed: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private init(
        style: Style, title: LocalizedStringKey?, message: LocalizedStringKey,
        systemImage: String? = nil, action: Action? = nil, framed: Bool = false
    ) {
        self.style = style
        self.title = title
        self.message = message
        self.systemImage = systemImage
        self.action = action
        self.framed = framed
    }

    /// A card with nothing in it yet: title, one sentence, and the one button that helps.
    static func card(
        _ title: LocalizedStringKey, message: LocalizedStringKey, action: Action? = nil
    ) -> CapyEmptyState {
        CapyEmptyState(style: .card, title: title, message: message, action: action)
    }

    /// A quiet row with a grey symbol where content will stand, without a button. Inside a card
    /// or a `List` section as it is; `framed` gives it a one-row card of its own (in a plain
    /// `ScrollView`).
    static func row(
        _ message: LocalizedStringKey, systemImage: String, framed: Bool = false
    ) -> CapyEmptyState {
        CapyEmptyState(style: .row, title: nil, message: message, systemImage: systemImage, framed: framed)
    }

    /// A whole page without content: the faint capybara line, title, one sentence, one button.
    static func page(
        _ title: LocalizedStringKey, message: LocalizedStringKey, action: Action? = nil
    ) -> CapyEmptyState {
        CapyEmptyState(style: .page, title: title, message: message, action: action)
    }

    var body: some View {
        switch style {
        case .card: cardBody
        case .row: rowBody
        case .page: pageBody
        }
    }

    // MARK: - Card

    private var cardBody: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space16) {
                HStack(alignment: .top, spacing: CapyTheme.space12) {
                    VStack(alignment: .leading, spacing: 6) {
                        titleText
                            .font(.headline)
                        messageText
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // At accessibility sizes the words need the width more than the mark does.
                    if !dynamicTypeSize.isAccessibilitySize {
                        mark(size: Self.cardMarkSize)
                    }
                }
                if let action {
                    button(action, expands: true)
                }
            }
        }
    }

    // MARK: - Row

    @ViewBuilder
    private var rowBody: some View {
        if framed {
            CapyRowGroup {
                rowContent
                    .padding(.horizontal, CapyTheme.cardPadding)
                    .padding(.vertical, CapyTheme.space8)
            }
        } else {
            rowContent
        }
    }

    private var rowContent: some View {
        HStack(spacing: CapyTheme.space12) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(CapyTheme.muted)
                    .frame(minWidth: Self.rowSymbolWidth)
                    .accessibilityHidden(true)
            }
            messageText
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: CapyTheme.minTarget)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Page

    private var pageBody: some View {
        VStack(spacing: 0) {
            mark(size: Self.pageMarkSize)
            titleText
                .font(.title3.weight(.semibold))
                .padding(.top, 18)
            messageText
                .padding(.top, 6)
            if let action {
                button(action, expands: false)
                    .padding(.top, 22)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, CapyTheme.space32)
        .padding(.top, Self.pageTopInset)
        .padding(.bottom, CapyTheme.space32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Parts

    @ViewBuilder
    private var titleText: some View {
        if let title {
            Text(title)
                .foregroundStyle(CapyTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var messageText: some View {
        Text(message)
            .font(.subheadline)
            .foregroundStyle(CapyTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The app icon's capybara line, flat in `faint` (design language §6).
    private func mark(size: CGFloat) -> some View {
        CapybaraMark(color: CapyTheme.faint)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    /// The filigree primary button (design language §6 "Primary button"), drawn by
    /// `PrimaryTintButtonStyle`: radius 10 inside the `.card` style's card, 12 on a `.page`.
    private func button(_ action: Action, expands: Bool) -> some View {
        Button(action: action.perform) {
            buttonLabel(action)
                .font(.callout.weight(.semibold))
                .multilineTextAlignment(.center)
        }
        .buttonStyle(PrimaryTintButtonStyle(expands: expands))
    }

    @ViewBuilder
    private func buttonLabel(_ action: Action) -> some View {
        if let systemImage = action.systemImage {
            Label(action.title, systemImage: systemImage)
        } else {
            Text(action.title)
        }
    }

    // MARK: - Metrics

    private static let cardMarkSize: CGFloat = 56
    private static let pageMarkSize: CGFloat = 96
    /// Where a page's mark starts below the navigation bar: the upper third of the screen, as in
    /// the mockup, not centred, so the state doesn't jump with the keyboard or the list's height.
    private static let pageTopInset: CGFloat = 96
    private static let rowSymbolWidth: CGFloat = 28
}
