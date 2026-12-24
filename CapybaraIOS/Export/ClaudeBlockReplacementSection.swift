import SwiftUI
import CapybaraTraining

/// Issue #720: the part of a Claude block plan preview about the block the plan replaces. A plan
/// that names it (`replacesBlockId`) says so; a plan that only matches an unstarted block offers
/// "Update existing block instead" next to "Create block". Below, what changes, old → new: per
/// week the days that come, go or change, and per day the exercises added, removed or changed
/// (a day that goes is one line with the number of its exercises).
struct ClaudeBlockReplacementSection: View {
    let replacement: InterchangeBlockReplacement
    let diff: InterchangeBlockDiff?
    /// "3 × 5 @ 8 · 1 × 5+ @ 9" for one exercise, as the weeks list shows it.
    let setsText: (InterchangePlanSummary.ExerciseLine) -> String
    let weightText: (Double) -> String
    /// Set while the plan doesn't name the block: "Update existing block instead" sets it, and
    /// the question it raises shows at that button (issue #1098).
    var confirmsUpdate: Binding<Bool>?
    /// What the confirmed question does.
    var onUpdate: () -> Void = {}
    var isUpdating = false

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: CapyTheme.space4) {
                Text(verbatim: replacement.blockName)
                    .font(.capyCardTitle)
                Text(verbatim: period)
                    .font(.subheadline)
                    .foregroundStyle(CapyTheme.muted)
                Text(explanation)
                    .font(.footnote)
                    .foregroundStyle(CapyTheme.muted)
            }
            .capyListRow()
            if let confirmsUpdate {
                Button {
                    confirmsUpdate.wrappedValue = true
                } label: {
                    Label("Update existing block instead", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(isUpdating)
                .capyListRow()
                .replaceBlockQuestion(isPresented: confirmsUpdate, name: replacement.blockName, onReplace: onUpdate)
            }
        } header: {
            Text(replacement.isExplicit ? "Updates existing block" : "Existing block")
        }
        if let diff {
            ClaudeBlockChangesSections(diff: diff, setsText: setsText, weightText: weightText)
        }
    }

    private var period: String {
        let start = replacement.firstDay.formatted(date: .abbreviated, time: .omitted)
        let end = replacement.lastDay.formatted(date: .abbreviated, time: .omitted)
        return start == end ? start : "\(start) – \(end)"
    }

    private var explanation: String {
        if replacement.isExplicit {
            return String(localized: """
                Nothing of this block has been trained yet. The plan replaces its weeks, days, exercises, \
                rides, start 1RMs and note; the block itself stays.
                """)
        }
        return String(localized: """
            This block hasn't begun yet and covers the same days. Instead of a second block, you can \
            update it with this plan; the block itself stays.
            """)
    }
}
