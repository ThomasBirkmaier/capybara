import SwiftUI
import Charts
import CapybaraTraining

/// Chart chrome shared by the Statistics screen's Exercise segment surfaces — the block trend
/// (`LiftProgressionView`) and the all-time history (`ExerciseHistoryView`, issue #431): the
/// card around a chart, its empty note, its legend key and the y-domain helper.

/// The card around one chart (issue #527, restyled in #957): the card title, and on the right an
/// optional short context ("first working set", "Jun – Nov") and the chart's unit, which stands
/// at the axis instead of in the title or after every value (design language §6, "Charts").
/// How the chart's figures are made sits behind an ⓘ beside the title (`info`), never as a
/// footnote under the chart (design language §6, "Explanations").
struct StatsChartCard<Content: View>: View {
    let title: LocalizedStringKey
    var detail: String?
    var unit: String?
    var infoLabel: LocalizedStringKey
    var info: [LocalizedStringResource]
    let content: Content

    init(
        _ title: LocalizedStringKey, detail: String? = nil, unit: String? = nil,
        infoLabel: LocalizedStringKey = "How this is worked out", info: [LocalizedStringResource] = [],
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.detail = detail
        self.unit = unit
        self.infoLabel = infoLabel
        self.info = info
        self.content = content()
    }

    var body: some View {
        let trailing = [detail, unit].compactMap { $0 }.filter { !$0.isEmpty }
        VStack(alignment: .leading, spacing: CapyTheme.rowGap) {
            HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                HStack(spacing: 0) {
                    Text(title)
                        .font(.capyCardTitle)
                        .foregroundStyle(CapyTheme.ink)
                        .accessibilityAddTraits(.isHeader)
                    if !info.isEmpty {
                        CapyInfoButton(infoLabel, lines: info)
                    }
                }
                Spacer(minLength: CapyTheme.space8)
                if !trailing.isEmpty {
                    Text(verbatim: trailing.joined(separator: " · "))
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                        .multilineTextAlignment(.trailing)
                        .capySingleLine()
                }
            }
            content
        }
        .padding(CapyTheme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .capyRimSurface()
        .environment(\.capyInsideCard, true)
        .monospacedDigit()
    }
}

/// A card's title on the statistics and Progress screens (#957): the card title role in `ink`,
/// a header for VoiceOver — the former muted uppercase eyebrow.
struct StatsCardTitle: View {
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.capyCardTitle)
            .foregroundStyle(CapyTheme.ink)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The chart vocabulary every statistics chart draws with (issue #527, design language §6
/// "Charts", #957): solid hairline grid lines, small `muted` axis labels, the trend as a 2.2 pt
/// line in the data color (`strength`, or `ride` for ride data) on a band of the same color at
/// 12 %, single days as `faint` dots and a tracked reference as a dashed `muted` line. The plot
/// stands still when it appears: motion only answers an action (design language §8).
enum StatsChartStyle {
    /// The trend's band (and the legend key of it) in strength's color.
    static let corridorFill = bandFill(CapyTheme.strength)
    /// A plan's range behind a planned line: quiet, since a plan isn't done data.
    static let planCorridorFill = CapyTheme.muted.opacity(0.14)
    /// History charts (issue #724): the trend line in front, single days as quiet dots behind it,
    /// reference lines (best so far, tracked or entered value) thin and dashed.
    static let trendStroke = StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
    static let dayDot = CapyTheme.faint
    static let dayDotSize: CGFloat = 20
    /// A second kind of single reading on the same chart (the FTP read from the heart rate).
    static let otherDot = CapyTheme.muted
    static let referenceStroke = StrokeStyle(lineWidth: 1.2, dash: [3, 3])
    static let referenceColor = CapyTheme.muted
    static let referenceMarkerSize: CGFloat = 24
    /// A planned line: dashed and `muted`, quieter than what was done.
    static let plannedStroke = StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [4, 3])
    static let plannedColor = CapyTheme.muted
    /// A done line that isn't the trend (plan vs. actual): solid in the data color.
    static let doneStroke = StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
    /// Axis labels: the small medium label role inside graphics, in `muted`.
    static let axisFont = Font.capyMicro

    /// The band behind a trend in `color`.
    static func bandFill(_ color: Color) -> Color {
        color.opacity(0.12)
    }

    /// A solid hairline grid line — orientation only, the data stays the loud thing.
    static var gridLine: AxisGridLine {
        AxisGridLine(stroke: StrokeStyle(lineWidth: CapyTheme.hairlineWidth))
    }

    /// Labels that would touch give way, the first ones stay (issue #1133: at the accessibility
    /// sizes the dates ran into each other).
    static let noOverlap = AxisValueLabelCollisionResolution.greedy(priority: 0, minimumSpacing: 4)

    /// The default value axis in the quiet style.
    @AxisContentBuilder
    static var quietAxis: some AxisContent {
        AxisMarks { _ in
            gridLine.foregroundStyle(CapyTheme.separator)
            AxisValueLabel(collisionResolution: noOverlap).font(axisFont).foregroundStyle(CapyTheme.muted)
        }
    }

    /// The time axis of a history chart over `domain` in the quiet style. A span of a few days
    /// names whole days only (issue #1101, `ChartAxisScale.dayTicks`), where the automatic marks
    /// would name hours whose labels overlap.
    @AxisContentBuilder
    static func dateAxis(_ domain: ClosedRange<Date>) -> some AxisContent {
        if let days = ChartAxisScale.dayTicks(from: domain.lowerBound, to: domain.upperBound) {
            AxisMarks(values: days) { _ in
                gridLine.foregroundStyle(CapyTheme.separator)
                AxisValueLabel(
                    format: .dateTime.day().month(.abbreviated), anchor: .top, collisionResolution: noOverlap
                )
                .font(axisFont)
                .foregroundStyle(CapyTheme.muted)
            }
        } else {
            quietAxis
        }
    }
}

/// The quiet footnote shown inside a chart card that has nothing to plot.
struct StatsEmptyNote: View {
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.capyCaption)
            .foregroundStyle(CapyTheme.muted)
            .padding(.vertical, CapyTheme.space8)
    }
}

/// One dot + label pair for a custom `.chartLegend(content:)`, used where a card builds its own
/// legend rather than relying on `.chartForegroundStyleScale`'s default one.
struct StatsLegendEntry: View {
    let color: Color
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).font(.capyLegend).foregroundStyle(CapyTheme.muted).lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}

/// One legend key of a history chart (issue #724), drawn like its mark: the trend as a line on
/// its band, single days as a quiet dot, a reference as a dashed line.
struct StatsLegendKey: View {
    enum Kind {
        case trend(band: Bool)
        case dayDots
        case otherDots
        case reference
    }

    let kind: Kind
    let label: String
    /// The trend's data color: `strength`, or `ride` for ride data.
    var color: Color = CapyTheme.strength

    var body: some View {
        HStack(spacing: 5) {
            swatch
            Text(label).font(.capyLegend).foregroundStyle(CapyTheme.muted).lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    @ViewBuilder private var swatch: some View {
        switch kind {
        case .trend(let band):
            ZStack {
                if band {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(StatsChartStyle.bandFill(color))
                        .frame(width: 18, height: 8)
                }
                RoundedRectangle(cornerRadius: 1, style: .continuous).fill(color).frame(width: 16, height: 2.2)
            }
            .frame(width: 18, height: 10)
        case .dayDots:
            Circle().fill(StatsChartStyle.dayDot).frame(width: 5, height: 5)
        case .otherDots:
            Circle().fill(StatsChartStyle.otherDot).frame(width: 5, height: 5)
        case .reference:
            Path { path in
                path.move(to: CGPoint(x: 1, y: 5))
                path.addLine(to: CGPoint(x: 17, y: 5))
            }
            .stroke(StatsChartStyle.referenceColor, style: StatsChartStyle.referenceStroke)
            .frame(width: 18, height: 10)
        }
    }
}

/// A legend's keys in one row, or stacked when the row doesn't fit the card's width.
struct StatsLegendRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { content }
            VStack(alignment: .leading, spacing: 4) { content }
        }
    }
}

/// The trend of a history chart (issue #724): the band as a soft area and the value as a line in
/// the data color (`strength` unless given, #957), both eased between samples, one series per
/// segment so a break stays open.
enum StatsTrendMarks {
    @ChartContentBuilder
    static func trend(
        _ segments: [[SmoothedTrend.Sample]], showsBand: Bool = true, color: Color = CapyTheme.strength,
        formatted: @escaping (Double) -> String = { IOSFormat.weight($0) }
    ) -> some ChartContent {
        ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
            ForEach(Array(segment.enumerated()), id: \.offset) { _, sample in
                if showsBand {
                    AreaMark(
                        x: .value("Date", sample.date, unit: .day),
                        yStart: .value("Low", sample.low),
                        yEnd: .value("High", sample.high),
                        series: .value("Band", "band \(index)")
                    )
                    .interpolationMethod(.monotone)
                    .foregroundStyle(StatsChartStyle.bandFill(color))
                }
                LineMark(
                    x: .value("Date", sample.date, unit: .day),
                    y: .value("Value", sample.value),
                    series: .value("Trend", "trend \(index)")
                )
                .interpolationMethod(.monotone)
                .lineStyle(StatsChartStyle.trendStroke)
                .foregroundStyle(color)
                .accessibilityLabel(Text(sample.date.formatted(date: .abbreviated, time: .omitted)))
                .accessibilityValue(Text(verbatim: "\(String(localized: "Trend")) \(formatted(sample.value))"))
            }
        }
    }
}

enum StatsChartScale {
    /// The value axis of a history chart (issue #1101): at least a tenth of the value, so a small
    /// change looks small, and never collapsed for equal values (`ChartAxisScale.valueDomain`).
    static func valueDomain(_ values: [Double]) -> ClosedRange<Double> {
        ChartAxisScale.valueDomain(values)
    }
}
