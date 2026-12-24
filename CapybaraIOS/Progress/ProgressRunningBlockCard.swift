import SwiftUI
import Charts
import CapybaraTraining

/// The Progress tab's "Running block" card (issue #949): where the athlete stands in the block,
/// as a strip of its weeks with one mark per strength session and ride, and how the logged RPE
/// drifts from the plan week by week, main lifts with their variations apart from accessories.
/// Below that the sessions done and the sets with full reps. The muscle list and the tiles
/// live on the block page only (issue #980).
struct ProgressRunningBlockCard: View {
    let name: String
    let strip: BlockWeekStrip.Strip
    let weeklyRPE: [PlanAdherence.WeekRPE]
    let adherence: PlanAdherence.Summary
    let openStatistics: () -> Void

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                header
                if !strip.weeks.isEmpty {
                    RunningBlockWeekStrip(strip: strip)
                }
                rpeSection
                    .padding(.top, CapyTheme.space4)
                figures
                VStack(spacing: 0) {
                    Rectangle()
                        .fill(CapyTheme.separator)
                        .frame(height: CapyTheme.hairlineWidth)
                        .accessibilityHidden(true)
                    Button(action: openStatistics) {
                        HStack(spacing: 2) {
                            Text("Block statistics")
                            CapyLinkMark()
                                .accessibilityHidden(true)
                        }
                        .font(.capyLabel.weight(.semibold))
                        .foregroundStyle(CapyTheme.accentText)
                        .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.capyPress)
                }
                .padding(.bottom, -CapyTheme.space8)
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            StatsCardTitle("Running block")
            CapyAdaptiveStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                Text(verbatim: name.isEmpty ? String(localized: "Block") : name)
                    .font(.capyLabel)
                    .foregroundStyle(CapyTheme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let number = strip.currentWeekNumber {
                    Text("Week \(number) of \(strip.plannedWeekCount)")
                        .font(.capyRowSubtitle)
                        .monospacedDigit()
                        .foregroundStyle(CapyTheme.muted)
                }
            }
        }
    }

    // MARK: - RPE vs. plan

    private var hasRPE: Bool {
        weeklyRPE.contains { $0.main != nil || $0.accessory != nil }
    }

    @ViewBuilder private var rpeSection: some View {
        if hasRPE {
            VStack(alignment: .leading, spacing: CapyTheme.space8) {
                CapyAdaptiveStack {
                    Text("RPE vs. plan")
                        .font(.capyLabel.weight(.semibold))
                        .foregroundStyle(CapyTheme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    // The lines' keys drawn as lines, like the chart.
                    StatsLegendRow {
                        if weeklyRPE.contains(where: { $0.main != nil }) {
                            StatsLegendKey(
                                kind: .trend(band: false), label: String(localized: "Main"),
                                color: WeeklyRPEChart.mainColor
                            )
                        }
                        if weeklyRPE.contains(where: { $0.accessory != nil }) {
                            StatsLegendKey(
                                kind: .trend(band: false), label: String(localized: "Accessory"),
                                color: WeeklyRPEChart.accessoryColor
                            )
                        }
                    }
                    // Beside the title it takes its one row before the title takes the rest.
                    .layoutPriority(1)
                }
                WeeklyRPEChart(weeks: weeklyRPE)
                    .frame(height: 140)
            }
        } else {
            Text("RPE vs. plan appears after the first rated set.")
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
        }
    }

    // MARK: - Figures

    private var figures: some View {
        CapyAdaptiveStack(alignment: .top, spacing: CapyTheme.space12, stackedSpacing: CapyTheme.space8) {
            figure(
                value: "\(strip.done)/\(strip.total)",
                caption: String(localized: "Sessions done")
            )
            if adherence.repsComparedSets > 0 {
                figure(
                    value: IOSFormat.fullRepsRatio(adherence.fullRepsSets, of: adherence.repsComparedSets),
                    caption: String(localized: "Sets with full reps")
                )
            }
            if adherence.extraExercises > 0 || adherence.extraSets > 0 {
                figure(
                    value: [adherence.extraExercises, adherence.extraSets].map(IOSFormat.countBadge)
                        .joined(separator: " · "),
                    caption: String(localized: "Extra exercises · sets")
                )
            }
        }
    }

    /// A figure as the design language's KPI (§3): the number strong at 22 pt, its name `muted`.
    private func figure(value: String, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ValueUnitText(value, size: .prominent)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(verbatim: caption)
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Week strip

/// One column per week of the block, one dot per session: filled when done, a ring when open,
/// a grey ring with a bar when skipped; the current week framed in `ink` on the card instead of
/// a raised tile (#957), a deload week's name in zone 2. At the accessibility type sizes the
/// weeks become rows. Today shows it too, with the block's progress line (issue #968).
struct RunningBlockWeekStrip: View {
    let strip: BlockWeekStrip.Strip

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: CapyTheme.space8) {
                    ForEach(Array(strip.weeks.enumerated()), id: \.element.id) { index, week in
                        HStack(alignment: .center, spacing: CapyTheme.space8) {
                            weekName(week, index: index)
                            dots(week)
                        }
                        .padding(CapyTheme.space8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(cell(week))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: accessibilityText(week, index: index)))
                    }
                }
            } else {
                HStack(alignment: .top, spacing: 6) {
                    ForEach(Array(strip.weeks.enumerated()), id: \.element.id) { index, week in
                        // Issue #1101: the name and the dots both start at the left, where the
                        // dots flow from, as in the rows at the large sizes.
                        VStack(alignment: .leading, spacing: 6) {
                            weekName(week, index: index)
                            dots(week)
                        }
                        .padding(.top, CapyTheme.space8)
                        .padding(.bottom, CapyTheme.space8)
                        // Clear of the tile's 8 pt corner, now that the name starts at the left.
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
                        .background(cell(week))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: accessibilityText(week, index: index)))
                    }
                }
            }
            if strip.hasRides {
                HStack(spacing: CapyTheme.space12) {
                    StatsLegendEntry(color: LoadText.strengthColor, label: String(localized: "Strength"))
                    StatsLegendEntry(color: LoadText.rideColor, label: String(localized: "Ride"))
                }
                .accessibilityHidden(true)
            }
        }
    }

    private func weekName(_ week: BlockWeekStrip.Week, index: Int) -> some View {
        Text(verbatim: displayName(week, index: index))
            .font(.capySubhead.weight(.semibold))
            .foregroundStyle(week.isDeload ? LoadText.deloadColor : CapyTheme.ink)
            .lineLimit(1)
            .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 1 : 0.7)
    }

    private func dots(_ week: BlockWeekStrip.Week) -> some View {
        CapyFlow(spacing: 3) {
            ForEach(Array(week.entries.enumerated()), id: \.offset) { _, entry in
                SessionDot(entry: entry)
            }
        }
    }

    /// A raised tile per week; the current week is the card itself with a fine `ink` frame.
    @ViewBuilder private func cell(_ week: BlockWeekStrip.Week) -> some View {
        let shape = RoundedRectangle(cornerRadius: CapyTheme.radiusSegment, style: .continuous)
        if week.isCurrent {
            shape.strokeBorder(CapyTheme.ink, lineWidth: 1.5)
        } else {
            shape.fill(CapyTheme.surfaceRaised)
        }
    }

    private func displayName(_ week: BlockWeekStrip.Week, index: Int) -> String {
        week.name.isEmpty ? String(localized: "Week \(index + 1)") : week.name
    }

    private func accessibilityText(_ week: BlockWeekStrip.Week, index: Int) -> String {
        var parts = [displayName(week, index: index)]
        if week.isCurrent { parts.append(String(localized: "current week")) }
        if week.isDeload { parts.append(String(localized: "deload")) }
        for kind in [BlockWeekStrip.Kind.strength, .ride] {
            let entries = week.entries.filter { $0.kind == kind }
            guard !entries.isEmpty else { continue }
            let done = entries.count { $0.mark == .done }
            let skipped = entries.count { $0.mark == .skipped }
            var text = kind == .strength
                ? String(localized: "\(done) of \(entries.count) strength sessions done")
                : String(localized: "\(done) of \(entries.count) rides done")
            if skipped > 0 { text += ", " + String(localized: "\(skipped) skipped") }
            parts.append(text)
        }
        return parts.joined(separator: ", ")
    }
}

private struct SessionDot: View {
    let entry: BlockWeekStrip.Entry

    private var color: Color {
        entry.kind == .strength ? LoadText.strengthColor : LoadText.rideColor
    }

    var body: some View {
        Group {
            switch entry.mark {
            case .done:
                Circle().fill(color)
            case .open:
                Circle().strokeBorder(color, lineWidth: 1.5)
            case .skipped:
                Circle()
                    .strokeBorder(CapyTheme.faint, lineWidth: 1.5)
                    .overlay {
                        Rectangle().fill(CapyTheme.faint).frame(width: 6, height: 1.5)
                    }
            }
        }
        .frame(width: 8, height: 8)
    }
}

// MARK: - Weekly RPE chart

/// The mean RPE difference to the plan per week of the block, one line for main lifts with
/// their variations and one for accessories; the dashed rule at 0 is the plan. A week without
/// rated sets in a group breaks that group's line. Deload weeks are tinted, since their planned
/// RPE drops. Every week of the block gets its place on the x axis, also the weeks to come.
struct WeeklyRPEChart: View {
    let weeks: [PlanAdherence.WeekRPE]

    static let mainColor = CapyTheme.strength
    static let accessoryColor = CapyTheme.muted
    /// The least room a week's name needs, in points.
    private static let minNameWidth: CGFloat = 28

    private enum Group: String {
        case main, accessory
    }

    private struct Point: Identifiable {
        var index: Int
        var value: Double
        var group: Group
        /// Contiguous run of weeks with a value, so a missing week breaks the line.
        var segment: Int
        var id: String { "\(group.rawValue)-\(index)" }
    }

    private var points: [Point] {
        var result: [Point] = []
        for group in [Group.main, .accessory] {
            var segment = 0
            var previous: Int?
            for (index, week) in weeks.enumerated() {
                guard let value = group == .main ? week.main : week.accessory else { continue }
                if let previous, previous != index - 1 { segment += 1 }
                previous = index
                result.append(Point(index: index, value: value, group: group, segment: segment))
            }
        }
        return result
    }

    /// Symmetric around the plan: at least ±1 RPE point, else the largest difference rounded up
    /// to the next half point.
    private var bound: Double {
        let largest = points.map { abs($0.value) }.max() ?? 0
        return max(1, (largest * 2).rounded(.up) / 2)
    }

    var body: some View {
        let marks = self.points
        let yBound = self.bound
        Chart {
            ForEach(Array(weeks.enumerated()), id: \.element.id) { index, week in
                if week.isDeload {
                    RectangleMark(
                        xStart: .value("Week", Double(index) - 0.5),
                        xEnd: .value("Week", Double(index) + 0.5)
                    )
                    .foregroundStyle(LoadText.deloadColor.opacity(0.12))
                }
            }
            RuleMark(y: .value("Plan", 0))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .foregroundStyle(CapyTheme.muted)
            ForEach(marks) { point in
                LineMark(
                    x: .value("Week", Double(point.index)),
                    y: .value("RPE vs. plan", point.value),
                    series: .value("Line", "\(point.group.rawValue)-\(point.segment)")
                )
                .foregroundStyle(color(point.group))
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                PointMark(
                    x: .value("Week", Double(point.index)),
                    y: .value("RPE vs. plan", point.value)
                )
                .foregroundStyle(color(point.group))
                .symbolSize(32)
            }
        }
        .chartXScale(domain: -0.5...(Double(max(weeks.count, 1)) - 0.5))
        .chartYScale(domain: -yBound...yBound)
        .chartXAxis {
            // Only the room for the names, which `weekNames` draws: a label on a number scale
            // always starts at its value, whatever its anchor.
            AxisMarks(values: weeks.indices.map(Double.init)) { _ in
                AxisValueLabel { Text(verbatim: " ") }
                    .font(StatsChartStyle.axisFont)
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let plot = proxy.plotFrame.map({ geometry[$0] }) {
                    weekNames(under: plot, height: geometry.size.height)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: [-yBound, -yBound / 2, 0, yBound / 2, yBound]) { value in
                StatsChartStyle.gridLine.foregroundStyle(CapyTheme.separator)
                AxisValueLabel(collisionResolution: StatsChartStyle.noOverlap) {
                    if let rpe = value.as(Double.self) {
                        Text(verbatim: IOSFormat.signedRPEPoints(rpe))
                    }
                }
                .font(StatsChartStyle.axisFont)
                .foregroundStyle(CapyTheme.muted)
            }
        }
        .chartReadout(Double.self) { x in readout(at: x) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("RPE vs. plan per week"))
    }

    /// Each week's name centred under its point (issue #1101). Where the weeks get too narrow
    /// for a name, only every second or third one stands there.
    private func weekNames(under plot: CGRect, height: CGFloat) -> some View {
        let week = plot.width / CGFloat(max(weeks.count, 1))
        let step = max(1, Int((Self.minNameWidth / max(week, 1)).rounded(.up)))
        return ForEach(Array(stride(from: 0, to: weeks.count, by: step)), id: \.self) { index in
            Text(verbatim: label(at: index))
                .font(StatsChartStyle.axisFont)
                .foregroundStyle(CapyTheme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: week * CGFloat(step))
                .position(x: plot.minX + week * (CGFloat(index) + 0.5), y: (plot.maxY + height) / 2)
        }
    }

    private func color(_ group: Group) -> Color {
        group == .main ? Self.mainColor : Self.accessoryColor
    }

    private func label(at index: Int) -> String {
        guard weeks.indices.contains(index) else { return "" }
        let name = weeks[index].name
        return name.isEmpty ? String(localized: "W\(index + 1)") : name
    }

    /// The week under the finger: both groups' difference with their set counts.
    private func readout(at x: Double) -> ChartReadoutContent<Double>? {
        let rated = weeks.indices.filter { weeks[$0].main != nil || weeks[$0].accessory != nil }
        guard let nearest = ChartReadout.nearestIndex(to: x, in: rated.map(Double.init)) else {
            return nil
        }
        let index = rated[nearest]
        let week = weeks[index]
        var rows: [ChartReadoutRow] = []
        if let main = week.main {
            rows.append(ChartReadoutRow(
                String(localized: "Main"),
                String(localized: "\(IOSFormat.signedRPEPoints(main)) · \(CountText.sets(week.mainSets))"),
                color: Self.mainColor, y: main
            ))
        }
        if let accessory = week.accessory {
            rows.append(ChartReadoutRow(
                String(localized: "Accessory"),
                String(localized: "\(IOSFormat.signedRPEPoints(accessory)) · \(CountText.sets(week.accessorySets))"),
                color: Self.accessoryColor, y: accessory
            ))
        }
        return ChartReadoutContent(x: Double(index), title: label(at: index), rows: rows)
    }
}
