import SwiftUI
import CapybaraTraining

/// The preview of a history file from Claude (issue #590), inside `ClaudePlanImportSheet`: the
/// period and totals, the warnings, the heaviest set of every main lift, the new exercises and
/// one row per past block. "Import" (the sheet's toolbar) creates exactly these blocks, closed.
struct ClaudeHistoryPreview: View {
    let summary: InterchangeHistorySummary
    /// Set when "Import" found the store changed since the preview (e.g. an overlapping block).
    let importError: String?
    var prefs = WeightUnitPreference()

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: CapyTheme.space4) {
                if let period = period(summary.firstDay, summary.lastDay) {
                    Text(verbatim: period)
                        .font(.capyCardTitle)
                }
                Text(verbatim: overviewLine)
                    .font(.subheadline)
                    .foregroundStyle(CapyTheme.muted)
                if let source = summary.source {
                    Text("From \(source)")
                        .font(.caption)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
            .capyListRow()
        } footer: {
            Text("Added as finished blocks under Earlier blocks. They count like training logged here.")
        }
        if let importError {
            Section {
                issueLabel(importError, isError: true)
                    .capyListRow()
            }
        }
        if !summary.warnings.isEmpty {
            Section("Warnings") {
                ForEach(Array(summary.warnings.enumerated()), id: \.offset) { _, warning in
                    issueLabel(warning.line, isError: false)
                        .capyListRow()
                }
            }
        }
        if !summary.topSets.isEmpty {
            Section("Heaviest sets") {
                ForEach(Array(summary.topSets.enumerated()), id: \.offset) { _, top in
                    LabeledContent {
                        Text(verbatim: "\(weightText(top.weightKg)) × \(top.reps)")
                            .monospacedDigit()
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: top.exerciseName)
                            Text(verbatim: top.date.formatted(date: .abbreviated, time: .omitted))
                                .font(.caption)
                                .foregroundStyle(CapyTheme.muted)
                        }
                    }
                    .capyListRow()
                }
            }
        }
        if !summary.newExerciseNames.isEmpty {
            Section {
                ForEach(Array(summary.newExerciseNames.enumerated()), id: \.offset) { _, name in
                    Text(verbatim: name)
                        .capyListRow()
                }
            } header: {
                Text("New exercises")
            } footer: {
                Text("Added to your exercise library together with the blocks.")
            }
        }
        Section("Blocks") {
            ForEach(Array(summary.blocks.enumerated()), id: \.offset) { _, block in
                blockRow(block)
                    .capyListRow()
            }
        }
    }

    /// "2 blocks · 24 days · 310 sets".
    private var overviewLine: String {
        [Self.blocks(summary.blocks.count), Self.days(summary.totalTrainedDays), Self.sets(summary.totalSets)]
            .joined(separator: " · ")
    }

    private func blockRow(_ block: InterchangeHistorySummary.Block) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: block.name)
                .font(.body.weight(.semibold))
            if let period = period(block.firstDay, block.lastDay) {
                Text(verbatim: period)
                    .font(.caption)
                    .foregroundStyle(CapyTheme.muted)
            }
            Text(verbatim: blockLine(block))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(CapyTheme.muted)
        }
    }

    /// "4 weeks · 12 days · 1 skipped · 150 sets".
    private func blockLine(_ block: InterchangeHistorySummary.Block) -> String {
        var parts = [Self.weeks(block.weeks), Self.days(block.trainedDays)]
        if block.skippedDays > 0 {
            parts.append(String(localized: "\(block.skippedDays) skipped"))
        }
        parts.append(Self.sets(block.sets))
        return parts.joined(separator: " · ")
    }

    // The singular for exactly one, else the plural with the number.
    private static func blocks(_ count: Int) -> String {
        count == 1 ? String(localized: "1 block") : String(localized: "\(count) blocks")
    }

    private static func weeks(_ count: Int) -> String {
        count == 1 ? String(localized: "1 week") : String(localized: "\(count) weeks")
    }

    private static func days(_ count: Int) -> String {
        count == 1 ? String(localized: "1 day") : String(localized: "\(count) days")
    }

    private static func sets(_ count: Int) -> String {
        count == 1 ? String(localized: "1 set") : String(localized: "\(count) sets")
    }

    private func period(_ first: Date?, _ last: Date?) -> String? {
        guard let first, let last else { return nil }
        let start = first.formatted(date: .abbreviated, time: .omitted)
        let end = last.formatted(date: .abbreviated, time: .omitted)
        return start == end ? start : "\(start) – \(end)"
    }

    private func weightText(_ kilograms: Double) -> String {
        "\(IOSFormat.weight(kilograms, unit: prefs.unit)) \(prefs.unit.unitLabel)"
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
