import SwiftUI
import Charts
import CapybaraTraining

/// FTP, MAP and LTHR over time (issues #631, #724), drawn in the calm history style of a lift's
/// "Estimated 1RM" chart (`ExerciseHistoryView.estimatedCard`): the trend of the estimates
/// (`SmoothedTrend`) with its band in front, the estimate on every ride's day as a quiet dot, the
/// entered values as a thin dashed step line with a small dot on every change. The estimate is the
/// rolling one the evaluations use for rides before the first entry (`PowerProfileTimeline.estimates`). The FTP chart also shows the estimate from the heart rate at
/// steady power as grey dots, and a fourth card the aerobic power as a trend with its band over
/// the single days, both from `ThresholdEstimate.series` (issue #712). Shown in Settings › Power
/// profile › History and in Progress › Power profile.
struct PowerProfileHistoryCharts: View {
    let timeline: PowerProfileTimeline
    /// Issue #712: the line of heart rate against power on every ride day, and the easy heart rate
    /// the aerobic power is read at.
    var heartRatePoints: [ThresholdEstimate.Point] = []
    var aerobicHeartRate: Int?

    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 220

    private var trendLabel: String { String(localized: "Trend") }
    private var estimatedLabel: String { String(localized: "Estimated") }
    private var enteredLabel: String { String(localized: "Entered") }
    private var heartRateLabel: String { String(localized: "From heart rate") }

    var body: some View {
        VStack(spacing: CapyTheme.rowGap) {
            card(.threshold, title: "FTP · W", accessibility: "FTP over time")
            card(.map, title: "MAP · W", accessibility: "MAP over time")
            card(.thresholdHeartRate, title: "LTHR · bpm", accessibility: "LTHR over time")
            aerobicCard
        }
    }

    /// The FTP read from the heart rate, on the days it was narrow enough to count.
    private var heartRateEstimates: [PowerProfileTimeline.ChartPoint] {
        heartRatePoints.compactMap { point in
            point.thresholdWatts.map { PowerProfileTimeline.ChartPoint(date: point.date, amount: $0) }
        }
    }

    @ViewBuilder
    private var aerobicCard: some View {
        if let aerobicHeartRate, let first = heartRatePoints.first, let last = heartRatePoints.last {
            StatsChartCard("Aerobic power · W") {
                let upper = max(last.date, Date(), first.date.addingTimeInterval(86_400))
                let trend = SmoothedTrend.segments(heartRatePoints.map {
                    SmoothedTrend.Reading(date: $0.date, value: Double($0.aerobicWatts))
                })
                let values = heartRatePoints.map { Double($0.aerobicWatts) }
                    + trend.joined().flatMap { sample in [sample.low, sample.high] }
                Chart {
                    StatsTrendMarks.trend(trend, formatted: { "\(Int($0.rounded())) W" })
                    ForEach(Array(heartRatePoints.enumerated()), id: \.offset) { _, point in
                        PointMark(x: .value("Date", point.date, unit: .day), y: .value("Watts", point.aerobicWatts))
                            .symbolSize(StatsChartStyle.dayDotSize)
                            .foregroundStyle(StatsChartStyle.dayDot)
                    }
                }
                .chartXScale(domain: first.date...upper)
                .chartXAxis { StatsChartStyle.quietAxis }
                .chartYScale(domain: StatsChartScale.valueDomain(values))
                .chartYAxis { StatsChartStyle.quietAxis }
                .chartReadout(Date.self) { date in
                    DayChartReadout.content(at: date, [
                        DayChartReadout.Series(
                            label: trendLabel, color: CapyTheme.accent, kind: .trend(trend), format: { Self.watts($0) }
                        ),
                        DayChartReadout.Series(
                            label: ReadoutText.thisDay, color: StatsChartStyle.dayDot,
                            kind: .dots(heartRatePoints.map { (date: $0.date, value: Double($0.aerobicWatts)) }),
                            format: { Self.watts($0) }
                        )
                    ])
                }
                .chartLegend(position: .bottom, alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        if !trend.isEmpty {
                            StatsLegendKey(kind: .trend(band: true), label: String(localized: "Trend"))
                        }
                        StatsLegendKey(kind: .dayDots, label: String(localized: "Single days"))
                    }
                }
                .statsChartMotion()
                .frame(height: chartHeight)
                .accessibilityLabel(Text("Aerobic power over time"))
                Text("The power you hold at \(aerobicHeartRate) bpm, from the steady parts of 12 weeks of rides.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func card(
        _ value: PowerProfile.Value, title: LocalizedStringKey, accessibility: LocalizedStringKey
    ) -> some View {
        // LTHR estimates only count once an LTHR is in use; until then the zones come from the
        // maximum heart rate, and a drawn estimate would suggest otherwise.
        let estimates = value == .thresholdHeartRate && !timeline.usesThresholdHeartRate
            ? [] : timeline.estimates(of: value)
        let axisLabel = value == .thresholdHeartRate ? "bpm" : "Watts"
        let entered = timeline.enteredValues(of: value)
        let fromHeartRate = value == .threshold ? heartRateEstimates : []
        let dates = estimates.map(\.date) + entered.map(\.date) + fromHeartRate.map(\.date)
        StatsChartCard(title) {
            if let first = dates.min(), let last = dates.max() {
                let upper = max(last, Date(), first.addingTimeInterval(86_400))
                let steps = Self.steps(entered, until: upper)
                let trend = SmoothedTrend.segments(estimates.map {
                    SmoothedTrend.Reading(date: $0.date, value: Double($0.amount))
                })
                let amounts = (estimates + entered + fromHeartRate).map { Double($0.amount) }
                    + trend.joined().flatMap { sample in [sample.low, sample.high] }
                let unit = value == .thresholdHeartRate ? "bpm" : "W"
                Chart {
                    StatsTrendMarks.trend(trend, formatted: { "\(Int($0.rounded())) \(unit)" })
                    dots(estimates, axisLabel: axisLabel, color: StatsChartStyle.dayDot)
                    dots(fromHeartRate, axisLabel: axisLabel, color: StatsChartStyle.otherDot)
                    enteredMarks(steps, axisLabel: axisLabel)
                }
                .chartXScale(domain: first...upper)
                .chartXAxis { StatsChartStyle.quietAxis }
                .chartYScale(domain: StatsChartScale.valueDomain(amounts))
                .chartYAxis { StatsChartStyle.quietAxis }
                .chartReadout(Date.self) {
                    readout(at: $0, trend: trend, dots: (estimates, fromHeartRate), steps: steps, unit: unit)
                }
                .chartLegend(position: .bottom, alignment: .leading, spacing: 8) {
                    StatsLegendRow {
                        if !trend.isEmpty { StatsLegendKey(kind: .trend(band: true), label: trendLabel) }
                        if !estimates.isEmpty { StatsLegendKey(kind: .dayDots, label: estimatedLabel) }
                        if !fromHeartRate.isEmpty { StatsLegendKey(kind: .otherDots, label: heartRateLabel) }
                        if !entered.isEmpty { StatsLegendKey(kind: .reference, label: enteredLabel) }
                    }
                }
                .statsChartMotion()
                .frame(height: chartHeight)
                .accessibilityLabel(Text(accessibility))
                footnote(value)
            } else {
                emptyNote(value)
            }
        }
    }

    @ViewBuilder
    private func emptyNote(_ value: PowerProfile.Value) -> some View {
        if value == .thresholdHeartRate {
            StatsEmptyNote("Enter your LTHR in Settings › Power profile to see it over time.")
        } else {
            StatsEmptyNote("Ride with power, or enter a value, to see it over time.")
        }
    }

    /// Single readings (the ride days' estimates, or the FTP read from the heart rate) as quiet
    /// dots behind the trend.
    @ChartContentBuilder
    private func dots(
        _ points: [PowerProfileTimeline.ChartPoint], axisLabel: String, color: Color
    ) -> some ChartContent {
        ForEach(Array(points.enumerated()), id: \.offset) { _, point in
            PointMark(x: .value("Date", point.date, unit: .day), y: .value(axisLabel, point.amount))
                .symbolSize(StatsChartStyle.dayDotSize)
                .foregroundStyle(color)
        }
    }

    /// The entered values as a thin dashed step line with a small dot on every change.
    @ChartContentBuilder
    private func enteredMarks(_ steps: [Step], axisLabel: String) -> some ChartContent {
        ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
            LineMark(
                x: .value("Date", step.date, unit: .day),
                y: .value(axisLabel, step.amount),
                series: .value("Series", enteredLabel)
            )
            .interpolationMethod(.stepEnd)
            .lineStyle(StatsChartStyle.referenceStroke)
            .foregroundStyle(StatsChartStyle.referenceColor)
            if step.isChange {
                PointMark(x: .value("Date", step.date, unit: .day), y: .value(axisLabel, step.amount))
                    .symbol(.circle)
                    .symbolSize(StatsChartStyle.referenceMarkerSize)
                    .foregroundStyle(StatsChartStyle.referenceColor)
            }
        }
    }

    private func footnote(_ value: PowerProfile.Value) -> some View {
        Group {
            if value == .threshold {
                Text("""
                    Estimated: 95 % of the best 20 minutes of the two years up to each ride, from 3 rides on. \
                    A ride older than 90 days counts 0.5 % less for every week beyond, but at least 90 % \
                    until it is a year old.
                    """)
                if !heartRateEstimates.isEmpty {
                    Text("From heart rate: where your heart rate at steady power reaches your threshold heart rate.")
                }
            } else if value == .thresholdHeartRate {
                Text("""
                    Estimated: 95 % of the highest 20-minute heart rate of the hard rides of the five years \
                    up to each ride, those whose best 20 minutes reach 95 % of the FTP of their day. A ride \
                    older than a year counts 1 bpm less per year beyond, as the threshold heart rate barely \
                    changes. Not below 85 % of the maximum heart rate; no estimate without such a ride.
                    """)
            } else {
                Text("""
                    Estimated: the best 5 minutes of the two years up to each ride, from 3 rides on. A ride \
                    older than 90 days counts 0.5 % less for every week beyond, but at least 90 % until it \
                    is a year old.
                    """)
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The readout of an FTP, MAP or LTHR chart (issue #865) on the day nearest the finger.
    private func readout(
        at date: Date, trend: [[SmoothedTrend.Sample]],
        dots: (estimates: [PowerProfileTimeline.ChartPoint], fromHeartRate: [PowerProfileTimeline.ChartPoint]),
        steps: [Step], unit: String
    ) -> ChartReadoutContent<Date>? {
        let format: (Double) -> String = { "\(Int($0.rounded())) \(unit)" }
        return DayChartReadout.content(at: date, [
            DayChartReadout.Series(label: trendLabel, color: CapyTheme.accent, kind: .trend(trend), format: format),
            DayChartReadout.Series(
                label: estimatedLabel, color: StatsChartStyle.dayDot, kind: .dots(Self.readings(dots.estimates)),
                format: format
            ),
            DayChartReadout.Series(
                label: heartRateLabel, color: StatsChartStyle.otherDot, kind: .dots(Self.readings(dots.fromHeartRate)),
                format: format
            ),
            DayChartReadout.Series(
                label: enteredLabel, color: StatsChartStyle.referenceColor,
                kind: .steps(steps.map { (date: $0.date, value: Double($0.amount)) }), format: format
            )
        ])
    }

    /// "245 W" — a power value in the readout.
    private static func watts(_ value: Double) -> String {
        "\(Int(value.rounded())) W"
    }

    /// Chart points as the readout's day values.
    private static func readings(_ points: [PowerProfileTimeline.ChartPoint]) -> [(date: Date, value: Double)] {
        points.map { (date: $0.date, value: Double($0.amount)) }
    }

    /// The entered values as steps, the last one carried to `upper` so a single entry still
    /// draws a line.
    private static func steps(_ entered: [PowerProfileTimeline.ChartPoint], until upper: Date) -> [Step] {
        let changes = entered.map { Step(date: $0.date, amount: $0.amount, isChange: true) }
        guard let last = entered.last, last.date < upper else { return changes }
        return changes + [Step(date: upper, amount: last.amount, isChange: false)]
    }
}

/// One point of the entered step line; the carried point at the chart's end isn't a change.
private struct Step {
    let date: Date
    let amount: Int
    let isChange: Bool
}
