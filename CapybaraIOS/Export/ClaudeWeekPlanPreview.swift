import SwiftUI
import CapybaraTraining

/// The preview of a week plan from Claude (issue #518), inside `ClaudePlanImportSheet`: the block
/// and week, Claude's reasoning, the warnings, the adjusted 1RM factors (issue #603), and one row
/// per named day with its date and note before and after. "Apply" (the sheet's toolbar) writes
/// exactly these changes.
struct ClaudeWeekPlanPreview: View {
    let plan: InterchangeValidatedWeekPlan
    /// Set when "Apply" found the data changed since the preview.
    let importError: String?

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: CapyTheme.space4) {
                Text(verbatim: plan.blockName.isEmpty ? String(localized: "Unnamed block") : plan.blockName)
                    .font(.capyCardTitle)
                Text(verbatim: plan.weekName)
                    .font(.subheadline)
                    .foregroundStyle(CapyTheme.muted)
                if let createdBy = plan.plan.createdBy, !createdBy.isEmpty {
                    Text("Planned by \(createdBy)")
                        .font(.caption)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
            .capyListRow()
        } footer: {
            if plan.factorChanges.isEmpty {
                Text("Only these days change: their date, note and start time. Nothing is added or deleted.")
            } else if plan.changes.isEmpty {
                Text("Only the exercise values below change. Nothing is added or deleted.")
            } else {
                // swiftlint:disable:next line_length
                Text("Only these days (date, note, start time) and the exercise values below change. Nothing is added or deleted.")
            }
        }
        if let importError {
            Section {
                issueLabel(importError, isError: true)
                    .capyListRow()
            }
        }
        if !plan.warnings.isEmpty {
            Section("Warnings") {
                ForEach(Array(plan.warnings.enumerated()), id: \.offset) { _, warning in
                    issueLabel(warning.line, isError: false)
                        .capyListRow()
                }
            }
        }
        if let note = plan.plan.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            Section("Claude's note") {
                Text(verbatim: note)
                    .font(.callout)
                    .capyListRow()
            }
        }
        ClaudeFactorChangesSection(changes: plan.factorChanges)
        if !plan.changes.isEmpty {
            Section("Days") {
                ForEach(plan.changes, id: \.dayId) { change in
                    changeRow(change)
                        .capyListRow()
                }
            }
        }
    }

    private func changeRow(_ change: InterchangeValidatedWeekPlan.Change) -> some View {
        HStack(alignment: .top, spacing: CapyTheme.space12) {
            CapyIconBadge(systemImage: change.isCycling ? "bicycle" : "dumbbell.fill")
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: sessionName(change))
                    .font(.capyCardTitle)
                if change.movesDate {
                    Text(verbatim: "\(dayText(change.oldDate)) → \(dayText(change.newDate))")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CapyTheme.accentText)
                } else {
                    Text("Stays on \(dayText(change.oldDate))")
                        .font(.subheadline)
                        .foregroundStyle(CapyTheme.muted)
                }
                if change.changesStart {
                    // Issue #942: the start time the plan gives the session, or takes away.
                    Group {
                        if let minute = change.newStartMinute {
                            Text("Starts at \(PlannedStartTime.label(minute))")
                        } else {
                            Text("Start time removed")
                        }
                    }
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(CapyTheme.accentText)
                }
                if let newNote = change.newNote {
                    if newNote.isEmpty {
                        Text("Note removed")
                            .font(.caption)
                            .foregroundStyle(CapyTheme.muted)
                    } else {
                        Text("Note: \(newNote)")
                            .font(.caption)
                            .foregroundStyle(CapyTheme.muted)
                    }
                } else if !change.oldNote.isEmpty {
                    Text("Note: \(change.oldNote)")
                        .font(.caption)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private func sessionName(_ change: InterchangeValidatedWeekPlan.Change) -> String {
        guard change.isCycling else { return String(localized: "Strength") }
        guard let name = change.rideName, !name.isEmpty else { return String(localized: "Ride") }
        return name
    }

    private func dayText(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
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
