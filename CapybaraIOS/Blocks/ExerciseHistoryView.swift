import SwiftUI
import SwiftData
import CapybaraTraining

/// An exercise's all-time progress (issue #431): the Statistics screen's Exercise segment in its
/// "All time" scope, the exercise editor's "All-time history" screen, and the 1RM history screen.
/// Where `LiftProgressionView` plots one block's plan-vs-actual by session index, this plots what
/// was actually logged across every block against a real date axis (`ExerciseHistory`): a loaded
/// reps exercise gets a header of three tiles (best lift, highest estimate, tracked 1RM), a
/// logged-max chart with its all-time-best step line and — for a main lift, or once any day
/// carries an RPE-based estimate — an estimated-1RM chart with the tracked-1RM step line; a
/// bodyweight reps exercise charts its max reps, a `.time` exercise its longest hold.
///
/// Emits its views directly (header, then one card per chart) so the host stack sets the spacing,
/// like `LiftProgressionView`. Per-chart builders live in `ExerciseHistoryView+Charts.swift`.
struct ExerciseHistoryView: View {
    let exercise: Exercise
    var prefs = WeightUnitPreference()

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
            ContentUnavailableView(
                "No history yet",
                systemImage: "chart.line.uptrend.xyaxis",
                description: Text("Complete a session with this exercise to start its all-time history.")
            )
            .padding(.top, 40)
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
            if charts.contains(.loggedMax) {
                header(summary)
            }
            // Issue #734: which curve the estimates read, for every lift planned against a 1RM.
            if charts.contains(.estimatedOneRM), OneRepMax.treatAsMainLift(exercise) {
                LoadCurveLine(learned: curves.learned(for: exercise))
            }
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
                case .estimatedOneRM: estimatedCard(points, changes: changes, running: running)
                case .maxReps: maxRepsCard(points)
                case .longestHold: longestHoldCard(points)
                }
            }
        }
    }

    // MARK: - Header

    /// The three summary tiles of a loaded reps exercise; a tile is omitted when its value
    /// doesn't exist (no rated set yet, not a main lift), and the whole header when none does.
    @ViewBuilder private func header(_ summary: ExerciseHistory.Summary) -> some View {
        if summary.bestLift != nil || summary.bestEstimate != nil || summary.trackedOneRM != nil {
            // Side by side, each a third of the width (issue #707): stacked, three tiles with one
            // value each filled half the screen. One under the other only at the accessibility sizes.
            CapyAdaptiveStack(alignment: .top, spacing: CapyTheme.space8, stackedSpacing: CapyTheme.space8) {
                tiles(summary)
            }
            .fixedSize(horizontal: false, vertical: true)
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

    private func tile(title: LocalizedStringKey, value: String, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .capyOverline()
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Text(verbatim: value)
                .font(.capyNum)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(verbatim: caption)
                .font(.capyCaption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, CapyTheme.space12)
        .padding(.vertical, CapyTheme.space8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous)
                .fill(CapyTheme.surfaceRaised)
        )
    }
}
