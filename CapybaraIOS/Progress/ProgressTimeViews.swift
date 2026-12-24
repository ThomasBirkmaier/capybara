import SwiftUI
import Charts
import CapybaraTraining
import CapybaraDesignTokens

// Issue #632: the "Training time" card on the Progress tab — strength and ride hours per year,
// month or week, the ride split by intensity, the distance, and each figure against the period
// before. Every number comes from `TrainingTime` in the package; the view only draws and pages.

struct ProgressTimeCard: View {
    let entries: [TrainingTime.Entry]

    @State private var scale: TrainingTime.Scale = .year
    /// A date inside the shown period; nil follows today, so a card left open overnight moves on.
    @State private var anchor: Date?
    /// The tapped bar's start; nil sums up the whole period, so the year view is about the year.
    @State private var selectedStart: Date?
    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 150
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var summary: TrainingTime.Summary {
        TrainingTime.summary(entries: entries, scale: scale, anchor: anchor ?? Date())
    }

    var body: some View {
        if entries.isEmpty {
            emptyCard
        } else {
            card
        }
    }

    /// Nothing trained yet (a new coached athlete): a note, like the load card's.
    private var emptyCard: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space8) {
                StatsCardTitle("Training time")
                Text("Log a session or import a ride to see your training time.")
                    .font(.capyLabel)
                    .foregroundStyle(CapyTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var card: some View {
        let summary = self.summary
        let selected = selectedStart.flatMap { start in summary.buckets.first { $0.id == start } }
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                StatsCardTitle("Training time")
                // Week, month, year: from the closest look to the widest, as on the power curve
                // card; a segmented control inside the card (#957), each segment a full target.
                ProgressScaleSegmented(scale: $scale)
                pager(summary)
                TimeFigures(summary: summary)
                TimeBars(summary: summary, selectedStart: selected?.id) { tapBar($0, in: summary) }
                    .frame(height: chartHeight)
                legend
                if let selected {
                    TimeBucketDetail(
                        title: TimeText.bucketTitle(scale, selected), totals: selected.totals,
                        hint: String(localized: "Tap the bar again for the whole period")
                    )
                } else {
                    TimeBucketDetail(title: TimeText.periodTitle(summary), totals: summary.totals, hint: nil)
                }
            }
            // Paging by swiping anywhere on the card, the chart too: its bars react to taps only.
            .contentShape(Rectangle())
            .simultaneousGesture(swipe(summary))
        }
        .onChange(of: scale) {
            // Issue #961: in the same motion as the scale, so the bars morph in one go.
            withAnimation(ProgressScaleSegmented.animation(reduceMotion: reduceMotion)) {
                anchor = nil
                selectedStart = nil
            }
        }
    }

    /// A tap on a bar shows it alone; a tap on the shown bar, or on a future one, goes back to
    /// the whole period.
    private func tapBar(_ index: Int, in summary: TrainingTime.Summary) {
        guard summary.buckets.indices.contains(index) else { return }
        let bucket = summary.buckets[index]
        selectedStart = bucket.isFuture || bucket.id == selectedStart ? nil : bucket.id
    }

    // MARK: Paging

    private func pager(_ summary: TrainingTime.Summary) -> some View {
        HStack {
            ProgressPageButton(symbol: "chevron.left", label: "Earlier", enabled: summary.canGoBack) { page(-1) }
            Spacer()
            // A week's title with its dates stays on one line; it wraps only at the large sizes.
            Text(verbatim: TimeText.periodTitle(summary))
                .font(.capyCardTitle)
                .foregroundStyle(CapyTheme.ink)
                .monospacedDigit()
                .multilineTextAlignment(.center)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                .minimumScaleFactor(0.7)
            Spacer()
            ProgressPageButton(symbol: "chevron.right", label: "Later", enabled: summary.canGoForward) { page(1) }
        }
    }

    private func page(_ count: Int) {
        let now = Date()
        let next = TrainingTime.step(scale, from: anchor ?? now, by: count)
        anchor = TrainingTime.period(scale, containing: next).contains(now) ? nil : next
        selectedStart = nil
    }

    private func swipe(_ summary: TrainingTime.Summary) -> some Gesture {
        DragGesture(minimumDistance: 30).onEnded { value in
            guard abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
            if value.translation.width < 0, summary.canGoForward {
                page(1)
            } else if value.translation.width > 0, summary.canGoBack {
                page(-1)
            }
        }
    }

    /// One row, or two in large type, so no name breaks mid-word.
    private var legend: some View {
        let strength = StatsLegendEntry(color: TimeText.strengthColor, label: String(localized: "Strength"))
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: CapyTheme.space12) {
                strength
                legendEntries([.easy, .middle, .hard])
            }
            VStack(alignment: .leading, spacing: CapyTheme.space4) {
                HStack(spacing: CapyTheme.space12) {
                    strength
                    legendEntries([.easy])
                }
                HStack(spacing: CapyTheme.space12) { legendEntries([.middle, .hard]) }
            }
        }
    }

    private func legendEntries(_ intensities: [TrainingTime.Intensity]) -> some View {
        ForEach(intensities, id: \.self) { intensity in
            StatsLegendEntry(color: TimeText.color(intensity), label: TimeText.shortName(intensity))
        }
    }
}

// MARK: - Figures

/// Total, strength, ride and distance, each with the change against the period before.
private struct TimeFigures: View {
    let summary: TrainingTime.Summary

    private struct Item: Identifiable {
        var value: String
        var title: LocalizedStringKey
        var id: Int
        var change: String?
    }

    private var items: [Item] {
        let totals = summary.totals
        let previous = summary.previous
        return [
            Item(value: TimeText.duration(totals.totalSeconds), title: "Total", id: 0,
                 change: previous.map { TimeText.change(totals.totalSeconds, $0.totalSeconds) }),
            Item(value: TimeText.duration(totals.strengthSeconds), title: "Strength", id: 1,
                 change: previous.map { TimeText.change(totals.strengthSeconds, $0.strengthSeconds) }),
            Item(value: TimeText.duration(totals.rideSeconds), title: "Ride", id: 2,
                 change: previous.map { TimeText.change(totals.rideSeconds, $0.rideSeconds) }),
            Item(value: TimeText.distance(totals.distanceMeters), title: "Ride distance", id: 3,
                 change: previous.map { TimeText.distanceChange(totals.distanceMeters, $0.distanceMeters) })
        ]
    }

    var body: some View {
        let items = self.items
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: CapyTheme.space16) {
                    ForEach(items) { figure($0) }
                }
                Grid(alignment: .leading, horizontalSpacing: CapyTheme.space16, verticalSpacing: CapyTheme.space8) {
                    GridRow {
                        figure(items[0])
                        figure(items[1])
                    }
                    GridRow {
                        figure(items[2])
                        figure(items[3])
                    }
                }
            }
            Text(verbatim: TimeText.comparison(summary))
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
        }
    }

    private func figure(_ item: Item) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ValueUnitText(formatted: item.value, size: .kpi)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(item.title)
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
            if let change = item.change {
                Text(verbatim: change)
                    .font(.capyTag)
                    .foregroundStyle(CapyTheme.muted)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Bars

/// The period's bars stacked by strength and the ride's intensities, the distance in km under
/// each bar, last year's month as a mark on the year's bars. All bars stand alike until one is
/// tapped; taps only, so a horizontal swipe over the chart pages the card.
private struct TimeBars: View {
    let summary: TrainingTime.Summary
    let selectedStart: Date?
    let onTap: (Int) -> Void

    private struct Part: Identifiable {
        var index: Int
        var name: String
        var hours: Double
        var color: Color
        var id: String { "\(index)-\(name)" }
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The distance under each bar; at the accessibility sizes the year's twelve would run into
    /// each other, and the tapped month still names its own (issue #1133).
    private var showsDistances: Bool {
        summary.totals.distanceMeters > 0 && !(dynamicTypeSize.isAccessibilitySize && summary.buckets.count > 7)
    }

    private var parts: [Part] {
        summary.buckets.enumerated().flatMap { item -> [Part] in
            let index = item.offset
            let totals = item.element.totals
            var parts = [Part(
                index: index, name: "strength", hours: totals.strengthSeconds / 3_600,
                color: TimeText.strengthColor
            )]
            for intensity in TrainingTime.Intensity.allCases {
                parts.append(Part(
                    index: index, name: "\(intensity)", hours: totals.seconds(intensity) / 3_600,
                    color: TimeText.color(intensity)
                ))
            }
            return parts.filter { $0.hours > 0 }
        }
    }

    var body: some View {
        let buckets = summary.buckets
        Chart {
            ForEach(parts) { part in
                let isDimmed = selectedStart != nil && buckets[part.index].id != selectedStart
                BarMark(x: .value("Period", String(part.index)), y: .value("Hours", part.hours), width: .ratio(0.62))
                    .foregroundStyle(part.color.opacity(isDimmed ? 0.4 : 1))
                    .cornerRadius(2)
            }
            if let lastYear = summary.lastYear {
                ForEach(Array(lastYear.enumerated()), id: \.offset) { item in
                    if item.element > 0 {
                        RectangleMark(
                            x: .value("Period", String(item.offset)), y: .value("Hours", item.element / 3_600),
                            width: .ratio(0.8), height: .fixed(2)
                        )
                        .foregroundStyle(CapyTheme.ink.opacity(0.75))
                    }
                }
            }
        }
        .chartXScale(domain: buckets.indices.map(String.init))
        // One hour scale for every period of the view (issue #866), so paging keeps the bars
        // comparable and last year's marks mean the same on both sides of a page.
        .chartYScale(domain: 0...summary.axisHours)
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        guard let plot = proxy.plotFrame.map({ geometry[$0] }) else { return }
                        if let raw = proxy.value(atX: location.x - plot.minX, as: String.self), let index = Int(raw) {
                            onTap(index)
                        }
                    }
            }
        }
        .chartXAxis {
            AxisMarks { value in
                AxisValueLabel {
                    if let raw = value.as(String.self), let index = Int(raw), buckets.indices.contains(index) {
                        let bucket = buckets[index]
                        VStack(spacing: 1) {
                            Text(verbatim: TimeText.barLabel(summary.scale, bucket))
                                .fontWeight(bucket.id == selectedStart ? .semibold : .medium)
                                .foregroundStyle(bucket.id == selectedStart ? CapyTheme.ink : CapyTheme.muted)
                            Text(verbatim: showsDistances && bucket.totals.distanceMeters > 0
                                ? TimeText.shortDistance(bucket.totals.distanceMeters) : " ")
                                .foregroundStyle(CapyTheme.muted)
                        }
                        .font(.capyMicro)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                StatsChartStyle.gridLine.foregroundStyle(CapyTheme.separator)
                AxisValueLabel().font(StatsChartStyle.axisFont).foregroundStyle(CapyTheme.muted)
            }
        }
        // Issue #1101: the units at their axes (design language, "Charts"): hours over the hour
        // scale, kilometres after the distances under the bars, which stood there bare.
        .chartYAxisLabel(position: .top, alignment: .leading) {
            Text(verbatim: "h").font(StatsChartStyle.axisFont).foregroundStyle(CapyTheme.muted)
        }
        .chartXAxisLabel(position: .bottom, alignment: .trailing) {
            if showsDistances {
                Text(verbatim: "km").font(StatsChartStyle.axisFont).foregroundStyle(CapyTheme.muted)
            }
        }
        // Review L39: the bars and points stay readable one by one, with Swift Charts' Audio Graph.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Training time per period"))
        .accessibilityValue(Text(verbatim: buckets.filter { !$0.isFuture }.map {
            "\(TimeText.barLabel(summary.scale, $0)) \(TimeText.duration($0.totals.totalSeconds))"
        }.joined(separator: ", ")))
    }
}

// MARK: - Detail

/// The tapped bar, or the whole period: hours per part, then distance, rides and the indoor share.
private struct TimeBucketDetail: View {
    let title: String
    let totals: TrainingTime.Totals
    /// Only once a bar is picked: how to get back to the whole period.
    let hint: String?

    var body: some View {
        let largest = max(([totals.strengthSeconds] + totals.intensity).max() ?? 0, 1)
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            HStack {
                Text(verbatim: title)
                    .font(.capyLabel.weight(.semibold))
                    .foregroundStyle(CapyTheme.ink)
                Spacer()
                ValueUnitText(formatted: TimeText.duration(totals.totalSeconds), size: .rowValue,
                              emphasis: .planned)
            }
            row(
                String(localized: "Strength · \(totals.strengthSessions)×"), seconds: totals.strengthSeconds,
                largest: largest, color: TimeText.strengthColor
            )
            ForEach(TrainingTime.Intensity.allCases, id: \.self) { intensity in
                if intensity != .noData || totals.seconds(.noData) > 0 {
                    row(
                        TimeText.longName(intensity), seconds: totals.seconds(intensity),
                        largest: largest, color: TimeText.color(intensity)
                    )
                }
            }
            if totals.rides > 0 {
                Text(verbatim: TimeText.rideLine(totals))
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
            if let hint {
                Text(verbatim: hint)
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
        }
        .padding(CapyTheme.space12)
        .background(
            CapyTheme.surfaceRaised, in: RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous)
        )
    }

    private func row(_ title: String, seconds: Double, largest: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: CapyTheme.space4) {
            HStack {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(verbatim: title)
                    .font(.capyLabel)
                    .foregroundStyle(CapyTheme.ink)
                Spacer()
                ValueUnitText(formatted: TimeText.duration(seconds), size: .rowValue)
            }
            GeometryReader { proxy in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(color)
                    .frame(width: proxy.size.width * min(1, seconds / largest))
            }
            .frame(height: 5)
            .background(CapyTheme.separator, in: RoundedRectangle(cornerRadius: 2, style: .continuous))
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Shared controls

/// Week, month and year as a segmented control inside a card (design language §4, #957): a
/// `surfaceRaised` track at the chip radius, the picked segment on the card's surface at the
/// segment radius, its label semibold. A switch is felt (`toggle`), like the filter chips.
/// Issue #961: the switch runs in the one spring, so the picked segment slides over and the
/// card's bars and lines morph to the new period instead of being redrawn (in place under
/// Reduce Motion).
struct ProgressScaleSegmented: View {
    @Binding var scale: TrainingTime.Scale

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selection

    private static let inset: CGFloat = 2

    /// The motion of a scale switch, for the resets a card makes in answer to it.
    static func animation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : CapyTheme.Motion.move
    }

    var body: some View {
        HStack(spacing: 0) {
            // Week, month, year: from the closest look to the widest.
            ForEach(TrainingTime.Scale.allCases.reversed(), id: \.self) { option in
                segment(option)
            }
        }
        .padding(Self.inset)
        .background(
            CapyTheme.surfaceRaised,
            in: RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous)
        )
    }

    private func segment(_ option: TrainingTime.Scale) -> some View {
        let isSelected = scale == option
        return Button {
            guard !isSelected else { return }
            CapyHaptics.play(.toggle)
            withAnimation(Self.animation(reduceMotion: reduceMotion)) {
                scale = option
            }
        } label: {
            Text(TimeText.scaleTitle(option))
                .font(.capyLabel)
                .fontWeight(isSelected ? .semibold : .regular)
                .foregroundStyle(CapyTheme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget - 2 * Self.inset)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: CapyTheme.radiusSegment, style: .continuous)
                            .fill(selectedFill)
                            .matchedGeometryEffect(id: "selectedSegment", in: selection)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.capyPress)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The card's surface lifts the segment off the track in light mode; in dark mode the
    /// surface is darker than the track, so the segment is a lighter grey there.
    private var selectedFill: Color {
        colorScheme == .dark ? CapyTheme.faint.opacity(0.5) : CapyTheme.surface
    }
}

/// The earlier / later button beside a period's title: a plain chevron with a full target, `muted`
/// while it can page, `faint` at the end.
struct ProgressPageButton: View {
    let symbol: String
    let label: LocalizedStringKey
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.capyRowTitle.weight(.semibold))
                .foregroundStyle(enabled ? CapyTheme.muted : CapyTheme.faint.opacity(0.6))
                .frame(width: CapyTheme.minTarget, height: CapyTheme.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.capyPress)
        .disabled(!enabled)
        .accessibilityLabel(Text(label))
    }
}

// MARK: - Text

/// The card's wording and colors.
enum TimeText {
    static let strengthColor = CapyTheme.strength

    /// A ride's intensity in the ride color (#957): easy, middle and hard at 38, 68 and 100 %
    /// (`ThemePalette.rideIntensityOpacities`); a ride without zone data grey.
    static func color(_ intensity: TrainingTime.Intensity) -> Color {
        let opacities = ThemePalette.rideIntensityOpacities
        switch intensity {
        case .easy: return CapyTheme.ride.opacity(opacities[0])
        case .middle: return CapyTheme.ride.opacity(opacities[1])
        case .hard: return CapyTheme.ride.opacity(opacities[2])
        case .noData: return CapyTheme.faint
        }
    }

    static func shortName(_ intensity: TrainingTime.Intensity) -> String {
        switch intensity {
        case .easy: String(localized: "Easy")
        case .middle: String(localized: "Middle")
        case .hard: String(localized: "Hard")
        case .noData: String(localized: "No zone data")
        }
    }

    static func longName(_ intensity: TrainingTime.Intensity) -> String {
        switch intensity {
        case .easy: String(localized: "Easy · below tempo")
        case .middle: String(localized: "Middle · tempo to threshold")
        case .hard: String(localized: "Hard · above threshold")
        case .noData: String(localized: "No zone data")
        }
    }

    static func scaleTitle(_ scale: TrainingTime.Scale) -> String {
        switch scale {
        case .year: String(localized: "Year")
        case .month: String(localized: "Month")
        case .week: String(localized: "Week")
        }
    }

    /// "12 h", "6.1 h", "45 min", "0 h".
    static func duration(_ seconds: Double) -> String {
        if seconds <= 0 { return String(localized: "0 h") }
        if seconds < 3_600 { return String(localized: "\(Int(clampingRounded: seconds / 60)) min") }
        let hours = seconds / 3_600
        let text = hours >= 10
            ? hours.formatted(.number.precision(.fractionLength(0)))
            : hours.formatted(.number.precision(.fractionLength(1)))
        return String(localized: "\(text) h")
    }

    static func distance(_ meters: Double) -> String {
        String(localized: "\(Int(clampingRounded: meters / 1_000).formatted()) km")
    }

    /// Under a bar: "152", "1.2k".
    static func shortDistance(_ meters: Double) -> String {
        let kilometers = meters / 1_000
        return kilometers >= 1_000
            ? "\((kilometers / 1_000).formatted(.number.precision(.fractionLength(1))))k"
            : Int(clampingRounded: kilometers).formatted()
    }

    /// "▲ 12 h", "▼ 26 min", "±0".
    static func change(_ current: Double, _ previous: Double) -> String {
        let difference = current - previous
        guard abs(difference) >= 60 else { return "±0" }
        return "\(difference > 0 ? "▲" : "▼") \(duration(abs(difference)))"
    }

    static func distanceChange(_ current: Double, _ previous: Double) -> String {
        let difference = current - previous
        guard abs(difference) >= 500 else { return "±0" }
        return "\(difference > 0 ? "▲" : "▼") \(distance(abs(difference)))"
    }

    /// "2026", "November 2026", "Week 48 · 23–29 Nov".
    static func periodTitle(_ summary: TrainingTime.Summary) -> String {
        periodTitle(summary.scale, summary.interval)
    }

    /// The title of the period `interval` of `scale` (issue #726's power curve pages alike).
    static func periodTitle(_ scale: TrainingTime.Scale, _ interval: DateInterval) -> String {
        switch scale {
        case .year:
            return interval.start.formatted(.dateTime.year())
        case .month:
            let middle = interval.start.addingTimeInterval(interval.duration / 2)
            return middle.formatted(.dateTime.month(.wide).year())
        case .week:
            return weekTitle(interval)
        }
    }

    /// The period where a week's dates don't fit, in a legend or over a column: "Week 48".
    static func shortPeriodTitle(_ scale: TrainingTime.Scale, _ interval: DateInterval) -> String {
        guard scale == .week else { return periodTitle(scale, interval) }
        let week = TrainingLoad.weekCalendar.component(.weekOfYear, from: interval.start)
        return String(localized: "Week \(week)")
    }

    static func weekTitle(_ interval: DateInterval) -> String {
        let week = TrainingLoad.weekCalendar.component(.weekOfYear, from: interval.start)
        return String(localized: "Week \(week) · \(LoadText.span(interval))")
    }

    /// What the changes are measured against.
    static func comparison(_ summary: TrainingTime.Summary) -> String {
        guard let previous = summary.previousInterval else { return String(localized: "No earlier data to compare") }
        let middle = previous.start.addingTimeInterval(previous.duration / 2)
        let name: String = switch summary.scale {
        case .year: middle.formatted(.dateTime.year())
        case .month: middle.formatted(.dateTime.month(.abbreviated).year())
        case .week: String(localized: "week \(TrainingLoad.weekCalendar.component(.weekOfYear, from: previous.start))")
        }
        guard let stretch = summary.comparedStretch else { return String(localized: "vs \(name)") }
        switch summary.scale {
        case .year:
            let until = stretch.end.addingTimeInterval(-1).formatted(.dateTime.day().month(.abbreviated))
            return String(localized: "vs \(name) to \(until)")
        case .month:
            return String(localized: "vs \(name), same number of days")
        case .week:
            let until = stretch.end.addingTimeInterval(-1).formatted(.dateTime.weekday(.abbreviated))
            return String(localized: "vs \(name), Mon–\(until)")
        }
    }

    /// Under a bar: "J", "W45", "Mo".
    static func barLabel(_ scale: TrainingTime.Scale, _ bucket: TrainingTime.Bucket) -> String {
        let start = bucket.interval.start
        switch scale {
        case .year:
            return start.formatted(.dateTime.month(.narrow))
        case .month:
            return String(localized: "W\(TrainingLoad.weekCalendar.component(.weekOfYear, from: start))")
        case .week:
            return String(start.formatted(.dateTime.weekday(.abbreviated)).prefix(2))
        }
    }

    /// The detail's title: "Nov 2026", "Week 48 · 23 Nov – 29 Nov", "Wed 25 Nov".
    static func bucketTitle(_ scale: TrainingTime.Scale, _ bucket: TrainingTime.Bucket) -> String {
        let start = bucket.interval.start
        switch scale {
        case .year: return start.formatted(.dateTime.month(.abbreviated).year())
        case .month: return weekTitle(bucket.interval)
        case .week: return start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
    }

    /// "152 km · 7 rides · 100 % indoor".
    static func rideLine(_ totals: TrainingTime.Totals) -> String {
        var parts: [String] = []
        if totals.distanceMeters > 0 { parts.append(distance(totals.distanceMeters)) }
        parts.append(CountText.rides(totals.rides))
        if let indoor = totals.indoorShare {
            parts.append(String(localized: "\(LoadText.percent(indoor)) indoor"))
        }
        return parts.joined(separator: " · ")
    }
}
