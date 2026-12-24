import SwiftUI

/// A section title on a tab root, with an optional "All ›"-style link on the right — the Ride
/// tab's "Library" and "Recent rides", and the Plan tab's sections (issue #580). It starts at the
/// screen's one left edge (20 pt) like the cards, and sits `sectionTitleGap` (10 pt) above its
/// card (issue #956). Instead of the link it can carry a plus that adds to the section (issue
/// #968, "New block", "Add athlete"); `addLabel` is what VoiceOver reads for it. A link that
/// switches to another tab carries the arrow instead of the chevron (`CapyLinkMark`, issue #1020)
/// and `tabHint`, which names that tab for VoiceOver.
struct CapySectionHeader: View {
    let title: String
    var link: String?
    var tabHint: String?
    var action: () -> Void = {}
    var addLabel: String?
    var onAdd: () -> Void = {}

    /// A title, optionally with an "All ›"-style link (the trailing closure is its action).
    /// `tabHint` marks a link that switches to another tab and is what VoiceOver reads as its hint.
    init(title: String, link: String? = nil, tabHint: String? = nil, action: @escaping () -> Void = {}) {
        self.title = title
        self.link = link
        self.tabHint = tabHint
        self.action = action
    }

    /// A title with the plus that adds to its section (issue #968).
    init(title: String, addLabel: String, onAdd: @escaping () -> Void) {
        self.title = title
        self.addLabel = addLabel
        self.onAdd = onAdd
    }

    var body: some View {
        HStack {
            Text(title)
                .capySectionTitle()
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if let link {
                Button(action: action) {
                    HStack(spacing: 2) {
                        Text(link)
                        CapyLinkMark(switchesTab: tabHint != nil)
                    }
                    .font(.capyCaption.weight(.semibold))
                    .foregroundStyle(CapyTheme.accentText)
                    // A 44 pt target around the small link without making the header taller.
                    .padding(.vertical, CapyTheme.space12)
                    .padding(.leading, CapyTheme.space16)
                    .contentShape(Rectangle())
                    .padding(.vertical, -CapyTheme.space12)
                }
                .buttonStyle(.capyPress)
                .accessibilityHint(Text(verbatim: tabHint ?? ""))
            } else if let addLabel {
                CapyAddButton(label: addLabel, action: onAdd)
            }
        }
    }
}

/// The plus that adds to a section, at the right of its title (issue #968): in the "All ›"
/// link's type and weight (caption semibold, `accentText`), a 44 pt target with the symbol at
/// its right edge like the link's chevron, without making the title's row taller. `label` is
/// what VoiceOver reads. Also next to "Open" in a strength session ("Add exercise").
struct CapyAddButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.capyCaption.weight(.semibold))
                .foregroundStyle(CapyTheme.accentText)
                .frame(minWidth: CapyTheme.minTarget, minHeight: CapyTheme.minTarget, alignment: .trailing)
                .contentShape(Rectangle())
                .padding(.vertical, -CapyTheme.space12)
        }
        .buttonStyle(.capyPress)
        .accessibilityLabel(Text(verbatim: label))
    }
}

extension View {
    /// The card behind one row on a tab root, like a ride in "Recent rides" (issue #580): card
    /// padding sideways, 12 pt up and down, on the card surface (radius 18 with a hairline,
    /// issue #956), at least a row tall.
    func capyRowCard() -> some View {
        padding(.horizontal, CapyTheme.cardPadding)
            .padding(.vertical, CapyTheme.space12)
            .frame(minHeight: CapyTheme.rowHeight)
            .capyRimSurface()
            .contentShape(Rectangle())
    }

    /// One row inside a `CapyRowGroup` (issue #947): the same padding as `capyRowCard()`, on the
    /// group's surface without corners of its own, so a long press lifts just this row.
    func capyGroupRow() -> some View {
        padding(.horizontal, CapyTheme.cardPadding)
            .padding(.vertical, CapyTheme.space12)
            .frame(minHeight: CapyTheme.rowHeight)
            .background(CapyTheme.surface)
            .contentShape(Rectangle())
            .contentShape(.contextMenuPreview, Rectangle())
    }

    /// `capyRowCard()` for a row on its own, `capyGroupRow()` for a row in a `CapyRowGroup`.
    @ViewBuilder
    func capyRowSurface(card: Bool) -> some View {
        if card {
            capyRowCard()
        } else {
            capyGroupRow()
        }
    }
}
