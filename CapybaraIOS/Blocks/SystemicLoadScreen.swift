import SwiftUI
import CapybaraTraining

/// The detail page behind the block page's "Load" tile (issues #977, #980): one column per
/// week of the block, stacked by the exercises with the most load and the rest, with the planned
/// load as a dashed mark and the deload week named; then the hard sets per muscle on one axis and,
/// below, the full list of muscle groups with their per-muscle half sheet.
///
/// Reads the block's review through `BlockReviewReader` like the other block pages, so its
/// `systemicLoad` and `hardSets` are the ones the "Load" tile shows.
struct SystemicLoadScreen: View {
    let blockID: UUID

    var prefs = WeightUnitPreference()

    @State private var selectedGroup: GroupSelection?

    private struct GroupSelection: Identifiable {
        let index: Int
        var id: Int { index }
    }

    var body: some View {
        BlockReviewReader(blockID: blockID) { _, review in
            BlockPageScroll {
                if let summary = review.systemicLoad {
                    weeksCard(summary)
                }
                if review.hardSets.total > 0 {
                    musclesCard(review.hardSets)
                }
            }
            .sheet(item: $selectedGroup) { selection in
                MuscleGroupDetailSheet(
                    result: review.hardSets, groupIndex: selection.index, unit: prefs.unit, measure: .hardSets
                )
            }
        }
        .navigationTitle("Systemic load")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Weeks

    private func weeksCard(_ summary: BlockSystemicLoad.Summary) -> some View {
        let leading = summary.breakdown(leading: SystemicLoadStyle.leadingCount).leading
        return CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                // What systemic load is, behind an ⓘ beside the title like the other cards (#1009).
                HStack(spacing: 0) {
                    StatsCardTitle("Per week")
                    CapyInfoButton(
                        "What systemic load means",
                        lines: "How much a hard set (RPE 7 or more) taxes the whole body beyond its muscles.",
                        "Each exercise has a value from 0.05 (lateral raise) to 1.0 (squat), weighted by RPE.",
                        "The mean per training week leaves out deload weeks."
                    )
                    Spacer(minLength: CapyTheme.space8)
                    Text("\(IOSFormat.systemicLoad(summary.perWeek)) per training week")
                        .font(.capyCaption)
                        .monospacedDigit()
                        .foregroundStyle(CapyTheme.muted)
                }
                SystemicLoadWeekColumns(summary: summary, leadingIDs: leading.map(\.id))
                    .frame(height: 140)
                legend(leading)
            }
        }
    }

    private func legend(_ leading: [BlockSystemicLoad.ExerciseLoad]) -> some View {
        var entries: [(name: String, fill: Color)] = leading.enumerated().map { index, exercise in
            (name: exercise.name, fill: SystemicLoadStyle.fill(index))
        }
        entries.append((name: String(localized: "Other"), fill: SystemicLoadStyle.restFill))
        return CapyFlowLegend(entries: entries)
            .accessibilityHidden(true)
    }

    // MARK: - Muscles

    private func musclesCard(_ hardSets: TonnageDistribution.Result) -> some View {
        CapyRowGroup {
            VStack(alignment: .leading, spacing: CapyTheme.space8) {
                // #1009: what the band means, behind an ⓘ beside the title.
                HStack(spacing: 0) {
                    StatsCardTitle("Hard sets per muscle and week")
                    CapyInfoButton(
                        "What the band means",
                        lines: "The band marks 10 to 20 hard sets a week, a range often recommended for muscle growth."
                    )
                }
                MuscleSetStrip(hardSets: hardSets)
                    .frame(height: 44)
            }
            // The strip's readout box reaches down over the first rows of the list.
            .zIndex(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, CapyTheme.cardPadding)
            .padding(.top, CapyTheme.cardPadding)
            .padding(.bottom, CapyTheme.space4)
            MuscleGroupListView(result: hardSets, unit: prefs.unit, measure: .hardSets, framed: false) { index in
                selectedGroup = GroupSelection(index: index)
            }
        }
    }
}

/// The legend under the week columns: a small swatch and a name per entry, wrapping onto a second
/// line when the names don't fit.
private struct CapyFlowLegend: View {
    let entries: [(name: String, fill: Color)]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: CapyTheme.space12) { items }
            VStack(alignment: .leading, spacing: CapyTheme.space4) { items }
        }
    }

    @ViewBuilder private var items: some View {
        ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
            HStack(spacing: CapyTheme.space4) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(entry.fill)
                    .frame(width: 10, height: 6)
                Text(verbatim: entry.name)
                    .font(.capyMicro)
                    .foregroundStyle(CapyTheme.muted)
                    .lineLimit(1)
            }
        }
        HStack(spacing: CapyTheme.space4) {
            DashedMark()
                .frame(width: 10, height: 1)
            Text("Plan")
                .font(.capyMicro)
                .foregroundStyle(CapyTheme.muted)
        }
    }
}

/// A short dashed line in `muted`: the planned load's mark.
private struct DashedMark: View {
    var body: some View {
        GeometryReader { proxy in
            Path { path in
                path.move(to: CGPoint(x: 0, y: proxy.size.height / 2))
                path.addLine(to: CGPoint(x: proxy.size.width, y: proxy.size.height / 2))
            }
            .stroke(CapyTheme.muted, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
        }
    }
}

/// One column per week of the block: the done load stacked by the leading exercises (bottom up,
/// the most load at the bottom) and the rest on top, the planned load as a dashed mark across the
/// column. Each column is one accessibility element with its numbers. Touch and hold, then move,
/// reads a week's numbers like every other chart (issue #865): its exercises, the rest, done and
/// planned.
private struct SystemicLoadWeekColumns: View {
    let summary: BlockSystemicLoad.Summary
    let leadingIDs: [UUID]

    private static let labelHeight: CGFloat = 16
    private static let columnGap: CGFloat = 8

    private var scale: Double {
        max(summary.weeks.map { max($0.done, $0.planned) }.max() ?? 0, 0.001) * 1.08
    }

    var body: some View {
        let scale = self.scale
        GeometryReader { proxy in
            let chartHeight = max(0, proxy.size.height - Self.labelHeight - CapyTheme.space4)
            VStack(spacing: CapyTheme.space4) {
                HStack(alignment: .bottom, spacing: Self.columnGap) {
                    ForEach(Array(summary.weeks.enumerated()), id: \.element.id) { index, week in
                        column(week, scale: scale, height: chartHeight)
                            .frame(maxWidth: .infinity)
                            .frame(height: chartHeight, alignment: .bottom)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text(verbatim: accessibilityText(week, index: index)))
                    }
                }
                .frame(height: chartHeight)
                .canvasReadout(sized: { fraction, size in readout(at: fraction, width: size.width, scale: scale) })
                HStack(spacing: Self.columnGap) {
                    ForEach(Array(summary.weeks.enumerated()), id: \.element.id) { index, week in
                        Text(verbatim: label(week, index: index))
                            .font(.capyMicro)
                            .foregroundStyle(CapyTheme.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity)
                            .frame(height: Self.labelHeight)
                    }
                }
                .accessibilityHidden(true)
            }
        }
    }

    /// The centre of each column as a fraction of the width, the same layout as the `HStack`.
    private func centres(width: CGFloat) -> [Double] {
        let count = summary.weeks.count
        guard count > 0, width > 0 else { return [] }
        let columnWidth = max(0, (width - Self.columnGap * CGFloat(count - 1)) / CGFloat(count))
        return (0..<count).map { index in
            Double((CGFloat(index) * (columnWidth + Self.columnGap) + columnWidth / 2) / width)
        }
    }

    /// The week nearest the finger: each named exercise and the rest with their load, then done
    /// (a dot on the column's top) and planned (a dot on the dashed mark).
    private func readout(at fraction: Double, width: CGFloat, scale: Double) -> ChartReadoutContent<Double>? {
        let centres = centres(width: width)
        guard let index = ChartReadout.nearestIndex(to: fraction, in: centres) else { return nil }
        let week = summary.weeks[index]
        let segments = summary.segments(of: week, for: leadingIDs)
        let names = summary.breakdown(leading: SystemicLoadStyle.leadingCount).leading.map(\.name)
        var rows: [ChartReadoutRow] = zip(names, segments.named).enumerated().compactMap { offset, entry in
            entry.1 > 0
                ? ChartReadoutRow(entry.0, IOSFormat.systemicLoad(entry.1), color: SystemicLoadStyle.fill(offset))
                : nil
        }
        if segments.rest > 0 {
            rows.append(ChartReadoutRow(
                String(localized: "Other"), IOSFormat.systemicLoad(segments.rest), color: SystemicLoadStyle.restFill
            ))
        }
        let top = { (value: Double) -> Double in 1 - min(value / scale, 1) }
        rows.append(ChartReadoutRow(
            String(localized: "Done"), IOSFormat.systemicLoad(week.done), color: CapyTheme.ink,
            y: week.done > 0 ? top(week.done) : nil
        ))
        if week.planned > 0 {
            rows.append(ChartReadoutRow(
                String(localized: "Plan"), IOSFormat.systemicLoad(week.planned), color: CapyTheme.muted,
                y: top(week.planned)
            ))
        }
        return ChartReadoutContent(
            x: centres[index], title: label(week, index: index), rows: rows,
            isPeak: TouchDetent.isPeak(week.done, in: summary.weeks.map(\.done))
        )
    }

    private func label(_ week: BlockSystemicLoad.Week, index: Int) -> String {
        week.isDeload ? String(localized: "Deload") : String(localized: "W\(index + 1)")
    }

    private func column(_ week: BlockSystemicLoad.Week, scale: Double, height: CGFloat) -> some View {
        let segments = summary.segments(of: week, for: leadingIDs)
        let fills = segments.named.indices.map { SystemicLoadStyle.fill($0) }
        var parts: [(value: Double, fill: Color)] = zip(segments.named, fills).map { (value: $0, fill: $1) }
        parts.append((value: segments.rest, fill: SystemicLoadStyle.restFill))
        let shown = parts.filter { $0.value > 0 }
        return ZStack(alignment: .bottom) {
            VStack(spacing: 2) {
                ForEach(Array(Array(shown.enumerated()).reversed()), id: \.offset) { _, part in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(part.fill)
                        .frame(height: max(1, height * CGFloat(part.value / scale) - 2))
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
            if week.planned > 0 {
                DashedMark()
                    .frame(height: 2)
                    .padding(.horizontal, -3)
                    .offset(y: -height * CGFloat(week.planned / scale) + 1)
            }
        }
    }

    private func accessibilityText(_ week: BlockSystemicLoad.Week, index: Int) -> String {
        let done = IOSFormat.systemicLoad(week.done)
        let planned = IOSFormat.systemicLoad(week.planned)
        return String(localized: "\(label(week, index: index)): \(done) done, \(planned) planned")
    }
}

/// Every muscle group's hard sets per week as a dot on one axis from 0 to 20 (further when a
/// muscle gets more), the band from 10 to 20 drawn quietly behind, the most and the fewest named.
/// Decorative for VoiceOver: the list below carries the same numbers. Touch and hold, then move,
/// names the muscles under the finger with their sets (issue #865), every dot that overlaps the
/// nearest one, so a cluster can be told apart.
private struct MuscleSetStrip: View {
    let hardSets: TonnageDistribution.Result

    private static let dot: CGFloat = 10

    private var groups: [TonnageDistribution.GroupSlice] { hardSets.groups.filter { $0.group != nil } }
    private var top: Double { max(20, (groups.map(\.tonnage).max() ?? 0).rounded(.up)) }

    /// Where a value's dot centre sits in a strip `total` points wide.
    private func position(_ value: Double, total: CGFloat) -> CGFloat {
        Self.dot / 2 + max(1, total - Self.dot) * CGFloat(min(value, top) / top)
    }

    var body: some View {
        let groups = self.groups
        let spread = BlockSystemicLoad.muscleSpread(hardSets)
        GeometryReader { proxy in
            let x = { (value: Double) -> CGFloat in position(value, total: proxy.size.width) }
            ZStack(alignment: .topLeading) {
                Capsule()
                    .fill(CapyTheme.surfaceRaised)
                    .frame(width: proxy.size.width, height: 4)
                    .offset(y: Self.dot / 2 - 2)
                Capsule()
                    .fill(CapyTheme.surfaceRaised)
                    .overlay(Capsule().strokeBorder(CapyTheme.hairline, lineWidth: CapyTheme.hairlineWidth))
                    .frame(width: x(20) - x(10) + Self.dot, height: Self.dot + 2)
                    .offset(x: x(10) - Self.dot / 2, y: -1)
                ForEach(Array(groups.enumerated()), id: \.offset) { _, slice in
                    Circle()
                        .fill(CapyTheme.strength)
                        .overlay(Circle().strokeBorder(CapyTheme.surface, lineWidth: 1.5))
                        .frame(width: Self.dot, height: Self.dot)
                        .offset(x: x(slice.tonnage) - Self.dot / 2)
                }
                if let spread {
                    marker(spread.fewest.displayName, at: x(spread.fewestHardSets), width: proxy.size.width)
                    if spread.most != spread.fewest {
                        marker(spread.most.displayName, at: x(spread.mostHardSets), width: proxy.size.width)
                    }
                }
            }
        }
        .canvasReadout(sized: { fraction, size in readout(at: fraction, size: size) })
        .accessibilityHidden(true)
    }

    /// The muscles at the dot nearest the finger: that one and every dot it overlaps, most sets first.
    private func readout(at fraction: Double, size: CGSize) -> ChartReadoutContent<Double>? {
        guard size.width > 0, size.height > 0 else { return nil }
        let groups = self.groups
        let centres = groups.map { Double(position($0.tonnage, total: size.width)) }
        guard let index = ChartReadout.nearestIndex(to: fraction * size.width, in: centres) else { return nil }
        let rows = groups.indices
            .filter { abs(centres[$0] - centres[index]) < Double(Self.dot) }
            .sorted { groups[$0].tonnage > groups[$1].tonnage }
            .compactMap { other -> ChartReadoutRow? in
                groups[other].group.map { group in
                    ChartReadoutRow(
                        group.displayName, IOSFormat.setsPerWeek(groups[other].tonnage),
                        color: CapyTheme.strength, y: Double(Self.dot / 2 / size.height)
                    )
                }
            }
        guard !rows.isEmpty else { return nil }
        return ChartReadoutContent(
            x: centres[index] / Double(size.width), title: String(localized: "Hard sets per week"), rows: rows,
            isPeak: TouchDetent.isPeak(groups[index].tonnage, in: groups.map(\.tonnage))
        )
    }

    private func marker(_ name: String, at position: CGFloat, width: CGFloat) -> some View {
        Text(verbatim: name)
            .font(.capyMicro)
            .foregroundStyle(CapyTheme.muted)
            .lineLimit(1)
            .fixedSize()
            .frame(width: 96, alignment: position < width / 2 ? .leading : .trailing)
            .offset(x: position < width / 2 ? max(0, position - 5) : min(width - 96, position - 91),
                    y: Self.dot + CapyTheme.space8)
    }
}
