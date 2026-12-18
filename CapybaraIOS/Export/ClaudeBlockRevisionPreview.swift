import SwiftUI
import CapybaraTraining

/// The preview of a revision of the running block from Claude (issue #762), inside
/// `ClaudePlanImportSheet`: the block, Claude's reasoning, what stays untouched (every trained
/// day), the warnings, an extension or a shortening (#855) of the block said plainly, the new
/// exercises, the adjusted 1RM factors and replaced ride templates, then per week and day what
/// changes, old → new. "Apply" (the sheet's toolbar) writes exactly these changes.
struct ClaudeBlockRevisionPreview: View {
    let revision: InterchangeValidatedBlockRevision
    /// Set when "Apply" found the data changed since the preview.
    let importError: String?
    let setsText: (InterchangePlanSummary.ExerciseLine) -> String
    let weightText: (Double) -> String

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: CapyTheme.space4) {
                Text(verbatim: revision.blockName.isEmpty ? String(localized: "Unnamed block") : revision.blockName)
                    .font(.capyCardTitle)
                Text(verbatim: summaryLine)
                    .font(.subheadline)
                    .foregroundStyle(CapyTheme.muted)
                if let createdBy = revision.plan.createdBy, !createdBy.isEmpty {
                    Text("Planned by \(createdBy)")
                        .font(.caption)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
            .capyListRow()
        } footer: {
            Text(keptText)
        }
        if let importError {
            Section {
                issueLabel(importError, isError: true)
                    .capyListRow()
            }
        }
        if revision.extendsBlock {
            Section {
                Label {
                    Text(verbatim: extensionText)
                        .font(.callout)
                } icon: {
                    Image(systemName: "calendar.badge.plus")
                        .foregroundStyle(CapyTheme.muted)
                }
                .capyListRow()
            } header: {
                Text("Longer block")
            }
        }
        if revision.shortensBlock {
            Section {
                Label {
                    Text(verbatim: shorteningText)
                        .font(.callout)
                } icon: {
                    Image(systemName: "calendar.badge.minus")
                        .foregroundStyle(CapyTheme.muted)
                }
                .capyListRow()
            } header: {
                Text("Shorter block")
            }
        }
        if !otherWarnings.isEmpty {
            Section("Warnings") {
                ForEach(Array(otherWarnings.enumerated()), id: \.offset) { _, warning in
                    issueLabel(warning.line, isError: false)
                        .capyListRow()
                }
            }
        }
        if let note = revision.plan.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            Section("Claude's note") {
                Text(verbatim: note)
                    .font(.callout)
                    .capyListRow()
            }
        }
        if !newExerciseNames.isEmpty {
            Section {
                ForEach(Array(newExerciseNames.enumerated()), id: \.offset) { _, name in
                    Text(verbatim: name)
                        .font(.body.weight(.semibold))
                        .capyListRow()
                }
            } header: {
                Text("New exercises")
            } footer: {
                Text("Added to your exercise library together with the changes.")
            }
        }
        ClaudeFactorChangesSection(changes: revision.factorChanges)
        ClaudeTemplateReplacementsSection(replacements: revision.templateReplacements)
        if let diff = revision.diff {
            ClaudeBlockChangesSections(
                diff: diff, setsText: setsText, weightText: weightText,
                unchangedText: "Nothing in the block changes."
            )
        }
    }

    /// "3 days change · 1 removed · 2 new".
    private var summaryLine: String {
        let operations = revision.operations
        let changed = operations.filter { $0.kind == .change }.count
        let removed = operations.filter { $0.kind == .remove }.count
        let added = operations.filter { $0.kind == .add }.count
        var parts: [String] = []
        if changed == 1 { parts.append(String(localized: "1 day changes")) }
        if changed > 1 { parts.append(String(localized: "\(changed) days change")) }
        if removed > 0 { parts.append(String(localized: "\(removed) removed")) }
        if added > 0 { parts.append(String(localized: "\(added) new")) }
        if parts.isEmpty { return String(localized: "Only factors change") }
        return parts.joined(separator: " · ")
    }

    private var keptText: String {
        let locked = revision.lockedDayCount
        if locked == 0 {
            return String(localized: "Only the days below change. Everything else stays as it is.")
        }
        if locked == 1 {
            return String(localized: """
                Only the days below change. The day already trained, skipped or past stays exactly as it is, \
                with every logged set; so do the block's 1RMs.
                """)
        }
        return String(localized: """
            Only the days below change. The \(locked) days already trained, skipped or past stay exactly as they \
            are, with every logged set; so do the block's 1RMs.
            """)
    }

    private var extensionText: String {
        let names = revision.newWeekNames.joined(separator: ", ")
        if revision.newWeekNames.count == 1 {
            return String(localized: "The block gets one more week at its end: \(names).")
        }
        return String(localized: "The block gets \(revision.newWeekNames.count) more weeks at its end: \(names).")
    }

    /// Issue #855: "W5 is removed. The weeks after it move up. The block now ends on 3 Jan 2027."
    private var shorteningText: String {
        let names = revision.removedWeekNames.joined(separator: ", ")
        let single = revision.removedWeekNames.count == 1
        var removed = single
            ? String(localized: "\(names) is removed.") : String(localized: "\(names) are removed.")
        let finalNames = revision.finalWeekNames
        if let first = revision.removedWeekIndices.first, finalNames.dropFirst(first).contains(where: { $0 != nil }) {
            removed += " " + (single
                ? String(localized: "The weeks after it move up.") : String(localized: "The weeks after them move up."))
        }
        guard let lastDay = revision.lastDay else { return removed }
        let end = lastDay.formatted(date: .abbreviated, time: .omitted)
        return removed + " " + String(localized: "The block now ends on \(end).")
    }

    /// The extension and the shortening have their own sections above.
    private var otherWarnings: [InterchangePlanIssue] {
        revision.warnings.filter { $0.code != .revisionExtendsBlock && $0.code != .revisionShortensBlock }
    }

    private var newExerciseNames: [String] {
        (revision.plan.newExercises ?? []).map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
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
