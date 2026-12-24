import SwiftUI
import SwiftData
import CapybaraTraining

/// An exercise's all-time progress (issue #431): the Statistics screen's Exercise segment in its
/// "All time" scope, the Progress tab's exercise and lift pages, and the 1RM history screen.
/// Where `LiftProgressionView` plots one block's plan-vs-actual by session index, this plots what
/// was actually logged across every block against a real date axis (`ExerciseHistory`): a loaded
/// reps exercise gets a header of three tiles (best lift, highest estimate, tracked 1RM), a
/// logged-max chart with its all-time-best step line and — for a main lift, or once any day
/// carries an RPE-based estimate — an estimated-1RM chart with the tracked-1RM step line; a
/// bodyweight reps exercise charts its max reps, a `.time` exercise its longest hold.
///
/// Emits its views directly (header, then one card per chart) so the host stack sets the spacing,
/// like `LiftProgressionView`. Per-chart builders live in `ExerciseHistoryView+Charts.swift`.
/// A host may pass a `headline` (Progress › a lift, #957): it then leads the header card, with
/// the three figures below a hairline, as in the design language's lift screen.
struct ExerciseHistoryView: View {
    let exercise: Exercise
    var prefs = WeightUnitPreference()
    /// The lift's headline figure on top of the header card; nil shows the figures alone.
    var headline: ExerciseHistoryHeadline?

    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var allPhysiology: [StrengthSnapshot]
    @Query private var profiles: [AthleteProfile]

    @ScaledMetric(relativeTo: .body) var chartHeight: CGFloat = 220
    /// Issue #734: the athlete's load curves, learned once for this view.
    @State private var curveMemo = LoadCurveMemo()

    private var snapshots: [StrengthSnapshot] {
        // Issue #579: the exercise's own athlete, a coached athlete's or the own.
        let profileID = exercise.profile?.id ?? profiles.ownProfile?.id
        return allPhysiology.filter { $0.profile?.id == profileID }
    }

    var body: some View {
        let snapshots = self.snapshots
        let curves = curveMemo.curves(for: exercise.profile ?? profiles.ownProfile)
        let points = ExerciseHistory.points(
            for: exercise, allMetrics: allMetrics, snapshots: snapshots,
            increment: prefs.effectiveStepKg, oneRMIncrement: prefs.oneRMIncrementKg, curves: curves
        )
        if points.isEmpty {
            if let headline {
                CapyCard { ExerciseHistoryHeadlineView(headline: headline) }
            }
            CapyEmptyState.card(
                "No history yet",
                message: "Complete a session with this exercise to start its all-time history."
            )
        } else {
            let charts = ExerciseHistory.charts(for: exercise, points: points)
            let summary = ExerciseHistory.summary(
                of: points, exercise: exercise, allMetrics: allMetrics, snapshots: snapshots
            )
            let changes = exercise.kind == .mainLift
                ? OneRepMax.changePoints(for: exercise.id, snapshots: snapshots)
                : []
            // The running estimate (issue #664) exists for main lifts only.
            let running = exercise.kind == .mainLift
                ? OneRepMaxEstimate.states(for: exercise, curves: curves) : []
            header(summary, showsFigures: charts.contains(.loggedMax))
            // Issue #735: a variation's factor next to what its own sets say.
            if exercise.kind == .variation,
               let factor = FactorEstimate.variationFactor(of: exercise, among: allMetrics, curves: curves) {
                VariationFactorLine(
                    variation: exercise, factor: factor,
                    baseName: allMetrics.first { $0.id == factor.baseId }?.name ?? ""
                )
            }
            ForEach(charts, id: \.self) { chart in
                switch chart {
                case .loggedMax: loggedMaxCard(points)
                case .estimatedOneRM:
                    // Issue #734: which curve the estimates read, for every lift planned against a
                    // 1RM, behind the card's ⓘ (M4 of the consistency review).
                    estimatedCard(
                        points, changes: changes, running: running,
                        info: OneRepMax.treatAsMainLift(exercise)
                            ? [LoadCurveInfo.line(curves.learned(for: exercise))] : []
                    )
                case .maxReps: maxRepsCard(points)
                case .longestHold: longestHoldCard(points)
                case .addedWeight: addedWeightCard(points)
                }
            }
        }
    }

    // MARK: - Header

    /// The header card: the host's headline, then the three summary figures of a loaded reps
    /// exercise below a hairline (#957); a figure is omitted when its value doesn't exist (no
    /// rated set yet, not a main lift), and the card when neither headline nor figure does.
    @ViewBuilder private func header(_ summary: ExerciseHistory.Summary, showsFigures: Bool) -> some View {
        let hasFigures = showsFigures
            && (summary.bestLift != nil || summary.bestEstimate != nil || summary.trackedOneRM != nil)
        if headline != nil || hasFigures {
            CapyCard {
                VStack(alignment: .leading, spacing: CapyTheme.space12) {
                    if let headline {
                        ExerciseHistoryHeadlineView(headline: headline)
                    }
                    if headline != nil && hasFigures {
                        Rectangle()
                            .fill(CapyTheme.separator)
                            .frame(height: CapyTheme.hairlineWidth)
                            .accessibilityHidden(true)
                    }
                    if hasFigures {
                        // Side by side, each a third of the width (issue #707); one under the
                        // other only at the accessibility sizes.
                        CapyAdaptiveStack(
                            alignment: .top, spacing: CapyTheme.space12, stackedSpacing: CapyTheme.space8
                        ) {
                            tiles(summary)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    @ViewBuilder private func tiles(_ summary: ExerciseHistory.Summary) -> some View {
        let unit = prefs.unit
        if let best = summary.bestLift {
            tile(
                title: "Best lift",
                value: bestLiftText(best, unit: unit),
                caption: best.date.formatted(date: .abbreviated, time: .omitted)
            )
        }
        if let estimate = summary.bestEstimate {
            tile(
                title: "Highest estimate",
                value: "\(IOSFormat.weight(Self.oneDecimal(unit.fromKg(estimate.value)))) \(unit.unitLabel)",
                caption: estimate.date.formatted(date: .abbreviated, time: .omitted)
            )
        }
        if let tracked = summary.trackedOneRM {
            tile(
                title: "Tracked 1RM",
                value: "\(IOSFormat.weight(tracked, unit: unit)) \(unit.unitLabel)",
                caption: summary.trackedSource?.caption ?? String(localized: "Entered")
            )
        }
    }

    /// An RPE-table estimate is not a loadable weight — one decimal is plenty ("148.8", not "148.81").
    private static func oneDecimal(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }

    /// "100 kg × 5", or just "100 kg" when the top set has no rep count.
    private func bestLiftText(_ best: ExerciseHistory.BestLift, unit: UnitSystem) -> String {
        let weight = "\(IOSFormat.weight(best.weight, unit: unit)) \(unit.unitLabel)"
        guard let reps = best.reps, reps > 0 else { return weight }
        return "\(weight) × \(reps)"
    }

    /// One figure of the header (#957): its name and date small and `muted`, the value strong
    /// with its unit small, side by side with the others in the card, no tile of its own.
    private func tile(title: LocalizedStringKey, value: String, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
                .lineLimit(2)
            ValueUnitText(formatted: value, size: .rowValue)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(verbatim: caption)
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

/// A lift's headline over its history (Progress › a lift, #957): the period and its trend tag,
/// the e1RM as the screen's number, and what it is measured on.
struct ExerciseHistoryHeadline {
    /// "Last 6 weeks"
    var period: String
    /// "126.2"
    var value: String
    /// "kg"
    var unit: String
    /// "e1RM · running estimate · 11 measured days"
    var caption: String
    /// "↑ rising +4 %"
    var tag: String
    /// The tag's color; nil for the neutral tag.
    var tagTint: Color?
}

/// The headline's look: the period `muted` with the tag beside it, the number as the hero, the
/// caption below.
struct ExerciseHistoryHeadlineView: View {
    let headline: ExerciseHistoryHeadline

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            CapyAdaptiveStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                Text(verbatim: headline.period)
                    .font(.capyRowSubtitle)
                    .foregroundStyle(CapyTheme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                CapyTag(label: headline.tag, tint: headline.tagTint)
            }
            if !headline.value.isEmpty {
                // A lift's headline e1RM is a hero number (§3).
                ValueUnitText(headline.value, unit: headline.unit, size: .hero(size: 40))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            Text(verbatim: headline.caption)
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
