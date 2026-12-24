import SwiftUI
import Charts
import CapybaraTraining

// Issue #1003: the Load page at a glance. The load of a chosen range as bars of the mean daily
// strength and ride load with the fitness line over them (one axis: fitness is the 42-day mean of
// the same daily load), the blocks as a strip below, the last blocks compared in four small charts,
// and how it is counted behind the info button. Every figure comes from `TrainingLoad`.

/// The load in detail.
struct ProgressLoadScreen: View {
    let overview: TrainingLoad.Overview
    let runningBlockID: UUID?

    @State private var range: TrainingLoad.ChartRange = .sixMonths
    @State private var showsRules = false

    /// The blocks compared: the newest four, oldest first.
    private var shownFigures: [TrainingLoad.BlockFigures] {
        Array(overview.figures.sorted { $0.window.start < $1.window.start }.suffix(4))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                // A range is picked with the segmented control, like every other range and view
                // switch; chips only filter.
                Picker("Range", selection: $range) {
                    ForEach(TrainingLoad.ChartRange.allCases) { option in
                        Text(LoadText.title(option)).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                LoadHistoryCard(overview: overview, range: range, runningBlockID: runningBlockID) {
                    showsRules = true
                }
                if !shownFigures.isEmpty {
                    LoadBlocksCard(
                        figures: shownFigures,
                        changes: TrainingLoad.blockChanges(overview.figures),
                        runningBlockID: runningBlockID
                    )
                }
            }
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.top, CapyTheme.space16)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
        .navigationTitle("Load")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showsRules) {
            LoadRulesSheet()
                .presentationDetents([.medium, .large])
        }
    }
}

// MARK: - Load and fitness

/// The history card: title with the info button, the chart and its legend.
private struct LoadHistoryCard: View {
    let overview: TrainingLoad.Overview
    let range: TrainingLoad.ChartRange
    let runningBlockID: UUID?
    let showRules: () -> Void

    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 260

    var body: some View {
        let bars = TrainingLoad.bars(days: overview.days, range: range, calendar: TrainingLoad.weekCalendar)
        let domain = xDomain(bars)
        let windows = shownWindows(in: domain)
        VStack(alignment: .leading, spacing: CapyTheme.rowGap) {
            HStack(alignment: .center, spacing: CapyTheme.space8) {
                StatsCardTitle("Load and fitness")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: showRules) {
                    Image(systemName: "info.circle")
                        .font(.capyRowTitle)
                        .foregroundStyle(CapyTheme.muted)
                        .frame(minWidth: CapyTheme.minTarget, minHeight: CapyTheme.minTarget, alignment: .trailing)
                        .contentShape(Rectangle())
                        .padding(.vertical, -CapyTheme.space12)
                }
                .buttonStyle(.capyPress)
                .accessibilityLabel(Text("How load is counted"))
            }
            if bars.isEmpty {
                StatsEmptyNote("Log a session or import a ride to see your load.")
            } else {
                LoadBarsChart(
                    bars: bars, grain: range.grain, domain: domain, windows: windows,
                    runningBlockID: runningBlockID
                )
                .frame(height: chartHeight)
                StatsLegendRow {
                    StatsLegendEntry(color: LoadText.strengthColor, label: String(localized: "Strength"))
                    StatsLegendEntry(color: LoadText.rideColor, label: String(localized: "Ride"))
                    StatsLegendKey(
                        kind: .trend(band: false), label: String(localized: "Fitness"), color: LoadText.fitnessColor
                    )
                    if windows.contains(where: { !$0.deloads.isEmpty }) {
                        StatsLegendEntry(color: LoadText.deloadColor, label: String(localized: "Deload"))
                    }
                }
            }
        }
        .padding(CapyTheme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .capyRimSurface()
        .environment(\.capyInsideCard, true)
        .monospacedDigit()
    }

    /// The range's days (from its first day, even before the first session) to the end of the
    /// last bar; "All" from the first bar.
    private func xDomain(_ bars: [TrainingLoad.Bar]) -> ClosedRange<Date> {
        let calendar = TrainingLoad.weekCalendar
        let end = bars.last?.end ?? Date()
        var start = bars.first?.start ?? end
        if let days = range.days, let last = overview.days.last?.date,
           let first = calendar.date(byAdding: .day, value: -(days - 1), to: last) {
            start = min(start, calendar.startOfDay(for: first))
        }
        return start...max(end, start.addingTimeInterval(86_400))
    }

    /// The blocks inside the domain, cut to it, with their deloads.
    private func shownWindows(in domain: ClosedRange<Date>) -> [TrainingLoad.BlockWindow] {
        let span = DateInterval(start: domain.lowerBound, end: domain.upperBound)
        return overview.blocks.compactMap { window -> TrainingLoad.BlockWindow? in
            guard let clipped = window.interval.intersection(with: span), clipped.duration > 0 else { return nil }
            var shown = window
            shown.start = clipped.start
            shown.end = clipped.end
            shown.deloads = window.deloads.compactMap { $0.intersection(with: span) }
            return shown
        }
    }
}

/// Strength and ride stacked as bars of the mean daily load, the newest (still running) paler,
/// fitness as a line through the bars' last days, the blocks as a strip under the zero line.
private struct LoadBarsChart: View {
    let bars: [TrainingLoad.Bar]
    let grain: TrainingLoad.Grain
    let domain: ClosedRange<Date>
    let windows: [TrainingLoad.BlockWindow]
    let runningBlockID: UUID?

    /// The top of the value axis: the highest bar or fitness, up to a round step.
    private var top: Double {
        let peak = bars.map { max($0.total, $0.fitness) }.max() ?? 0
        return LoadChartScale.roundedUp(peak * 1.05)
    }

    /// The block strip lies in a band below zero that is a fixed share of the axis, so it keeps
    /// its height whatever the loads.
    private var stripTop: Double { -top * 0.035 }
    private var stripBottom: Double { -top * 0.075 }
    private var axisBottom: Double { -top * 0.09 }

    var body: some View {
        Chart {
            blockStrip
            RuleMark(y: .value("Zero", 0))
                .foregroundStyle(CapyTheme.separator)
                .lineStyle(StrokeStyle(lineWidth: CapyTheme.hairlineWidth))
            ForEach(bars) { bar in
                let opacity = bar.id == bars.last?.id ? 0.55 : 1
                let inset = bar.end.timeIntervalSince(bar.start) * 0.12
                if bar.strength > 0 {
                    RectangleMark(
                        xStart: .value("Start", bar.start.addingTimeInterval(inset)),
                        xEnd: .value("End", bar.end.addingTimeInterval(-inset)),
                        yStart: .value("Load", 0), yEnd: .value("Load", bar.strength)
                    )
                    .foregroundStyle(LoadText.strengthColor.opacity(opacity))
                    .cornerRadius(2)
                }
                if bar.ride > 0 {
                    RectangleMark(
                        xStart: .value("Start", bar.start.addingTimeInterval(inset)),
                        xEnd: .value("End", bar.end.addingTimeInterval(-inset)),
                        yStart: .value("Load", bar.strength), yEnd: .value("Load", bar.total)
                    )
                    .foregroundStyle(LoadText.rideColor.opacity(opacity))
                    .cornerRadius(2)
                }
            }
            ForEach(bars) { bar in
                LineMark(x: .value("Day", fitnessDate(bar)), y: .value("Fitness", bar.fitness))
                    .foregroundStyle(LoadText.fitnessColor)
                    .lineStyle(StatsChartStyle.trendStroke)
                    .interpolationMethod(.monotone)
            }
            if let last = bars.last {
                PointMark(x: .value("Day", fitnessDate(last)), y: .value("Fitness", last.fitness))
                    .foregroundStyle(LoadText.fitnessColor)
                    .symbolSize(36)
            }
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: axisBottom...top)
        .chartXAxis { xAxis }
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0, top / 2, top]) { value in
                StatsChartStyle.gridLine.foregroundStyle(CapyTheme.separator)
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(verbatim: LoadText.whole(number))
                    }
                }
                .font(StatsChartStyle.axisFont)
                .foregroundStyle(CapyTheme.muted)
            }
        }
        .chartLegend(.hidden)
        .chartReadout(Date.self) { date in readout(at: date) }
        // Review L39: the bars stay readable one by one, with Swift Charts' Audio Graph.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Load per day and fitness"))
        .accessibilityValue(Text(verbatim: bars.last.map { LoadText.figures($0) } ?? ""))
    }

    /// Fitness belongs to the bar's last day: the line runs through that day's middle.
    private func fitnessDate(_ bar: TrainingLoad.Bar) -> Date {
        bar.lastDay.addingTimeInterval(43_200)
    }

    /// The blocks alternate as quiet grey pieces, the running one darker; deloads in zone 2 over them.
    @ChartContentBuilder
    private var blockStrip: some ChartContent {
        ForEach(Array(windows.enumerated()), id: \.element.id) { index, window in
            RectangleMark(
                xStart: .value("Start", window.start), xEnd: .value("End", window.end),
                yStart: .value("Block", stripBottom), yEnd: .value("Block", stripTop)
            )
            .foregroundStyle(CapyTheme.ink.opacity(stripOpacity(window, index: index)))
            .cornerRadius(3)
            .accessibilityHidden(true)
            ForEach(Array(window.deloads.enumerated()), id: \.offset) { _, deload in
                RectangleMark(
                    xStart: .value("Start", deload.start), xEnd: .value("End", deload.end),
                    yStart: .value("Block", stripBottom), yEnd: .value("Block", stripTop)
                )
                .foregroundStyle(LoadText.deloadColor)
                .cornerRadius(3)
                .accessibilityHidden(true)
            }
        }
    }

    private func stripOpacity(_ window: TrainingLoad.BlockWindow, index: Int) -> Double {
        if window.id == runningBlockID { return 0.45 }
        return index.isMultiple(of: 2) ? 0.14 : 0.26
    }

    /// Weekly ticks over six weeks, monthly over six months, every second month over a year,
    /// yearly over everything.
    private var xAxis: some AxisContent {
        AxisMarks(values: .stride(by: tickComponent, count: tickCount, calendar: TrainingLoad.weekCalendar)) { value in
            StatsChartStyle.gridLine.foregroundStyle(CapyTheme.separator)
            AxisValueLabel(collisionResolution: StatsChartStyle.noOverlap) {
                if let date = value.as(Date.self) {
                    Text(verbatim: tickLabel(date))
                }
            }
            .font(StatsChartStyle.axisFont)
            .foregroundStyle(CapyTheme.muted)
        }
    }

    private var tickComponent: Calendar.Component {
        switch grain {
        case .day: return .day
        case .week: return .month
        case .month: return .year
        }
    }

    private var tickCount: Int {
        switch grain {
        case .day: return 7
        case .week: return monthStep
        case .month: return 1
        }
    }

    private func tickLabel(_ date: Date) -> String {
        switch grain {
        case .day: return date.formatted(.dateTime.day().month(.abbreviated))
        case .week: return date.formatted(.dateTime.month(.abbreviated))
        case .month: return date.formatted(.dateTime.year())
        }
    }

    /// Every month over six months, every second over a year.
    private var monthStep: Int {
        domain.upperBound.timeIntervalSince(domain.lowerBound) > 200 * 86_400 ? 2 : 1
    }

    /// The bar under the finger (issue #865): its period, loads, fitness, fatigue and form.
    private func readout(at date: Date) -> ChartReadoutContent<Date>? {
        let middles = bars.map { ($0.start.timeIntervalSinceReferenceDate + $0.end.timeIntervalSinceReferenceDate) / 2 }
        guard let index = ChartReadout.nearestIndex(to: date.timeIntervalSinceReferenceDate, in: middles) else {
            return nil
        }
        let bar = bars[index]
        var title = LoadText.period(bar, grain: grain)
        if index == bars.count - 1 {
            title = String(localized: "\(title) so far")
        }
        return ChartReadoutContent(
            x: Date(timeIntervalSinceReferenceDate: middles[index]),
            title: title,
            rows: [
                ChartReadoutRow(
                    String(localized: "Strength"), LoadText.whole(bar.strength), color: LoadText.strengthColor
                ),
                ChartReadoutRow(String(localized: "Ride"), LoadText.whole(bar.ride), color: LoadText.rideColor),
                ChartReadoutRow(
                    String(localized: "Fitness"), LoadText.whole(bar.fitness), color: LoadText.fitnessColor,
                    y: bar.fitness
                ),
                ChartReadoutRow(
                    String(localized: "Fatigue"), LoadText.whole(bar.fatigue), color: LoadText.fatigueColor
                ),
                ChartReadoutRow(String(localized: "Form"), LoadText.signed(bar.form), color: LoadText.formColor)
            ]
        )
    }
}

/// Round tops for the value axis, so its middle line is a round number too.
enum LoadChartScale {
    static func roundedUp(_ value: Double) -> Double {
        let steps: [Double] = [20, 40, 60, 80, 100, 120, 160, 200, 240, 300, 400]
        return steps.first { $0 >= value } ?? (value / 100).rounded(.up) * 100
    }
}

// MARK: - How load is counted

/// The rules behind the info button: what the bars and the line show, how a ride's and a
/// strength session's load is counted, and what the blocks compare.
private struct LoadRulesSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: CapyTheme.space12) {
                    Text("""
                        The bars show your load per day, averaged over each day, week or month, \
                        strength and ride stacked. The line is fitness, the same load averaged over \
                        42 days. Fatigue averages the last 7 days; form is fitness minus fatigue.
                        """)
                        .font(.capyLabel)
                        .foregroundStyle(CapyTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    rule(
                        tag: String(localized: "Ride"), tint: LoadText.rideColor,
                        text: String(localized: """
                            From normalized power and the FTP you rode with. Without power, from heart rate \
                            against your threshold heart rate, or 90 % of your maximum while none is entered. \
                            Without either, from RPE. One hour at threshold ≈ 100.
                            """)
                    )
                    rule(
                        tag: String(localized: "Strength"), tint: LoadText.strengthColor,
                        text: String(localized: """
                            Mean RPE of your working sets × minutes ÷ 6. 70 min at RPE 8 ≈ 93. Without a \
                            stopwatch time, 3 minutes per set.
                            """)
                    )
                    rule(
                        tag: String(localized: "Blocks"), tint: nil,
                        text: String(localized: """
                            Each tile compares a block with the one before it. Power is the best 5 and \
                            20 minutes of every ride in the block, trained or imported.
                            """)
                    )
                    Text("Your Claude export carries the same numbers.")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(CapyTheme.screenMargin)
            }
            .background(CapyTheme.background)
            .navigationTitle("How load is counted")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    /// The data colors aren't text colors (§2.1): the tag stays neutral with a dot in the color.
    private func rule(tag: String, tint: Color?, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
            CapyTag(label: tag, dot: tint)
            Text(verbatim: text)
                .font(.capyLabel)
                .foregroundStyle(CapyTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
