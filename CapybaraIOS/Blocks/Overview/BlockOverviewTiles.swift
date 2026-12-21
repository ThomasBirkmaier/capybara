import SwiftUI
import Charts
import CapybaraTraining

/// The block page's tiles (issue #980, design language "Tile grid"): each answers one question
/// with one figure that is defined for every block, however many lifts or training days a week it
/// has, over a small graphic; a tap opens the list behind it. Main lifts with their variations and
/// accessories always stand apart.
enum BlockOverviewTile: Hashable, CaseIterable {
    case done, stronger, effort, load
}

/// Two tiles a row, one at the accessibility type sizes; tiles of a row share its height.
struct BlockOverviewTileGrid: View {
    let review: BlockReview.Review
    let text: BlockOverviewText
    let open: (BlockPage) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var tiles: [BlockOverviewTile] {
        // Load also without systemic load while hard sets were logged: the muscles stand behind it.
        let hasLoad = review.systemicLoad != nil || review.hardSets.total > 0
        return BlockOverviewTile.allCases.filter { $0 != .load || hasLoad }
    }

    private var rows: [[BlockOverviewTile]] {
        let perRow = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return stride(from: 0, to: tiles.count, by: perRow).map { start in
            Array(tiles[start..<min(start + perRow, tiles.count)])
        }
    }

    var body: some View {
        Grid(horizontalSpacing: CapyTheme.space12, verticalSpacing: CapyTheme.space12) {
            ForEach(rows, id: \.self) { row in
                GridRow {
                    ForEach(row, id: \.self) { tile in
                        view(for: tile)
                    }
                    if row.count == 1 && !dynamicTypeSize.isAccessibilitySize {
                        Color.clear
                            .gridCellUnsizedAxes([.horizontal, .vertical])
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func view(for tile: BlockOverviewTile) -> some View {
        switch tile {
        case .done:
            DoneTile(sessions: review.sessions, text: text) { open(.sessions) }
        case .stronger:
            StrongerTile(progress: review.progress) { open(.stronger) }
        case .effort:
            EffortTile(effort: review.effort, text: text) { open(.effort) }
        case .load:
            LoadTile(summary: review.systemicLoad, hardSets: review.hardSets.total) { open(.load) }
        }
    }
}

// MARK: - Tile shell

/// One tile: its question small and grey with a chevron, a graphic hidden from VoiceOver, and
/// its figures at the bottom. The whole tile is one button that reads `accessibilityText`.
private struct OverviewTileShell<Graphic: View, Figures: View>: View {
    let title: LocalizedStringKey
    let accessibilityText: String
    let action: () -> Void
    @ViewBuilder let graphic: Graphic
    @ViewBuilder let figures: Figures

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: CapyTheme.space8) {
                HStack(spacing: CapyTheme.space4) {
                    Text(title)
                        .capySubhead()
                        .foregroundStyle(CapyTheme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    CapyRowChevron()
                }
                graphic
                    .frame(height: OverviewTileMetrics.graphicHeight)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                figures
            }
            .padding(CapyTheme.space12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .frame(minHeight: OverviewTileMetrics.minHeight)
            .capyRimSurface()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accessibilityText))
        .accessibilityAddTraits(.isButton)
    }
}

private enum OverviewTileMetrics {
    static let graphicHeight: CGFloat = 36
    static let minHeight: CGFloat = 140
    /// Accessories are strength data too, told apart by opacity (design language §2.1).
    static let accessoryOpacity = 0.45
}

/// A figure with its caption on one line: "2/3 main lifts".
private struct TileFigureRow: View {
    let value: String
    var unit: String?
    var tint: Color?
    let caption: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space4) {
            ValueUnitText(value, unit: unit, size: .row, tint: tint)
                .lineLimit(1)
            Text(verbatim: caption)
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
                .capySingleLine(wrapsTo: 3)
        }
    }
}

/// The tile's one large figure with its caption below.
private struct TileFigure: View {
    let value: String
    var unit: String?
    var tint: Color?
    let caption: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ValueUnitText(value, unit: unit, size: .prominent, tint: tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(verbatim: caption)
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
                .capySingleLine(wrapsTo: 3)
        }
    }
}

// MARK: - Done

/// Sessions done out of all, over one column per week with a square per session: filled when
/// done, a caution ring when skipped, a faint ring when still open (or never trained).
private struct DoneTile: View {
    let sessions: BlockReview.Sessions
    let text: BlockOverviewText
    let action: () -> Void

    private var strip: BlockWeekStrip.Strip { sessions.strip }

    var body: some View {
        OverviewTileShell(title: "Done", accessibilityText: accessibilityText, action: action) {
            DoneSquares(weeks: strip.weeks)
        } figures: {
            if strip.total > 0 {
                TileFigure(value: "\(strip.done)", unit: "/ \(strip.total)", caption: String(localized: "sessions"))
            } else {
                TileFigure(value: "—", caption: String(localized: "No sessions planned"))
            }
        }
    }

    private var accessibilityText: String {
        guard strip.total > 0 else { return String(localized: "Done, no sessions planned") }
        var parts = [String(localized: "Done, \(strip.done) of \(strip.total) sessions")]
        if !sessions.skipped.isEmpty {
            parts.append(String(localized: "\(sessions.skipped.count) skipped"))
        }
        return parts.joined(separator: ", ")
    }
}

private struct DoneSquares: View {
    let weeks: [BlockWeekStrip.Week]

    private static let largest: CGFloat = 7
    private static let gap: CGFloat = 2

    /// 7 pt squares, smaller when a week holds more sessions than fit the graphic's height.
    private var size: CGFloat {
        let most = CGFloat(weeks.map(\.entries.count).max() ?? 0)
        guard most > 0 else { return Self.largest }
        let fitting = (OverviewTileMetrics.graphicHeight - Self.gap * (most - 1)) / most
        return max(2, min(Self.largest, fitting.rounded(.down)))
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(weeks) { week in
                VStack(spacing: Self.gap) {
                    ForEach(Array(week.entries.enumerated()), id: \.offset) { _, entry in
                        square(entry)
                    }
                }
                .frame(maxWidth: 12, maxHeight: .infinity, alignment: .bottom)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }

    @ViewBuilder
    private func square(_ entry: BlockWeekStrip.Entry) -> some View {
        let color = entry.kind == .ride ? CapyTheme.ride : CapyTheme.strength
        let shape = RoundedRectangle(cornerRadius: 1.5, style: .continuous)
        switch entry.mark {
        case .done:
            shape.fill(color).frame(width: size, height: size)
        case .skipped:
            shape.strokeBorder(CapyTheme.caution, lineWidth: 1).frame(width: size, height: size)
        case .open:
            shape.strokeBorder(CapyTheme.faint, lineWidth: 1).frame(width: size, height: size)
        }
    }
}

// MARK: - Stronger

/// How many exercises got stronger, main lifts with variations and accessories apart, over a
/// bar per exercise up or down from a middle line (accessories lighter, after a gap).
private struct StrongerTile: View {
    let progress: BlockReview.StrengthProgress
    let action: () -> Void

    var body: some View {
        OverviewTileShell(title: "Stronger", accessibilityText: accessibilityText, action: action) {
            ChangeBars(progress: progress)
        } figures: {
            if progress.main.isEmpty && progress.accessories.isEmpty {
                TileFigure(value: "—", caption: String(localized: "Needs two sessions per exercise"))
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    if !progress.main.isEmpty {
                        TileFigureRow(
                            value: "\(upCount(progress.main))", unit: "/ \(progress.main.count)",
                            caption: mainCaption
                        )
                    }
                    if !progress.accessories.isEmpty {
                        TileFigureRow(
                            value: "\(upCount(progress.accessories))", unit: "/ \(progress.accessories.count)",
                            caption: String(localized: "accessories")
                        )
                    }
                }
            }
        }
    }

    private func upCount(_ changes: [BlockReview.ExerciseChange]) -> Int {
        changes.filter { $0.direction == .rising }.count
    }

    private func downCount(_ changes: [BlockReview.ExerciseChange]) -> Int {
        changes.filter { $0.direction == .falling }.count
    }

    private var mainCaption: String {
        // Short, so it fits the tile on one line (M5); VoiceOver says "and variations".
        let caption = String(localized: "main lifts")
        let down = downCount(progress.main)
        return down > 0 ? caption + " · " + String(localized: "\(down) down") : caption
    }

    private var accessibilityText: String {
        guard !progress.main.isEmpty || !progress.accessories.isEmpty else {
            return String(localized: "Stronger, needs two sessions per exercise")
        }
        var parts = [String(localized: "Stronger")]
        if !progress.main.isEmpty {
            parts.append(String(
                localized: "\(upCount(progress.main)) of \(progress.main.count) main lifts and variations up"
            ))
            let down = downCount(progress.main)
            if down > 0 { parts.append(String(localized: "\(down) down")) }
        }
        if !progress.accessories.isEmpty {
            parts.append(String(
                localized: "\(upCount(progress.accessories)) of \(progress.accessories.count) accessories up"
            ))
        }
        return parts.joined(separator: ", ")
    }
}

private struct ChangeBars: View {
    let progress: BlockReview.StrengthProgress

    private struct Bar: Identifiable {
        let id: String
        let change: Double
        let direction: BlockReview.Direction
        let isAccessory: Bool
    }

    private var bars: [Bar] {
        progress.main.map {
            Bar(id: "m\($0.id)", change: $0.relativeChange ?? 0, direction: $0.direction, isAccessory: false)
        } + progress.accessories.map {
            Bar(id: "a\($0.id)", change: $0.relativeChange ?? 0, direction: $0.direction, isAccessory: true)
        }
    }

    var body: some View {
        let bars = self.bars
        // At least ±5 %, so a block of small changes doesn't draw them as large.
        let scale = max(0.05, bars.map { abs($0.change) }.max() ?? 0)
        GeometryReader { proxy in
            let half = proxy.size.height / 2
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(CapyTheme.faint)
                    .frame(height: CapyTheme.hairlineWidth * 2)
                    .frame(maxHeight: .infinity)
                HStack(alignment: .center, spacing: 3) {
                    ForEach(Array(bars.enumerated()), id: \.element.id) { index, bar in
                        if index > 0, bar.isAccessory, !bars[index - 1].isAccessory {
                            Color.clear.frame(width: 5)
                        }
                        let length = max(2, half * min(1, abs(bar.change) / scale))
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(color(bar))
                            .frame(maxWidth: 8)
                            .frame(height: length)
                            .offset(y: bar.change >= 0 ? -length / 2 : length / 2)
                    }
                }
                .frame(height: proxy.size.height)
            }
        }
    }

    private func color(_ bar: Bar) -> Color {
        let base: Color = switch bar.direction {
        case .rising: CapyTheme.strength
        case .falling: CapyTheme.caution
        case .flat: CapyTheme.faint
        }
        return bar.isAccessory && bar.direction == .rising ? base.opacity(OverviewTileMetrics.accessoryOpacity) : base
    }
}

// MARK: - Effort

/// RPE against the plan, the mean over every rated set per group, over a line per group and
/// week around the plan's dashed zero.
private struct EffortTile: View {
    let effort: BlockReview.Effort
    let text: BlockOverviewText
    let action: () -> Void

    private var hasRatedSets: Bool { effort.main != nil || effort.accessory != nil }

    var body: some View {
        OverviewTileShell(title: "Effort vs. plan", accessibilityText: accessibilityText, action: action) {
            if hasRatedSets {
                EffortSparkline(weeks: effort.weeks)
            }
        } figures: {
            if hasRatedSets {
                VStack(alignment: .leading, spacing: 2) {
                    if let main = effort.main {
                        TileFigureRow(
                            value: text.effort(main), tint: text.effortColor(main),
                            caption: String(localized: "main lifts")
                        )
                    }
                    if let accessory = effort.accessory {
                        TileFigureRow(
                            value: text.effort(accessory), tint: text.effortColor(accessory),
                            caption: String(localized: "accessories")
                        )
                    }
                }
            } else {
                TileFigure(value: "—", caption: String(localized: "No rated sets yet"))
            }
        }
    }

    private var accessibilityText: String {
        guard hasRatedSets else { return String(localized: "Effort versus plan, no rated sets yet") }
        var parts = [String(localized: "Effort versus plan")]
        if let main = effort.main {
            parts.append(String(localized: "main lifts and variations \(text.effort(main)) RPE"))
        }
        if let accessory = effort.accessory {
            parts.append(String(localized: "accessories \(text.effort(accessory)) RPE"))
        }
        return parts.joined(separator: ", ")
    }
}

private struct EffortSparkline: View {
    let weeks: [PlanAdherence.WeekRPE]

    private struct Point: Identifiable {
        let index: Int
        let value: Double
        let isAccessory: Bool
        var id: String { "\(isAccessory)-\(index)" }
    }

    private var points: [Point] {
        weeks.enumerated().flatMap { index, week in
            [week.main.map { Point(index: index, value: $0, isAccessory: false) },
             week.accessory.map { Point(index: index, value: $0, isAccessory: true) }].compactMap { $0 }
        }
    }

    var body: some View {
        let points = self.points
        let bound = max(1, points.map { abs($0.value) }.max() ?? 0)
        Chart {
            RuleMark(y: .value("Plan", 0))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                .foregroundStyle(CapyTheme.faint)
            ForEach(points) { point in
                LineMark(
                    x: .value("Week", point.index),
                    y: .value("RPE vs. plan", point.value),
                    series: .value("Group", point.isAccessory ? "accessory" : "main")
                )
                .foregroundStyle(point.isAccessory ? WeeklyRPEChart.accessoryColor : WeeklyRPEChart.mainColor)
                .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            }
        }
        .chartXScale(domain: 0...max(1, weeks.count - 1))
        .chartYScale(domain: -bound...bound)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
    }
}

// MARK: - Load

/// The block's systemic load per training week (issue #977) over its split by exercise; without
/// any, the block's hard sets, whose muscles the page behind it lists.
private struct LoadTile: View {
    let summary: BlockSystemicLoad.Summary?
    let hardSets: Double
    let action: () -> Void

    var body: some View {
        OverviewTileShell(title: "Load", accessibilityText: accessibilityText, action: action) {
            if let summary {
                SystemicLoadBar(parts: parts(summary))
                    .frame(height: 10)
                    .frame(maxHeight: .infinity)
            }
        } figures: {
            if let summary {
                TileFigure(
                    value: IOSFormat.systemicLoad(summary.perWeek),
                    caption: String(localized: "systemic load a week")
                )
            } else {
                TileFigure(value: hardSetsText, caption: String(localized: "hard sets"))
            }
        }
    }

    private var hardSetsText: String {
        Int(hardSets.rounded()).formatted()
    }

    private func parts(_ summary: BlockSystemicLoad.Summary) -> [SystemicLoadBar.Part] {
        let breakdown = summary.breakdown(leading: SystemicLoadStyle.leadingCount)
        return breakdown.leading.enumerated().map { index, exercise in
            SystemicLoadBar.Part(value: exercise.share, fill: SystemicLoadStyle.fill(index))
        } + [SystemicLoadBar.Part(value: breakdown.restShare, fill: SystemicLoadStyle.restFill)]
    }

    private var accessibilityText: String {
        guard let summary else {
            return String(localized: "Load, \(hardSetsText) hard sets")
        }
        var parts = [
            String(localized: "Load"),
            String(localized: "\(IOSFormat.systemicLoad(summary.perWeek)) systemic load a week")
        ]
        if let first = summary.breakdown(leading: SystemicLoadStyle.leadingCount).leading.first {
            parts.append("\(first.name) \(IOSFormat.wholePercent(first.share))")
        }
        return parts.joined(separator: ", ")
    }
}
