import SwiftUI
import CapybaraTraining

/// The KPI head of the Statistics screen's **Plan vs. actual** segment (issue #505, which merged
/// the former Daily and Plan segments): four `KPITile`s summarizing `PlanAdherence.Summary`, then
/// the RPE deviation per main lift. Whole-block scope regardless of the Distribution segment's
/// cycle picker; `PlanAdherenceDayGrid` follows below it with the per-day detail. `nil` figures
/// always render "—". The RPE deviation is in RPE points ("+0.5"), never a percentage — RPE counts
/// reps in reserve and is no ratio scale — and its sign is always explicit in the text, so the
/// tile icon's tint is only ever a subtle second cue, never the sole carrier of direction.
struct PlanActualKPIView: View {
    let summary: PlanAdherence.Summary

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Two tiles in a row; one at the accessibility sizes, where a tile needs the whole width.
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible()), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.rowGap) {
            StatsCardTitle("Plan vs. actual")
            LazyVGrid(columns: columns, spacing: CapyTheme.space12) {
                KPITile(
                    systemImage: "checkmark.circle", value: completionValue, caption: "Plan completion",
                    compact: true
                )
                extraWorkTile
                KPITile(
                    systemImage: "repeat", value: repsValue, caption: "Sets with full reps",
                    tint: repsTint, compact: true
                )
                KPITile(
                    systemImage: "gauge", value: rpeValue, caption: "RPE vs. plan",
                    tint: rpeTint(summary.rpeDeviation), compact: true
                )
            }
            if !summary.mainLifts.isEmpty {
                mainLiftRows
            }
        }
    }

    // MARK: - KPI tiles

    private var completionValue: String {
        summary.planCompletion.map(IOSFormat.wholePercent) ?? "—"
    }

    private var repsValue: String {
        IOSFormat.fullRepsRatio(summary.fullRepsSets, of: summary.repsComparedSets)
    }

    private var rpeValue: String {
        summary.rpeDeviation.map { IOSFormat.signedRPEPoints($0) } ?? "—"
    }

    /// The only tile whose caption alone doesn't disambiguate its two counts — pairs the compact
    /// "exercises · sets" value with a spelled-out accessibility label.
    private var extraWorkTile: some View {
        KPITile(systemImage: "plus.circle", value: extraWorkValue, caption: "Extra work", compact: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(extraWorkAccessibilityLabel)
    }

    private var extraWorkValue: String {
        "\(IOSFormat.countBadge(summary.extraExercises)) · \(IOSFormat.countBadge(summary.extraSets))"
    }

    private var extraWorkAccessibilityLabel: String {
        "\(summary.extraExercises) extra exercises, \(summary.extraSets) extra sets beyond the plan"
    }

    // MARK: - Per main lift

    /// One row per main lift: its name and the mean RPE deviation over its rated sets.
    private var mainLiftRows: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            Rectangle()
                .fill(CapyTheme.hairline)
                .frame(height: CapyTheme.hairlineWidth)
            Text("RPE vs. plan per main lift")
                .font(.capySubhead)
                .foregroundStyle(CapyTheme.muted)
            ForEach(summary.mainLifts) { lift in
                HStack {
                    Text(lift.name)
                        .foregroundStyle(CapyTheme.ink)
                    Spacer()
                    Text(verbatim: IOSFormat.signedRPEPoints(lift.rpeDeviation))
                        .monospacedDigit()
                        .foregroundStyle(rpeTextTint(lift.rpeDeviation))
                    Text("RPE")
                        .foregroundStyle(CapyTheme.muted)
                }
                .font(.capyRowSubtitle)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.top, CapyTheme.space4)
    }

    // MARK: - Tints

    /// All sets at full reps reads as success, anything short of it as a gentle warning.
    private var repsTint: Color {
        guard summary.repsComparedSets > 0 else { return CapyTheme.muted }
        return summary.fullRepsSets == summary.repsComparedSets ? CapyTheme.success : CapyTheme.caution
    }

    /// A subtle second cue (issue #274): within a quarter RPE point of the plan is on plan;
    /// harder than planned warns, easier is neutral. The explicit sign in the text already
    /// carries the direction.
    private func rpeTint(_ value: Double?) -> Color {
        guard let value else { return CapyTheme.muted }
        if abs(value) < 0.25 { return CapyTheme.success }
        return value > 0 ? CapyTheme.caution : CapyTheme.muted
    }

    /// The same cue for a figure set as text: warnings use the readable caution text color.
    private func rpeTextTint(_ value: Double) -> Color {
        if abs(value) < 0.25 { return CapyTheme.success }
        return value > 0 ? CapyTheme.cautionText : CapyTheme.ink
    }
}
