import SwiftUI
import CapybaraTraining

/// The preview of a focus from Claude (issue #658), inside `ClaudePlanImportSheet`: who set it,
/// when it begins (#1146), its note, the warnings, and per lift, the bike and each weekly goal what it was and what it
/// becomes. "Apply" (the sheet's toolbar) stores it as the newest focus; nothing else changes.
struct ClaudeFocusPreview: View {
    let focus: InterchangeValidatedFocus
    let unit: UnitSystem
    /// Set when "Apply" found the data changed since the preview.
    let importError: String?

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: CapyTheme.space4) {
                Text("Focus")
                    .font(.capyCardTitle)
                if let createdBy = focus.plan.createdBy, !createdBy.isEmpty {
                    Text("Set by \(createdBy)")
                        .font(.caption)
                        .foregroundStyle(CapyTheme.muted)
                }
                // Issue #1146: when it begins; the earlier focus stays in force until then.
                if let from = focus.focus.from {
                    Text("Applies from \(FocusText.day(from))")
                        .font(.caption.weight(focus.startChanged ? .semibold : .regular))
                        .foregroundStyle(focus.startChanged ? CapyTheme.accentText : CapyTheme.muted)
                } else if focus.startChanged {
                    Text("Applies at once")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CapyTheme.accentText)
                }
            }
            .capyListRow()
        } footer: {
            Text("Only the focus changes. Nothing in your blocks or logged training changes.")
        }
        if let importError {
            Section {
                issueLabel(importError, isError: true)
                    .capyListRow()
            }
        }
        if !focus.warnings.isEmpty {
            Section("Warnings") {
                ForEach(Array(focus.warnings.enumerated()), id: \.offset) { _, warning in
                    issueLabel(warning.line, isError: false)
                        .capyListRow()
                }
            }
        }
        if focus.noteChanged {
            Section("Claude's note") {
                if let note = focus.focus.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                    Text(verbatim: note)
                        .font(.callout)
                        .capyListRow()
                } else {
                    // Review import 9: the new focus drops the note the current one has.
                    Text("The current note is removed.")
                        .font(.callout)
                        .foregroundStyle(CapyTheme.muted)
                        .capyListRow()
                }
            }
        }
        if !focus.entries.isEmpty {
            Section("What changes") {
                ForEach(focus.entries) { change in
                    entryRow(change)
                        .capyListRow()
                }
            }
        }
        if !focus.weekly.isEmpty {
            Section("Every week") {
                ForEach(focus.weekly) { change in
                    weeklyRow(change)
                        .capyListRow()
                }
            }
        }
    }

    private func entryRow(_ change: InterchangeValidatedFocus.EntryChange) -> some View {
        let isRide = change.subject == .ride
        return HStack(alignment: .top, spacing: CapyTheme.space12) {
            CapyIconBadge(systemImage: isRide ? "bicycle" : "dumbbell.fill")
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: isRide ? String(localized: "Bike") : change.name)
                    .font(.capyCardTitle)
                if let new = change.new {
                    Text(verbatim: FocusText.entry(new, isRide: isRide, unit: unit))
                        .font(.subheadline.weight(change.isChanged ? .semibold : .regular))
                        .foregroundStyle(change.isChanged ? CapyTheme.accentText : CapyTheme.muted)
                } else {
                    Text("Removed from the focus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CapyTheme.cautionText)
                }
                oldLine(change, isRide: isRide)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func oldLine(_ change: InterchangeValidatedFocus.EntryChange, isRide: Bool) -> some View {
        if !change.isChanged {
            Text("Unchanged")
                .font(.caption)
                .foregroundStyle(CapyTheme.muted)
        } else if let old = change.old {
            Text("Was: \(FocusText.entry(old, isRide: isRide, unit: unit))")
                .font(.caption)
                .foregroundStyle(CapyTheme.muted)
        } else {
            Text("New")
                .font(.caption)
                .foregroundStyle(CapyTheme.muted)
        }
    }

    private func weeklyRow(_ change: InterchangeValidatedFocus.WeeklyChange) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space12) {
            let goal = AthleteFocus.WeeklyGoal(measure: change.measure, minimum: change.new ?? change.old ?? 0)
            Text(verbatim: FocusText.weeklyTitle(goal))
                .font(.capyLabel)
                .foregroundStyle(change.new == nil ? CapyTheme.muted : CapyTheme.ink)
                .strikethrough(change.new == nil)
            Spacer(minLength: CapyTheme.space8)
            Text(verbatim: weeklyChangeText(change))
                .font(.caption)
                .foregroundStyle(change.isChanged ? CapyTheme.accentText : CapyTheme.muted)
        }
        .accessibilityElement(children: .combine)
    }

    private func weeklyChangeText(_ change: InterchangeValidatedFocus.WeeklyChange) -> String {
        switch (change.old, change.new) {
        case (nil, .some):
            return String(localized: "New")
        case (.some, nil):
            return String(localized: "Removed")
        case let (.some(old), .some(new)) where old != new:
            return String(localized: "Was \(FocusText.weeklyValue(old, change.measure))")
        default:
            return String(localized: "Unchanged")
        }
    }

    private func issueLabel(_ text: String, isError: Bool) -> some View {
        Label {
            Text(verbatim: text)
                .font(.footnote)
        } icon: {
            Image(systemName: isError ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(isError ? CapyTheme.destructive : CapyTheme.cautionText)
        }
    }
}
