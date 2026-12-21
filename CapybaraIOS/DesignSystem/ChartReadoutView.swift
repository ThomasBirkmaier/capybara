import SwiftUI
import UIKit
import Charts
import CapybaraTraining

/// Reading a chart's values under the finger (issue #865), the same on every chart: touch and
/// hold, then move along the chart. A thin rule stands at the data point nearest the finger
/// (`ChartReadout` in the package picks it), a small dot sits on each line there, and a plain box
/// at the top of the plot, beside the rule, names the point and its values. Lifting the finger
/// clears it. No shadow, no glow, no animation; the chart's own marks are not rebuilt while the
/// finger moves, because the selection lives in the modifier, not in the chart's view.
///
/// Swift Charts use `.chartReadout(X.self) { x in … }` (selection through `chartXSelection`, which
/// inside a scroll view waits for a short hold, so a swipe still scrolls). Canvas charts use
/// `.canvasReadout { fraction in … }` with the same marker behind a UIKit hold-then-move
/// gesture, which also lets a sideways swipe turn the pages around the chart (issue #1045).

/// One value in the readout box, with the dot on its line.
struct ChartReadoutRow: Identifiable {
    var label: String
    var value: String
    var color: Color
    /// Where the line's dot sits: the chart's y value (Swift Charts) or the fraction of the
    /// height from the top (Canvas); nil draws no dot.
    var y: Double?

    var id: String { label }

    init(_ label: String, _ value: String, color: Color, y: Double? = nil) {
        self.label = label
        self.value = value
        self.color = color
        self.y = y
    }
}

/// What the readout shows at one data point.
struct ChartReadoutContent<X: Plottable> {
    /// Where the rule stands, in the chart's x unit (Canvas: the fraction of the width).
    var x: X
    /// The point's date, session or ride time.
    var title: String
    var rows: [ChartReadoutRow]
}

extension View {
    /// Adds the shared readout to a Swift Charts chart. `content` gets the x under the finger and
    /// returns what to show, snapped to the nearest data point, or nil for nothing.
    func chartReadout<X: Plottable>(
        _ type: X.Type, content: @escaping (X) -> ChartReadoutContent<X>?
    ) -> some View {
        modifier(ChartReadoutModifier(content: content))
    }

    /// Adds the shared readout to a Canvas chart whose x runs linearly across its width.
    /// `content` gets the finger's place as a fraction of the width (0…1) and returns the point's
    /// place as such a fraction, with rows whose `y` is a fraction of the height from the top.
    func canvasReadout(
        content: @escaping (Double) -> ChartReadoutContent<Double>?
    ) -> some View {
        modifier(CanvasReadoutModifier(content: { fraction, _ in content(fraction) }))
    }

    /// The Canvas readout for a chart that doesn't span its whole width (insets, a centred
    /// lone point): `content` also gets the chart's size, the fractions stay the same.
    func canvasReadout(
        sized content: @escaping (Double, CGSize) -> ChartReadoutContent<Double>?
    ) -> some View {
        modifier(CanvasReadoutModifier(content: content))
    }
}

private struct ChartReadoutModifier<X: Plottable>: ViewModifier {
    let content: (X) -> ChartReadoutContent<X>?

    @State private var selection: X?

    func body(content chart: Content) -> some View {
        chart
            .chartXSelection(value: $selection)
            .chartOverlay(alignment: .topLeading) { proxy in
                GeometryReader { geometry in
                    if let selection, let readout = content(selection),
                       let plot = proxy.plotFrame.map({ geometry[$0] }),
                       let x = proxy.position(forX: readout.x) {
                        ChartReadoutMarker(
                            title: readout.title, rows: readout.rows, plot: plot, x: x,
                            y: { value in proxy.position(forY: value) }
                        )
                    }
                }
                .allowsHitTesting(false)
            }
    }
}

private struct CanvasReadoutModifier: ViewModifier {
    let content: (Double, CGSize) -> ChartReadoutContent<Double>?

    /// The finger's place as a fraction of the width while it reads; nil once it lifts or a
    /// scroll took the touch over.
    @State private var fraction: Double?

    func body(content canvas: Content) -> some View {
        canvas
            .overlay {
                GeometryReader { geometry in
                    let plot = CGRect(origin: .zero, size: geometry.size)
                    let width = geometry.size.width
                    ZStack(alignment: .topLeading) {
                        Color.clear
                            .contentShape(Rectangle())
                            .gesture(HoldToReadGesture { location in
                                guard let location, width > 0 else {
                                    fraction = nil
                                    return
                                }
                                fraction = min(max(Double(location.x / width), 0), 1)
                            })
                        if let fraction, let readout = content(fraction, geometry.size) {
                            ChartReadoutMarker(
                                title: readout.title, rows: readout.rows, plot: plot,
                                x: CGFloat(readout.x) * plot.width,
                                y: { value in CGFloat(value) * plot.height }
                            )
                            .allowsHitTesting(false)
                        }
                    }
                }
            }
    }
}

/// Hold, then move (issue #1045): a UIKit long press, so the chart takes the finger only after a
/// short, still hold. A swipe that starts on the chart moves before the hold is over, fails the
/// press and goes to whatever scrolls around the chart: a list vertically, the pages of a ride's
/// history sideways. Once the hold has begun, the press keeps the finger until it lifts and
/// reports every move, and the scroll views around it stay put. The SwiftUI long press sequenced
/// before a drag it replaces held on to sideways swipes, so a paged `TabView` wouldn't turn.
private struct HoldToReadGesture: UIGestureRecognizerRepresentable {
    /// The finger's place in the view's own coordinates, or nil when it lifts or is cancelled.
    let onChange: (CGPoint?) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0.25
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed:
            onChange(context.converter.localLocation)
        default:
            onChange(nil)
        }
    }
}

/// The rule, the dots and the box, in the overlay's coordinates. The box sits at the top of the
/// plot on the side of the rule with more room, so it doesn't cover the rule or its dots.
private struct ChartReadoutMarker: View {
    let title: String
    let rows: [ChartReadoutRow]
    let plot: CGRect
    let x: CGFloat
    let y: (Double) -> CGFloat?

    var body: some View {
        let ruleX = plot.minX + min(max(x, 0), plot.width)
        let isRight = ruleX < plot.midX
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(CapyTheme.ink.opacity(0.4))
                .frame(width: 1, height: plot.height)
                .offset(x: ruleX - 0.5, y: plot.minY)
            ForEach(rows) { row in
                if let value = row.y, let dotY = y(value), dotY.isFinite {
                    Circle()
                        .fill(row.color)
                        .overlay(Circle().stroke(CapyTheme.surface, lineWidth: 1.5))
                        .frame(width: 8, height: 8)
                        .offset(x: ruleX - 4, y: plot.minY + dotY - 4)
                }
            }
            box
                .alignmentGuide(HorizontalAlignment.leading) { size in
                    let wanted = isRight ? ruleX + 6 : ruleX - 6 - size.width
                    return -min(max(wanted, plot.minX), max(plot.minX, plot.maxX - size.width))
                }
                .alignmentGuide(VerticalAlignment.top) { _ in -(plot.minY + 2) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    /// The readout box: 8 pt continuous corners with the 0.5 pt hairline inside its edge.
    private static let boxShape = RoundedRectangle(cornerRadius: CapyTheme.radiusSegment, style: .continuous)

    private var box: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title)
                .foregroundStyle(CapyTheme.muted)
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 1) {
                ForEach(rows) { row in
                    GridRow {
                        Circle().fill(row.color).frame(width: 6, height: 6)
                        Text(verbatim: row.label)
                            .foregroundStyle(CapyTheme.muted)
                        Text(verbatim: row.value)
                            .monospacedDigit()
                            .fontWeight(.semibold)
                            .foregroundStyle(CapyTheme.ink)
                            .gridColumnAlignment(.trailing)
                    }
                }
            }
        }
        .font(.capyCaption)
        .lineLimit(1)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .fixedSize()
        .background(CapyTheme.surfaceRaised, in: Self.boxShape)
        .overlay(Self.boxShape.strokeBorder(CapyTheme.hairline, lineWidth: CapyTheme.hairlineWidth))
    }
}

/// The readout's wording shared by the charts.
enum ReadoutText {
    /// "12 Jun 2026" — a day's title.
    static func day(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .omitted)
    }

    /// The single day's own value under a trend.
    static var thisDay: String { String(localized: "This day") }
}

/// What one line of a chart over days holds, for `DayChartReadout`.
enum DayChartSeriesKind {
    /// Single days: a value only on a day that has one.
    case dots([(date: Date, value: Double)])
    /// The smoothed trend: its value inside the line.
    case trend([[SmoothedTrend.Sample]])
    /// Entered or tracked values, each held until the next.
    case steps([(date: Date, value: Double)])
    /// Lines with a value every day (fitness, fatigue, form): the nearest day's.
    case daily([(date: Date, value: Double)])

    /// The days a finger can snap to: single and daily values first-class, the rest as fallback.
    fileprivate var days: (primary: [Date], fallback: [Date]) {
        switch self {
        case .dots(let values), .daily(let values): return (values.map(\.date), [])
        case .trend(let segments): return ([], segments.joined().map(\.date))
        case .steps(let steps): return ([], steps.map(\.date))
        }
    }

    /// The line's value on `day`, or nil where it has none.
    fileprivate func value(on day: Date, calendar: Calendar) -> Double? {
        switch self {
        case .dots(let values), .daily(let values):
            return values.first { calendar.isDate($0.date, inSameDayAs: day) }?.value
        case .trend(let segments):
            return ChartReadout.trendSample(at: day, in: segments, calendar: calendar)?.value
        case .steps(let steps):
            return ChartReadout.stepValue(at: day, in: steps, calendar: calendar)
        }
    }
}

/// The readout of a chart over days (the history charts, the power profile, the load): the finger
/// snaps to the nearest day with a single-day dot (or, on a chart without dots, the nearest day
/// of its trend or steps), and every series says what it has on that day.
enum DayChartReadout {
    struct Series {
        var label: String
        var color: Color
        var kind: DayChartSeriesKind
        var format: (Double) -> String
    }

    static func content(at date: Date, _ series: [Series]) -> ChartReadoutContent<Date>? {
        let calendar = Calendar.current
        let primary = series.flatMap { $0.kind.days.primary }
        let candidates = primary.isEmpty ? series.flatMap { $0.kind.days.fallback } : primary
        guard let index = ChartReadout.nearestIndex(to: date, in: candidates, calendar: calendar) else {
            return nil
        }
        let day = candidates[index]
        let rows: [ChartReadoutRow] = series.compactMap { item in
            item.kind.value(on: day, calendar: calendar).map {
                ChartReadoutRow(item.label, item.format($0), color: item.color, y: $0)
            }
        }
        guard !rows.isEmpty else { return nil }
        return ChartReadoutContent(x: day, title: ReadoutText.day(day), rows: rows)
    }
}
