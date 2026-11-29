import SwiftUI
import EventKit

/// Half-sheet listing writable calendars grouped by source (issue #392), presented by
/// `CalendarExportToolbar` after calendar access is granted. Mirrors `OptionPickerSheet`'s
/// presentation/styling: a themed `.medium` sheet whose rows hand the tapped calendar back and
/// dismiss — the caller performs the write in `onSelect`, so no second presentation races this
/// one. The last calendar exported to (if it still exists) carries a checkmark, mirroring
/// `OptionPickerSheet`'s selection glyph — this sheet has no persistent "selection" of its own,
/// tapping any row both picks and commits.
struct CalendarPickerSheet: View {
    /// One calendar source's (iCloud, Google, On My iPhone, …) writable calendars.
    struct SourceGroup: Identifiable {
        let source: String
        let calendars: [EKCalendar]
        var id: String { source }
    }

    let groups: [SourceGroup]
    /// The last-used calendar's identifier — an identifier that no longer resolves to any
    /// calendar in `groups` just means no row gets the checkmark.
    let lastUsedIdentifier: String
    let onSelect: (EKCalendar) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if groups.isEmpty {
                    ContentUnavailableView(
                        "No writable calendars",
                        systemImage: "calendar.badge.exclamationmark",
                        description: Text("Add a calendar that allows changes in the Calendar app first.")
                    )
                } else {
                    List {
                        ForEach(groups) { group in
                            Section(group.source) {
                                ForEach(group.calendars, id: \.calendarIdentifier) { calendar in
                                    Button {
                                        onSelect(calendar)
                                        dismiss()
                                    } label: {
                                        row(calendar)
                                    }
                                    // Plain, else the borderless list style tints the whole label —
                                    // the .primary/.secondary hierarchy must resolve inside, as in
                                    // OptionPickerSheet's row.
                                    .buttonStyle(.plain)
                                    .capyListRow()
                                }
                            }
                        }
                    }
                    .capyListBackground()
                }
            }
            .navigationTitle("Add to Calendar")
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

    private func row(_ calendar: EKCalendar) -> some View {
        HStack(spacing: CapyTheme.space12) {
            // EKCalendar.cgColor is `null_unspecified` in the SDK header, so Swift imports it as
            // CGColor! — an implicitly-unwrapped optional that traps on nil like a bare `!`.
            // Guard it and fall back to a neutral swatch instead of dereferencing directly.
            Circle()
                .fill(calendar.cgColor.map(Color.init(cgColor:)) ?? CapyTheme.separator)
                .frame(width: 10, height: 10)
            Text(calendar.title)
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
            if calendar.calendarIdentifier == lastUsedIdentifier {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(CapyTheme.accent)
            }
        }
        .contentShape(Rectangle())
    }
}
