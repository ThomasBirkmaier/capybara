import SwiftUI
import CapybaraTraining

/// Plan against actual on the block page's "Done" list (issue #980; first the Statistics
/// screen's Plan vs. actual segment, #505): one row of three `CapyFigure`s from
/// `PlanAdherence.Summary` (issue #1033, formerly grey tiles), plan completion, extra work and
/// sets with full reps. RPE against the plan has its own list behind the "Effort vs. plan" tile.
/// `nil` figures always render "—".
struct PlanActualKPIView: View {
    let summary: PlanAdherence.Summary

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space12) {
            StatsCardTitle("Plan vs. actual")
            CapyTileRow {
                CapyFigure(title: String(localized: "Plan completion"), value: completionValue)
                extraWorkFigure
                CapyFigure(title: String(localized: "Sets with full reps"), value: repsValue, tint: repsTint)
            }
        }
    }

    // MARK: - Figures

    private var completionValue: String {
        summary.planCompletion.map(IOSFormat.wholePercent) ?? "—"
    }

    private var repsValue: String {
        IOSFormat.fullRepsRatio(summary.fullRepsSets, of: summary.repsComparedSets)
    }

    /// The only figure whose caption alone doesn't disambiguate its two counts — pairs the compact
    /// "exercises · sets" value with a spelled-out accessibility label.
    private var extraWorkFigure: some View {
        CapyFigure(title: String(localized: "Extra work"), value: extraWorkValue)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(extraWorkAccessibilityLabel)
    }

    private var extraWorkValue: String {
        "\(IOSFormat.countBadge(summary.extraExercises)) · \(IOSFormat.countBadge(summary.extraSets))"
    }

    private var extraWorkAccessibilityLabel: String {
        let exercises = CountText.exercises(summary.extraExercises)
        return String(localized: "\(exercises) and \(CountText.sets(summary.extraSets)) beyond the plan")
    }

    // MARK: - Tint

    /// Only a figure that deviates is colored (design language §6 "Figures"): sets short of their
    /// reps in `cautionText`, all at full reps in `ink`.
    private var repsTint: Color? {
        guard summary.repsComparedSets > 0, summary.fullRepsSets < summary.repsComparedSets else { return nil }
        return CapyTheme.cautionText
    }
}
