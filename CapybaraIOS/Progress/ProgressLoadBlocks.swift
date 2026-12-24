import SwiftUI
import CapybaraTraining

// Issue #1003: "Blocks compared" on the Load page, the last blocks in four small charts instead
// of a table: one measure per tile, the chosen block's figure and its change against the block
// before. Every figure comes from `TrainingLoad`.

// MARK: - Blocks compared

/// One measure the tiles compare.
private enum LoadBlockMetric: CaseIterable, Hashable {
    case load, rideTime, twentyMinutes, fiveMinutes

    var title: String {
        switch self {
        case .load: String(localized: "Load per week")
        case .rideTime: String(localized: "Ride per week")
        case .twentyMinutes: String(localized: "Best 20 min")
        case .fiveMinutes: String(localized: "Best 5 min")
        }
    }

    var unit: String? {
        switch self {
        case .load: return nil
        case .rideTime: return "h"
        case .twentyMinutes, .fiveMinutes: return "W"
        }
    }

    /// Power as points on a line whose axis doesn't start at zero; load and time as bars.
    var isLine: Bool { self == .twentyMinutes || self == .fiveMinutes }

    func value(_ figures: TrainingLoad.BlockFigures) -> Double? {
        switch self {
        case .load: return figures.totalLoadPerWeek
        case .rideTime: return figures.rideHoursPerWeek
        case .twentyMinutes: return figures.bestTwentyMinutes.map(Double.init)
        case .fiveMinutes: return figures.bestFiveMinutes.map(Double.init)
        }
    }

    func text(_ figures: TrainingLoad.BlockFigures) -> String {
        guard let value = value(figures) else { return "–" }
        return self == .rideTime ? LoadText.hours(value) : LoadText.whole(value)
    }

    func change(_ change: TrainingLoad.BlockChange?) -> Double? {
        switch self {
        case .load: return change?.load
        case .rideTime: return change?.rideTime
        case .twentyMinutes: return change?.twentyMinutes
        case .fiveMinutes: return change?.fiveMinutes
        }
    }
}

/// The last blocks in four tiles, two a row (one at the accessibility type sizes). A tap on a
/// block's column, or swiping up and down with VoiceOver, picks it in all four.
struct LoadBlocksCard: View {
    /// Oldest first, at most four.
    let figures: [TrainingLoad.BlockFigures]
    let changes: [UUID: TrainingLoad.BlockChange]
    let runningBlockID: UUID?

    @State private var chosenID: UUID?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var selected: TrainingLoad.BlockFigures? {
        figures.first { $0.id == chosenID } ?? figures.last
    }

    private var rows: [[LoadBlockMetric]] {
        let perRow = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        let all = LoadBlockMetric.allCases
        return stride(from: 0, to: all.count, by: perRow).map { Array(all[$0..<min($0 + perRow, all.count)]) }
    }

    var body: some View {
        StatsChartCard("Blocks compared") {
            if let selected {
                Grid(horizontalSpacing: CapyTheme.space8, verticalSpacing: CapyTheme.space8) {
                    ForEach(rows, id: \.self) { row in
                        GridRow {
                            ForEach(row, id: \.self) { metric in
                                LoadBlockTile(
                                    metric: metric, figures: figures, selected: selected,
                                    change: metric.change(changes[selected.id]),
                                    caption: caption(selected), runningBlockID: runningBlockID,
                                    choose: { chosenID = $0 }
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    /// The chosen block's name. The running block is the pale column of the chart; only
    /// VoiceOver adds "so far", which cut long names in the middle on the tile (M5).
    private func caption(_ figures: TrainingLoad.BlockFigures) -> String {
        LoadText.name(figures.window)
    }
}

/// One measure for the last blocks: its name, the chosen block's figure with its change against
/// the block before, a small chart of the blocks with their start month, and the chosen block's name.
private struct LoadBlockTile: View {
    let metric: LoadBlockMetric
    let figures: [TrainingLoad.BlockFigures]
    let selected: TrainingLoad.BlockFigures
    let change: Double?
    let caption: String
    let runningBlockID: UUID?
    let choose: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space4) {
            Text(verbatim: metric.title)
                .capySubhead()
                .foregroundStyle(CapyTheme.muted)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space4) {
                ValueUnitText(metric.text(selected), unit: metric.value(selected) == nil ? nil : metric.unit,
                              size: .prominent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let change {
                    Text(verbatim: IOSFormat.signedPercent(change))
                        .font(.capyCaption.weight(.semibold))
                        .foregroundStyle(CapyTheme.muted)
                        .lineLimit(1)
                }
            }
            LoadBlockMiniChart(
                metric: metric, figures: figures, selectedID: selected.id, runningBlockID: runningBlockID
            )
                .frame(height: 58)
                .overlay {
                    // A block's whole column picks it.
                    HStack(spacing: 0) {
                        ForEach(figures) { block in
                            Button { choose(block.id) } label: {
                                Color.clear.contentShape(Rectangle())
                            }
                            .buttonStyle(.capyPress)
                        }
                    }
                }
                .padding(.top, CapyTheme.space4)
            Text(verbatim: caption)
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(CapyTheme.space12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous)
                .fill(CapyTheme.surfaceRaised)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: metric.title))
        .accessibilityValue(Text(verbatim: accessibilityValue))
        .accessibilityHint(Text("Swipe up or down to pick another block."))
        .accessibilityAdjustableAction { direction in
            guard let index = figures.firstIndex(where: { $0.id == selected.id }) else { return }
            switch direction {
            case .increment where index + 1 < figures.count: choose(figures[index + 1].id)
            case .decrement where index > 0: choose(figures[index - 1].id)
            default: break
            }
        }
    }

    private var accessibilityValue: String {
        let name = selected.id == runningBlockID ? String(localized: "\(caption) so far") : caption
        var parts = [name, [metric.text(selected), metric.unit].compactMap { $0 }.joined(separator: " ")]
        if let change {
            parts.append(String(localized: "\(IOSFormat.signedPercent(change)) against the block before"))
        }
        return parts.joined(separator: ", ")
    }
}

/// The blocks side by side, oldest first: bars for load (strength and ride stacked) and ride time,
/// points on a line for power, whose axis starts near the values so a few watts show. The running
/// block paler, the chosen one's month in `ink`.
private struct LoadBlockMiniChart: View {
    let metric: LoadBlockMetric
    let figures: [TrainingLoad.BlockFigures]
    let selectedID: UUID
    let runningBlockID: UUID?

    private static let labelHeight: CGFloat = 14

    var body: some View {
        VStack(spacing: 2) {
            Canvas { context, size in
                if metric.isLine {
                    drawLine(in: &context, size: size)
                } else {
                    drawBars(in: &context, size: size)
                }
            }
            HStack(spacing: 0) {
                ForEach(figures) { block in
                    Text(block.window.start, format: .dateTime.month(.abbreviated))
                        .font(StatsChartStyle.axisFont)
                        .fontWeight(block.id == selectedID ? .semibold : .medium)
                        // The other blocks' months are read too: `muted`, not `faint` (2.4:1).
                        .foregroundStyle(block.id == selectedID ? CapyTheme.ink : CapyTheme.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: Self.labelHeight)
        }
        .accessibilityHidden(true)
    }

    private func column(_ index: Int, width: CGFloat) -> CGFloat {
        width / CGFloat(max(figures.count, 1)) * (CGFloat(index) + 0.5)
    }

    private func drawBars(in context: inout GraphicsContext, size: CGSize) {
        let peak = figures.compactMap { metric.value($0) }.max() ?? 0
        guard peak > 0 else { return }
        let slot = size.width / CGFloat(max(figures.count, 1))
        let barWidth = min(slot * 0.56, 22)
        func height(_ value: Double) -> CGFloat { size.height * CGFloat(value / peak) }
        for (index, block) in figures.enumerated() {
            let opacity = block.id == runningBlockID ? 0.55 : 1
            let x = column(index, width: size.width) - barWidth / 2
            let parts: [(Double, Color)] = metric == .load
                ? [(block.strengthLoadPerWeek, LoadText.strengthColor), (block.rideLoadPerWeek, LoadText.rideColor)]
                : [(block.rideHoursPerWeek, LoadText.rideColor)]
            var bottom = size.height
            for (value, color) in parts where value > 0 {
                let rect = CGRect(x: x, y: bottom - height(value), width: barWidth, height: height(value))
                context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(color.opacity(opacity)))
                bottom -= height(value) + 1
            }
        }
    }

    private func drawLine(in context: inout GraphicsContext, size: CGSize) {
        let values = figures.map { metric.value($0) }
        let present = values.compactMap { $0 }
        guard let low = present.min(), let high = present.max() else { return }
        // At least ±10 W of air, so one block or equal values still sit mid-height.
        let pad = max((high - low) * 0.35, 10)
        let bottom = low - pad
        let span = high + pad - bottom
        let inset: CGFloat = 6
        func point(_ index: Int, _ value: Double) -> CGPoint {
            CGPoint(
                x: column(index, width: size.width),
                y: inset + (size.height - 2 * inset) * CGFloat(1 - (value - bottom) / span)
            )
        }
        // Lines only between neighbours that both have a value: a gap stays open.
        for index in values.indices.dropFirst() {
            guard let before = values[index - 1], let now = values[index] else { continue }
            var path = Path()
            path.move(to: point(index - 1, before))
            path.addLine(to: point(index, now))
            context.stroke(path, with: .color(CapyTheme.faint), lineWidth: 1.5)
        }
        for (index, value) in values.enumerated() {
            guard let value else { continue }
            let chosen = figures[index].id == selectedID
            let radius: CGFloat = chosen ? 4.5 : 3.5
            let center = point(index, value)
            let dot = Path(ellipseIn: CGRect(
                x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius
            ))
            if chosen {
                context.fill(dot, with: .color(LoadText.rideColor))
            } else {
                context.fill(dot, with: .color(CapyTheme.surfaceRaised))
                context.stroke(dot, with: .color(LoadText.rideColor), lineWidth: 1.75)
            }
        }
    }
}
