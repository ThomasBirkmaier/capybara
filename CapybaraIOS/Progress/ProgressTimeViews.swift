import SwiftUI
import Charts
import CapybaraTraining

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
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                Text("Training time")
                    .capyOverline()
                    .foregroundStyle(.secondary)
                Text("Log a session or import a ride to see your training time.")
                    .font(.capyBody)
                    .foregroundStyle(.secondary)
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
                Text("Training time")
                    .capyOverline()
                    .foregroundStyle(.secondary)
                // Periods are chips everywhere (issue #707), like the load screen's ranges; here
                // they share the row so each is a full tap target. Week, month, year: from the
                // closest look to the widest, as on the power curve card below.
                HStack(spacing: CapyTheme.space8) {
                    ForEach(TrainingTime.Scale.allCases.reversed(), id: \.self) { option in
                        CapyFilterChip(
                            title: TimeText.scaleTitle(option), isSelected: scale == option, fillsWidth: true
                        ) {
                            scale = option
                        }
                    }
                }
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
                    TimeBucketDetail(
                        title: TimeText.periodTitle(summary), totals: summary.totals,
                        hint: String(localized: "Tap a bar for its details · swipe for earlier periods")
                    )
                }
            }
            // Paging by swiping anywhere on the card, the chart too: its bars react to taps only.
            .contentShape(Rectangle())
            .simultaneousGesture(swipe(summary))
        }
        .onChange(of: scale) {
            anchor = nil
            selectedStart = nil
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
            pageButton("chevron.left", label: "Earlier", enabled: summary.canGoBack) { page(-1) }
            Spacer()
            // A week's title with its dates stays on one line; it wraps only at the large sizes.
            Text(verbatim: TimeText.periodTitle(summary))
                .font(.capyCardHeading)
                .monospacedDigit()
                .multilineTextAlignment(.center)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                .minimumScaleFactor(0.7)
            Spacer()
            pageButton("chevron.right", label: "Later", enabled: summary.canGoForward) { page(1) }
        }
    }

    private func pageButton(
        _ symbol: String, label: LocalizedStringKey, enabled: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(enabled ? CapyTheme.accent : Color.secondary.opacity(0.4))
                .frame(width: CapyTheme.minTarget, height: CapyTheme.minTarget)
                .background(Circle().fill(enabled ? CapyTheme.accent.opacity(0.14) : CapyTheme.surface))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(Text(label))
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
                .foregroundStyle(.secondary)
        }
    }

    private func figure(_ item: Item) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: item.value)
                .font(.capyNumL)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(item.title)
                .font(.capyCaption)
                .foregroundStyle(.secondary)
            if let change = item.change {
                Text(verbatim: change)
                    .font(.capyTag)
                    .foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Bars

/// The period's bars stacked by strength and the ride's intensities, the distance under each
/// bar, last year's month as a mark on the year's bars. All bars stand alike until one is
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
                        .foregroundStyle(Color.primary.opacity(0.75))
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
                                .fontWeight(bucket.id == selectedStart ? .bold : .regular)
                                .foregroundStyle(bucket.id == selectedStart ? Color.primary : Color.secondary)
                            Text(verbatim: bucket.totals.distanceMeters > 0
                                ? TimeText.shortDistance(bucket.totals.distanceMeters) : " ")
                                .foregroundStyle(Color.secondary.opacity(0.7))
                        }
                        .font(.caption2)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisGridLine()
                AxisValueLabel()
            }
        }
        .statsChartMotion()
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
    let hint: String

    var body: some View {
        let largest = max(([totals.strengthSeconds] + totals.intensity).max() ?? 0, 1)
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            HStack {
                Text(verbatim: title)
                    .font(.capyCardHeading)
                Spacer()
                Text(verbatim: TimeText.duration(totals.totalSeconds))
                    .font(.capyNum)
                    .foregroundStyle(.secondary)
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
                    .foregroundStyle(.secondary)
            }
            Text(verbatim: hint)
                .font(.capyCaption)
                .foregroundStyle(.tertiary)
        }
        .padding(CapyTheme.space12)
        .background(CapyTheme.surfaceRaised, in: RoundedRectangle(cornerRadius: CapyTheme.radiusControl))
    }

    private func row(_ title: String, seconds: Double, largest: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: CapyTheme.space4) {
            HStack {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(verbatim: title)
                    .font(.capyLabel)
                Spacer()
                Text(verbatim: TimeText.duration(seconds))
                    .font(.capyNum)
            }
            GeometryReader { proxy in
                Capsule()
                    .fill(color)
                    .frame(width: proxy.size.width * min(1, seconds / largest))
            }
            .frame(height: 5)
            .background(Color.secondary.opacity(0.15), in: Capsule())
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Text

/// The card's wording and colors.
enum TimeText {
    static let strengthColor = CapyTheme.accent

    static func color(_ intensity: TrainingTime.Intensity) -> Color {
        switch intensity {
        case .easy: RideZoneStyle.color(2)
        case .middle: RideZoneStyle.color(4)
        case .hard: RideZoneStyle.color(5)
        case .noData: Color.secondary.opacity(0.45)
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

    /// "▲ 12 h", "▼ 26 min", "± 0".
    static func change(_ current: Double, _ previous: Double) -> String {
        let difference = current - previous
        guard abs(difference) >= 60 else { return "± 0" }
        return "\(difference > 0 ? "▲" : "▼") \(duration(abs(difference)))"
    }

    static func distanceChange(_ current: Double, _ previous: Double) -> String {
        let difference = current - previous
        guard abs(difference) >= 500 else { return "± 0" }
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
        parts.append(String(localized: "\(totals.rides) rides"))
        if let indoor = totals.indoorShare {
            parts.append(String(localized: "\(LoadText.percent(indoor)) indoor"))
        }
        return parts.joined(separator: " · ")
    }
}
