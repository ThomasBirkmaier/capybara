import SwiftUI
import Charts
import CapybaraTraining

// Issue #594: the training load on the Progress tab — the "Load" card (replacing the tonnage
// card) and its detail page. Every figure comes from `TrainingLoad` in the package; the views only
// draw it.

// MARK: - Card

/// Today's fitness, fatigue and form, the last 12 weeks as bars stacked by strength and ride, and
/// how the newest block compares with the one before.
struct ProgressLoadCard: View {
    let overview: TrainingLoad.Overview
    /// The running block, for "… so far".
    let runningBlockID: UUID?
    let openDetails: () -> Void

    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 110

    private var weeks: [TrainingLoad.Week] { Array(overview.weeks.suffix(12)) }

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                HStack {
                    StatsCardTitle("Load")
                    Spacer()
                    Button(action: openDetails) {
                        HStack(spacing: 2) {
                            Text("Details")
                            Image(systemName: "chevron.right")
                                .accessibilityHidden(true)
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CapyTheme.accentText)
                        // A full target without making the title row taller.
                        .padding(.vertical, CapyTheme.space12)
                        .padding(.leading, CapyTheme.space16)
                        .contentShape(Rectangle())
                        .padding(.vertical, -CapyTheme.space12)
                    }
                    .buttonStyle(.plain)
                }
                if let today = overview.today {
                    LoadCurveFigures(day: today)
                    LoadWeekBars(weeks: weeks)
                        .frame(height: chartHeight)
                    HStack(spacing: CapyTheme.space12) {
                        StatsLegendEntry(color: LoadText.strengthColor, label: String(localized: "Strength"))
                        StatsLegendEntry(color: LoadText.rideColor, label: String(localized: "Ride"))
                        Spacer()
                        Text("\(weeks.count) weeks")
                            .font(.capyCaption)
                            .foregroundStyle(CapyTheme.muted)
                    }
                    if let comparison = overview.comparison,
                       let sentence = LoadText.comparison(comparison) {
                        LoadComparisonBox(
                            title: LoadText.comparisonTitle(comparison, runningBlockID: runningBlockID),
                            sentence: sentence
                        )
                    }
                } else {
                    Text("Log a session or import a ride to see your load.")
                        .font(.capyLabel)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
        }
    }
}

/// Fitness, fatigue and form of one day as three numbers.
private struct LoadCurveFigures: View {
    let day: TrainingLoad.Day

    var body: some View {
        HStack(alignment: .top, spacing: CapyTheme.space24) {
            figure(LoadText.whole(day.fitness), title: String(localized: "Fitness"), tint: nil)
            figure(LoadText.whole(day.fatigue), title: String(localized: "Fatigue"), tint: nil)
            figure(
                LoadText.signed(day.form), title: String(localized: "Form"),
                tint: day.form.rounded() < 0 ? CapyTheme.cautionText : nil
            )
            Spacer(minLength: 0)
        }
    }

    /// A KPI figure (§3): the number strong, `tint` only for a negative form; its name `muted`.
    private func figure(_ value: String, title: String, tint: Color?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ValueUnitText(value, size: .kpi, tint: tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Weekly load as bars stacked by strength and ride; the running week paler.
private struct LoadWeekBars: View {
    let weeks: [TrainingLoad.Week]

    var body: some View {
        let current = weeks.last?.start
        Chart {
            ForEach(weeks) { week in
                let opacity = week.start == current ? 0.6 : 1
                BarMark(
                    x: .value("Week", week.start, unit: .weekOfYear),
                    y: .value("Load", week.strength)
                )
                .foregroundStyle(LoadText.strengthColor.opacity(opacity))
                .cornerRadius(3)
                BarMark(
                    x: .value("Week", week.start, unit: .weekOfYear),
                    y: .value("Load", week.ride)
                )
                .foregroundStyle(LoadText.rideColor.opacity(opacity))
                .cornerRadius(3)
            }
            // The ground line under the bars, a hairline.
            RuleMark(y: .value("Zero", 0))
                .foregroundStyle(CapyTheme.separator)
                .lineStyle(StrokeStyle(lineWidth: CapyTheme.hairlineWidth))
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartReadout(Date.self) { date in readout(at: date) }
        // Review L39: the bars and points stay readable one by one, with Swift Charts' Audio Graph.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Load per week"))
        .accessibilityValue(Text(verbatim: weeks.suffix(4).map { LoadText.whole($0.total) }.joined(separator: ", ")))
    }
}

extension LoadWeekBars {
    /// The week under the finger (issue #865): its strength and ride load, the rule in the
    /// middle of its bar.
    func readout(at date: Date) -> ChartReadoutContent<Date>? {
        let halfWeek = 3.5 * 86_400
        let middles = weeks.map { $0.start.timeIntervalSinceReferenceDate + halfWeek }
        guard let index = ChartReadout.nearestIndex(to: date.timeIntervalSinceReferenceDate, in: middles) else {
            return nil
        }
        let week = weeks[index]
        return ChartReadoutContent(
            x: week.start.addingTimeInterval(halfWeek),
            title: String(localized: "Week of \(ReadoutText.day(week.start))"),
            rows: [
                ChartReadoutRow(
                    String(localized: "Strength"), LoadText.whole(week.strength), color: LoadText.strengthColor
                ),
                ChartReadoutRow(String(localized: "Ride"), LoadText.whole(week.ride), color: LoadText.rideColor)
            ]
        )
    }
}

/// The quiet box with the block sentence.
private struct LoadComparisonBox: View {
    let title: String
    let sentence: String

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space4) {
            Text(verbatim: title)
                .font(.capyLabel.weight(.semibold))
                .foregroundStyle(CapyTheme.ink)
            Text(verbatim: sentence)
                .font(.capyLabel)
                .foregroundStyle(CapyTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, CapyTheme.space12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous)
                .fill(CapyTheme.surfaceRaised)
        )
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Detail page

/// The load in detail: fitness, fatigue and form over a chosen range with the blocks and deloads
/// behind them, the blocks compared and how it is counted (issue #632 moved the strength/ride split to the Training time card).
struct ProgressLoadScreen: View {
    let overview: TrainingLoad.Overview
    let runningBlockID: UUID?

    enum LoadRange: CaseIterable, Identifiable {
        case sixWeeks, sixMonths, year, all

        var id: Self { self }

        var title: String {
            switch self {
            case .sixWeeks: String(localized: "6 weeks")
            case .sixMonths: String(localized: "6 months")
            case .year: String(localized: "1 year")
            case .all: String(localized: "All")
            }
        }

        var days: Int? {
            switch self {
            case .sixWeeks: 42
            case .sixMonths: 183
            case .year: 365
            case .all: nil
            }
        }
    }

    @State private var range: LoadRange = .sixMonths
    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 220

    /// The blocks compared and split: the newest four.
    private var shownFigures: [TrainingLoad.BlockFigures] { Array(overview.figures.suffix(4)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                HStack(spacing: CapyTheme.space8) {
                    ForEach(LoadRange.allCases) { option in
                        CapyFilterChip(title: option.title, isSelected: range == option) {
                            range = option
                        }
                    }
                }
                curveCard
                if !shownFigures.isEmpty {
                    blocksCard
                }
                rulesCard
            }
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.top, CapyTheme.space16)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
        .navigationTitle("Load")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: Curve

    private var shownDays: [TrainingLoad.Day] {
        guard let days = range.days, let last = overview.days.last?.date else { return overview.days }
        let start = last.addingTimeInterval(-Double(days - 1) * 86_400)
        return overview.days.filter { $0.date >= start }
    }

    private var curveCard: some View {
        let days = shownDays
        let start = days.first?.date ?? .now
        let end = (days.last?.date ?? .now).addingTimeInterval(86_400)
        let span = DateInterval(start: start, end: max(start, end))
        let windows = overview.blocks.compactMap { window -> TrainingLoad.BlockWindow? in
            guard let clipped = window.interval.intersection(with: span) else { return nil }
            var shown = window
            shown.start = clipped.start
            shown.end = clipped.end
            shown.deloads = window.deloads.compactMap { $0.intersection(with: span) }
            return shown
        }
        return StatsChartCard("Fitness, fatigue, form", detail: LoadText.span(span)) {
            if days.isEmpty {
                StatsEmptyNote("Log a session or import a ride to see your load.")
            } else {
                LoadCurveChart(days: days, windows: windows)
                    .frame(height: chartHeight)
                HStack(spacing: CapyTheme.space12) {
                    StatsLegendEntry(color: LoadText.fitnessColor, label: String(localized: "Fitness 42 d"))
                    StatsLegendEntry(color: LoadText.fatigueColor, label: String(localized: "Fatigue 7 d"))
                    StatsLegendEntry(color: LoadText.formColor, label: String(localized: "Form"))
                    StatsLegendEntry(color: LoadText.deloadColor, label: String(localized: "Deload"))
                }
            }
        }
    }

    // MARK: Blocks

    private var blocksCard: some View {
        StatsChartCard("Blocks compared") {
            Grid(alignment: .leading, horizontalSpacing: CapyTheme.space8, verticalSpacing: CapyTheme.space8) {
                GridRow {
                    header("Block")
                    header("Ride h/wk")
                    header("20 min")
                    header("5 min")
                }
                ForEach(shownFigures) { figures in
                    GridRow {
                        Text(verbatim: LoadText.name(figures.window))
                            .font(.capyLabel)
                            .foregroundStyle(CapyTheme.ink)
                            .lineLimit(2)
                        number(LoadText.hours(figures.rideHoursPerWeek))
                        number(LoadText.watts(figures.bestTwentyMinutes))
                        number(LoadText.watts(figures.bestFiveMinutes))
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if let comparison = overview.comparison, let sentence = LoadText.comparison(comparison) {
                LoadComparisonBox(
                    title: LoadText.comparisonTitle(comparison, runningBlockID: runningBlockID), sentence: sentence
                )
            }
            Text("Best 5- and 20-minute power of every ride in the block, trained or imported.")
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func header(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .capySubhead()
            .foregroundStyle(CapyTheme.muted)
    }

    /// A figure with its unit small and grey (§3).
    private func number(_ value: String) -> some View {
        ValueUnitText(formatted: value, size: .rowValue)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    // MARK: Rules

    private var rulesCard: some View {
        StatsChartCard("How load is counted") {
            VStack(alignment: .leading, spacing: CapyTheme.space8) {
                rule(
                    tag: String(localized: "Ride"), tint: LoadText.rideColor,
                    text: String(localized: """
                        From normalized power and the FTP you rode with. Without power, from heart rate \
                        against 90 % of your maximum; without either, from RPE. One hour at threshold ≈ 100.
                        """)
                )
                rule(
                    tag: String(localized: "Strength"), tint: LoadText.strengthColor,
                    text: String(localized: """
                        Mean RPE of your working sets × minutes ÷ 6. 70 min at RPE 8 ≈ 93. Without a \
                        stopwatch time, 3 minutes per set.
                        """)
                )
                Text("""
                    Fitness is the 42-day average, fatigue the 7-day average, form the difference. \
                    Your Claude export carries the same numbers.
                    """)
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The data colors aren't text colors (§2.1): the tag stays neutral with a dot in the color.
    private func rule(tag: String, tint: Color, text: String) -> some View {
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

/// Fitness, fatigue and form as lines, with block bands and deload weeks behind them.
private struct LoadCurveChart: View {
    /// Review L43: with "Differentiate Without Color" fatigue is dotted as well, so the three
    /// lines differ by stroke, not only by colour (form is dashed anyway).
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    let days: [TrainingLoad.Day]
    let windows: [TrainingLoad.BlockWindow]

    /// The lines' own range with a tenth of air, zero included (issue #707): the automatic axis
    /// ran to round numbers far outside the curves and flattened them.
    private var valueDomain: ClosedRange<Double> {
        var low = 0.0
        var high = 0.0
        for day in days {
            low = min(low, day.fitness, day.fatigue, day.form)
            high = max(high, day.fitness, day.fatigue, day.form)
        }
        let pad = max((high - low) * 0.1, 1.0)
        return (low - pad)...(high + pad)
    }

    var body: some View {
        Chart {
            ForEach(Array(windows.enumerated()), id: \.element.id) { index, window in
                RectangleMark(
                    xStart: .value("Start", window.start), xEnd: .value("End", window.end)
                )
                // Blocks alternate as quiet grey washes; only deloads carry their zone-2 color.
                .foregroundStyle(CapyTheme.ink.opacity(index.isMultiple(of: 2) ? 0.03 : 0.06))
                ForEach(Array(window.deloads.enumerated()), id: \.offset) { _, deload in
                    RectangleMark(
                        xStart: .value("Start", deload.start), xEnd: .value("End", deload.end)
                    )
                    .foregroundStyle(LoadText.deloadColor.opacity(0.18))
                }
            }
            RuleMark(y: .value("Zero", 0))
                .foregroundStyle(CapyTheme.separator)
                .lineStyle(StrokeStyle(lineWidth: CapyTheme.hairlineWidth))
            ForEach(days, id: \.date) { day in
                LineMark(
                    x: .value("Day", day.date), y: .value("Fitness", day.fitness), series: .value("Line", "fitness")
                )
                    .foregroundStyle(LoadText.fitnessColor)
                    .lineStyle(StatsChartStyle.trendStroke)
                LineMark(
                    x: .value("Day", day.date), y: .value("Fatigue", day.fatigue), series: .value("Line", "fatigue")
                )
                    .foregroundStyle(LoadText.fatigueColor)
                    .lineStyle(StrokeStyle(
                        lineWidth: 2, lineCap: .round, lineJoin: .round, dash: differentiateWithoutColor ? [1, 4] : []
                    ))
                LineMark(
                    x: .value("Day", day.date), y: .value("Form", day.form), series: .value("Line", "form")
                )
                    .foregroundStyle(LoadText.formColor)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round, dash: [4, 3]))
            }
        }
        .chartXAxis { StatsChartStyle.quietAxis }
        .chartYScale(domain: valueDomain)
        .chartYAxis { StatsChartStyle.quietAxis }
        .chartLegend(.hidden)
        .chartReadout(Date.self) { date in
            DayChartReadout.content(at: date, [
                DayChartReadout.Series(
                    label: String(localized: "Fitness"), color: LoadText.fitnessColor,
                    kind: .daily(days.map { (date: $0.date, value: $0.fitness) }), format: { LoadText.whole($0) }
                ),
                DayChartReadout.Series(
                    label: String(localized: "Fatigue"), color: LoadText.fatigueColor,
                    kind: .daily(days.map { (date: $0.date, value: $0.fatigue) }), format: { LoadText.whole($0) }
                ),
                DayChartReadout.Series(
                    label: String(localized: "Form"), color: LoadText.formColor,
                    kind: .daily(days.map { (date: $0.date, value: $0.form) }), format: { LoadText.signed($0) }
                )
            ])
        }
        // Review L39: the bars and points stay readable one by one, with Swift Charts' Audio Graph.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Fitness, fatigue and form"))
        .accessibilityValue(Text(verbatim: days.last.map { LoadText.figures($0) } ?? ""))
    }
}

// MARK: - Text

/// The load's wording and colors. Color on data means strength or ride (#957); fitness and
/// fatigue mix both, so they are `ink` and `muted`, form the caution yellow, deloads zone 2.
enum LoadText {
    static let strengthColor = CapyTheme.strength
    static let rideColor = CapyTheme.ride
    static let fitnessColor = CapyTheme.ink
    static let fatigueColor = CapyTheme.muted
    static let formColor = CapyTheme.caution
    static let deloadColor = CapyTheme.zone(2)

    static func whole(_ value: Double) -> String {
        Int(value.rounded()).formatted()
    }

    /// "+5", "−15", "0".
    static func signed(_ value: Double) -> String {
        let rounded = Int(value.rounded())
        if rounded > 0 { return "+\(rounded.formatted())" }
        if rounded < 0 { return "\u{2212}\(abs(rounded).formatted())" }
        return "0"
    }

    static func percent(_ share: Double) -> String {
        "\(Int((share * 100).rounded())) %"
    }

    static func hours(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
    }

    static func watts(_ value: Int?) -> String {
        value.map { "\($0) W" } ?? "–"
    }

    static func name(_ window: TrainingLoad.BlockWindow) -> String {
        window.name.isEmpty ? String(localized: "Block") : window.name
    }

    /// "Jun – Nov", or "3 Nov – 25 Nov" within one month.
    static func span(_ interval: DateInterval) -> String {
        let end = interval.end.addingTimeInterval(-1)
        let sameMonth = Calendar.current.isDate(interval.start, equalTo: end, toGranularity: .month)
        let style: Date.FormatStyle = sameMonth
            ? .dateTime.day().month(.abbreviated)
            : .dateTime.month(.abbreviated)
        return "\(interval.start.formatted(style)) – \(end.formatted(style))"
    }

    /// For VoiceOver: "Fitness 64, fatigue 79, form −15".
    static func figures(_ day: TrainingLoad.Day) -> String {
        String(localized: "Fitness \(whole(day.fitness)), fatigue \(whole(day.fatigue)), form \(signed(day.form))")
    }

    /// "Block 4 so far" for the running block, else "Block 4 vs. Block 3".
    static func comparisonTitle(_ comparison: TrainingLoad.Comparison, runningBlockID: UUID?) -> String {
        let current = name(comparison.current.window)
        if comparison.current.id == runningBlockID {
            return String(localized: "\(current) so far")
        }
        return String(localized: "\(current) vs. \(name(comparison.previous.window))")
    }

    /// "38 % less ride time than in Block 3. 20-min power −4 %, 5-min power +2 %." — a calculation
    /// from the block figures; nil when there is nothing to compare.
    static func comparison(_ comparison: TrainingLoad.Comparison) -> String? {
        var sentences: [String] = []
        let previous = name(comparison.previous.window)
        if let change = comparison.rideTimeChange {
            let rounded = Int((abs(change) * 100).rounded())
            if rounded < 5 {
                sentences.append(String(localized: "About as much ride time as in \(previous)."))
            } else if change < 0 {
                sentences.append(String(localized: "\(rounded) % less ride time than in \(previous)."))
            } else {
                sentences.append(String(localized: "\(rounded) % more ride time than in \(previous)."))
            }
        } else if comparison.previous.rideHoursPerWeek == 0, comparison.current.rideHoursPerWeek > 0 {
            sentences.append(String(localized: "Rides again after none in \(previous)."))
        }
        var power: [String] = []
        if let change = comparison.twentyMinuteChange {
            power.append(String(localized: "20-min power \(IOSFormat.signedPercent(change))"))
        }
        if let change = comparison.fiveMinuteChange {
            power.append(String(localized: "5-min power \(IOSFormat.signedPercent(change))"))
        }
        if !power.isEmpty {
            sentences.append(power.joined(separator: ", ") + ".")
        }
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
    }
}
