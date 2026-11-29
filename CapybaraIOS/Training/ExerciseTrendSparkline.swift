import SwiftUI
import Charts
import CapybaraTraining

/// The exercise's estimated-1RM trend over the last eight weeks as a mini chart on the training
/// card (issue #526): a thin muted line without axes that draws itself in, with a pulsing dot on
/// the latest value — the ride's mini-graph language. Values come from `ExerciseHistory.points`
/// (the #503 rule: sets at RPE ≥ 7 with up to 8 reps). Fewer than two values draw nothing.
///
/// The history walk runs only when `refreshKey` changes (issue #563), not on every render: the
/// card stack re-renders every card whenever the focused card changes, mid-scroll, and
/// recomputing every card's trend there dropped frames. The pulse runs only while `isLive`
/// (the focused card), so dimmed cards don't keep an endless animation going during a scroll.
struct ExerciseTrendSparkline: View {
    let exercise: Exercise
    /// Issue #734: the athlete's load curves, set by the session screen.
    @Environment(\.loadCurves) private var loadCurves
    /// Changes when the exercise's logged sets in this session change.
    let refreshKey: Int
    /// Whether the latest-value dot pulses (the focused card only).
    var isLive = true

    @State private var trend: [TrendPoint] = []

    /// How far back the line looks.
    private static let window: TimeInterval = 8 * 7 * 24 * 60 * 60

    private struct TrendPoint: Identifiable {
        let date: Date
        let value: Double
        var id: Date { date }
    }

    private func loadTrend() -> [TrendPoint] {
        let since = Date.now.addingTimeInterval(-Self.window)
        // Records don't matter for the line's shape, so no metrics/snapshots are needed.
        return ExerciseHistory.points(for: exercise, allMetrics: [], snapshots: [], curves: loadCurves)
            .filter { $0.date >= since }
            .compactMap { point in point.estimatedOneRM.map { TrendPoint(date: point.date, value: $0) } }
    }

    var body: some View {
        // `Color.clear` keeps a view in place while there is no line yet, so `.task` runs even
        // when `content` is empty (a `.task` on an empty view never fires).
        ZStack {
            Color.clear
            content(trend)
        }
        .task(id: refreshKey) { trend = loadTrend() }
    }

    @ViewBuilder
    private func content(_ values: [TrendPoint]) -> some View {
        if values.count >= 2, let last = values.last {
            Chart {
                ForEach(values) { entry in
                    LineMark(x: .value("Date", entry.date), y: .value("e1RM", entry.value))
                        .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(StatsChartStyle.mutedLine)
                }
                PointMark(x: .value("Date", last.date), y: .value("e1RM", last.value))
                    .symbolSize(0)
                    .annotation(position: .overlay) {
                        Circle()
                            .fill(Color.primary)
                            .frame(width: 5, height: 5)
                            .capyPulse(isLive, color: .primary, size: 5)
                    }
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartLegend(.hidden)
            .chartYScale(domain: StatsChartScale.valueDomain(values.map(\.value)))
            .statsChartMotion()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Estimated 1RM, last 8 weeks"))
        }
    }
}
