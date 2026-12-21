import SwiftUI
import SwiftData
import CapybaraTraining

/// The interval library as a list (issue #463, mockup "4 · Library: pick a session"): a
/// search field, category chips as a filter with a sort button beside them (issue #572), and one
/// row per ride with its structure strip.
/// Reused by the library screen, the Ride tab (#464) and the block picker (#465). `row` wraps
/// each `RideLibraryRow` in whatever opens it (a button, or a link on a destination-based stack).
struct RideLibraryList<Row: View>: View {
    /// Shows at most this many rows (the Ride tab shows three); nil = all.
    var limit: Int?
    @ViewBuilder let row: (RideTemplate) -> Row

    @Query private var profiles: [AthleteProfile]
    @State private var search = ""
    @State private var category: RideTemplate.Category?
    @State private var sort: RideLibrarySort = .alphabetical

    private var templates: [RideTemplate] {
        RideLibrary.templates + (profiles.ownProfile?.customRideTemplates ?? [])
    }

    /// Only the categories that have rides.
    private var categories: [RideTemplate.Category] {
        RideTemplate.Category.allCases.filter { category in templates.contains { $0.category == category } }
    }

    private var filtered: [RideTemplate] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = sort.sorted(templates).filter { template in
            (category == nil || template.category == category)
                && (query.isEmpty || template.name.localizedCaseInsensitiveContains(query)
                    || template.category.title.localizedCaseInsensitiveContains(query))
        }
        return limit.map { Array(matches.prefix($0)) } ?? matches
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space12) {
            searchField
            HStack(spacing: CapyTheme.space8) {
                chips
                sortButton
            }
            // Issue #957: the rides share one card, with hairlines between them.
            if filtered.isEmpty {
                CapyEmptyState.row("No rides match.", systemImage: "magnifyingglass", framed: true)
            } else {
                CapyRowGroup {
                    ForEach(Array(filtered.enumerated()), id: \.element.id) { index, template in
                        if index > 0 { CapyRowDivider() }
                        row(template)
                    }
                }
            }
        }
    }

    private var searchField: some View {
        RideSearchField(text: $search)
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: CapyTheme.space8) {
                chip(String(localized: "All"), isSelected: category == nil) { category = nil }
                ForEach(categories, id: \.self) { item in
                    // Tapping the selected category again clears the filter, like the muscle chips.
                    chip(item.title, isSelected: category == item) {
                        category = category == item ? nil : item
                    }
                }
            }
        }
    }

    /// Steps alphabetical → time ascending → time descending → alphabetical.
    private var sortButton: some View {
        Button {
            sort = sort.next
        } label: {
            HStack(spacing: CapyTheme.space4) {
                Image(systemName: "arrow.up.arrow.down")
                Text(sortTitle)
            }
            .font(.capyLabel)
            .foregroundStyle(sort != .alphabetical ? CapyTheme.accentText : CapyTheme.ink)
            .padding(.horizontal, CapyTheme.space12)
            .frame(minHeight: 34)
            .capyChipBackground(isSelected: sort != .alphabetical)
            .frame(minHeight: CapyTheme.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Sort"))
        .accessibilityValue(Text(sortAccessibilityValue))
    }

    private var sortTitle: String {
        switch sort {
        case .alphabetical: String(localized: "A–Z")
        case .durationAscending: String(localized: "Time ↑")
        case .durationDescending: String(localized: "Time ↓")
        }
    }

    private var sortAccessibilityValue: String {
        switch sort {
        case .alphabetical: String(localized: "Alphabetical")
        case .durationAscending: String(localized: "Shortest first")
        case .durationDescending: String(localized: "Longest first")
        }
    }

    private func chip(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        CapyFilterChip(title: title, isSelected: isSelected, action: action)
    }
}

extension RideLibraryList {
    /// Rows as buttons calling `onSelect`; `selectedID` is highlighted.
    init(limit: Int? = nil, selectedID: String? = nil, onSelect: @escaping (RideTemplate) -> Void)
    where Row == AnyView {
        self.init(limit: limit) { template in
            AnyView(
                Button {
                    onSelect(template)
                } label: {
                    RideLibraryRow(template: template, isSelected: template.id == selectedID)
                }
                .buttonStyle(.plain)
            )
        }
    }
}

/// One library row: the name and the structure strip (issue #1000: no caption line).
struct RideLibraryRow: View {
    let template: RideTemplate
    var isSelected = false
    /// Where the row opens a page (the Ride tab, the library), like a recent ride's row; not
    /// in the picker, where a tap selects.
    var showsChevron = false

    var body: some View {
        HStack(spacing: CapyTheme.space12) {
            CapyAdaptiveStack(stackedSpacing: CapyTheme.space8) {
                // Issue #1000: the name alone; the strip shows the kind and length, and VoiceOver
                // still reads "category · duration · reference".
                Text(template.name)
                    .font(.capyRowTitle.weight(.medium))
                    .foregroundStyle(CapyTheme.ink)
                    .capySingleLine()
                    .frame(maxWidth: .infinity, alignment: .leading)
                RideTemplateStrip(template: template, height: 22)
                    .frame(width: 96)
            }
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.capyLabel.weight(.semibold))
                    .foregroundStyle(CapyTheme.accentText)
                    .accessibilityHidden(true)
            }
            if showsChevron {
                CapyRowChevron()
            }
        }
        .padding(.horizontal, CapyTheme.cardPadding)
        .padding(.vertical, CapyTheme.space12)
        .frame(minHeight: CapyTheme.rowHeight)
        // A row of the one list card (`CapyRowGroup`); the picked ride takes the `tint` wash.
        .background(isSelected ? CapyTheme.tint : CapyTheme.surface)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(template.name))
        .accessibilityValue(Text(template.caption))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The search field of the Ride tab's lists: the interval library (issue #463) and "All rides"
/// (issue #622).
struct RideSearchField: View {
    @Binding var text: String
    /// Issue #1022: "Search activities" while All rides lists every sport.
    var prompt: LocalizedStringKey = "Search rides"

    var body: some View {
        HStack(spacing: CapyTheme.space8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(CapyTheme.faint)
            TextField(prompt, text: $text)
                .foregroundStyle(CapyTheme.ink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                // Issue #879: Return reads "Search" and hides the keyboard, like dragging the list.
                .submitLabel(.search)
        }
        .padding(.horizontal, CapyTheme.space12)
        .frame(minHeight: CapyTheme.minTarget)
        .background(RoundedRectangle(cornerRadius: CapyTheme.radiusControlFiligree, style: .continuous)
            .fill(CapyTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: CapyTheme.radiusControlFiligree, style: .continuous)
            .strokeBorder(CapyTheme.hairline, lineWidth: CapyTheme.hairlineWidth))
    }
}
