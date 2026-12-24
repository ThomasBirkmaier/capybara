import SwiftUI

/// The mark at the end of a link (issue #1020): the chevron of a link that stays on its tab, or
/// `arrow.up.right` for one that switches to another tab (one step back from the page it opens
/// there returns here, issue #1147). The caller sets the font and colour of the chevron at its spot, so both marks look alike there.
/// VoiceOver skips the mark; a link that switches the tab names its tab in its hint instead.
struct CapyLinkMark: View {
    var switchesTab = false

    var body: some View {
        Image(systemName: switchesTab ? "arrow.up.right" : "chevron.right")
            .accessibilityHidden(true)
    }
}

/// The chevron at the end of a row that opens a page on the same tab: 13 pt semibold in `faint`
/// (design language §6 "Lists"). Rows use this instead of styling `CapyLinkMark` by hand, so every
/// row's chevron has the same size and colour.
struct CapyRowChevron: View {
    var body: some View {
        CapyLinkMark()
            .font(.capyCaption.weight(.semibold))
            .foregroundStyle(CapyTheme.faint)
    }
}
