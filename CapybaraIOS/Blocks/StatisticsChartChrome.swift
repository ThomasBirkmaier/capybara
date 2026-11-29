import SwiftUI
import Charts
import CapybaraTraining

/// Chart chrome shared by the Statistics screen's Exercise segment surfaces — the block trend
/// (`LiftProgressionView`) and the all-time history (`ExerciseHistoryView`, issue #431): the
/// elevated card around a chart, its empty note, its legend key and the y-domain helper.

/// A ride-style card around one chart (issue #527): heavy rounded title, an optional short
/// context on the right ("Plan 9–11 t", "ab RPE 7"), the rim card surface from #525.
struct StatsChartCard<Content: View>: View {
    let title: LocalizedStringKey
    var detail: String?
    let content: Content

    init(_ title: LocalizedStringKey, detail: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.detail = detail
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.rowGap) {
            HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                Text(title)
                    .font(.capyCardHeading)
                    .foregroundStyle(.primary)
                Spacer(minLength: CapyTheme.space8)
                if let detail {
                    Text(verbatim: detail)
                        .font(.capyCaption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            content
        }
        .padding(CapyTheme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .capyRimSurface()
        .capyRoundedType()
    }
}

/// The ride-style chart vocabulary (issue #527) every statistics chart draws with: quiet axes,
/// the plan corridor as a soft purple band, muted mini-chart lines, and a plot that draws itself
/// in (`capyDrawIn`, static under Reduce Motion).
enum StatsChartStyle {
    /// The planned range behind a line, like the target corridor on the ride cards.
    static let corridorFill = CapyTheme.accent.opacity(0.16)
    /// Mini charts in lists and cards: a muted line instead of the accent.
    /// Primary at 45 % so it reads in both schemes (the ride's rgba(235,235,245,.45) in dark).
    static let mutedLine = Color.primary.opacity(0.45)
    /// Done bars; planned bars use `CapyTheme.surfaceRaised`.
    static let doneBar = CapyStrip.doneFill
    /// History charts (issue #724): the trend line in front, single days as quiet dots behind it,
    /// reference lines (best so far, tracked or entered value) thin and dashed.
    static let trendStroke = StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round)
    static let dayDot = CapyTheme.accent.opacity(0.38)
    static let dayDotSize: CGFloat = 12
    /// A second kind of single reading on the same chart (the FTP read from the heart rate).
    static let otherDot = Color.secondary.opacity(0.5)
    static let referenceStroke = StrokeStyle(lineWidth: 1.3, dash: [3, 3])
    static let referenceColor = Color.secondary
    static let referenceMarkerSize: CGFloat = 24
    /// Axis labels: small, bold, muted.
    static let axisFont = Font.caption2.weight(.bold)

    /// A barely-there dashed gridline — orientation only, the data stays the loud thing.
    static var gridLine: AxisGridLine {
        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
    }

    /// The default value axis in the quiet style.
    @AxisContentBuilder
    static var quietAxis: some AxisContent {
        AxisMarks { _ in
            gridLine.foregroundStyle(CapyTheme.separator)
            AxisValueLabel().font(axisFont)
        }
    }
}

extension View {
    /// The plot area draws itself in from the leading edge when the chart appears (issue #527).
    func statsChartMotion() -> some View {
        chartPlotStyle { plot in
            plot.capyDrawIn()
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
            .font(.footnote)
            .foregroundStyle(.secondary)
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
            Text(label).font(.caption).foregroundStyle(Color.secondary).lineLimit(1).minimumScaleFactor(0.8)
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

    var body: some View {
        HStack(spacing: 5) {
            swatch
            Text(label).font(.caption).foregroundStyle(Color.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    @ViewBuilder private var swatch: some View {
        switch kind {
        case .trend(let band):
            ZStack {
                if band {
                    Capsule().fill(StatsChartStyle.corridorFill).frame(width: 18, height: 8)
                }
                Capsule().fill(CapyTheme.accent).frame(width: 16, height: 2.4)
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

/// The trend of a history chart (issue #724): the band as a soft area and the value as the
/// accent line, both eased between samples, one series per segment so a break stays open.
enum StatsTrendMarks {
    @ChartContentBuilder
    static func trend(
        _ segments: [[SmoothedTrend.Sample]], showsBand: Bool = true,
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
                    .foregroundStyle(StatsChartStyle.corridorFill)
                }
                LineMark(
                    x: .value("Date", sample.date, unit: .day),
                    y: .value("Value", sample.value),
                    series: .value("Trend", "trend \(index)")
                )
                .interpolationMethod(.monotone)
                .lineStyle(StatsChartStyle.trendStroke)
                .foregroundStyle(CapyTheme.accent)
                .accessibilityLabel(Text(sample.date.formatted(date: .abbreviated, time: .omitted)))
                .accessibilityValue(Text(verbatim: "\(String(localized: "Trend")) \(formatted(sample.value))"))
            }
        }
    }
}

enum StatsChartScale {
    /// A y-domain that never collapses to zero width — `.chartYScale(domain: .automatic(includesZero:
    /// false))` degenerates when every plotted value is equal (e.g. an accessory logged at a
    /// constant weight, or a constant working 1RM with nothing logged yet): Swift Charts then draws
    /// no axis labels/gridlines at all, or an inverted axis. Empty `values` falls back to `0...1`;
    /// otherwise pads 10% of the span on each side, or — when the span is zero — 5% of the value's
    /// own magnitude (at least 1), so a single repeated value still gets a sensible band. A span
    /// that is only rounding noise counts as zero: the trend of a constant value strays from it
    /// by a few 1e-13, and padding that drew an axis of four times "1,0E2".
    static func valueDomain(_ values: [Double]) -> ClosedRange<Double> {
        guard let low = values.min(), let high = values.max() else {
            return 0...1
        }
        let span = high - low
        let isFlat = span <= max(abs(high), 1) * 1e-6
        let pad = isFlat ? max(abs(high) * 0.05, 1) : span * 0.1
        return max(0, low - pad)...(high + pad)
    }
}
