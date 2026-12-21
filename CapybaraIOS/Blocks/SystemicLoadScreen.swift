import SwiftUI
import SwiftData
import CapybaraTraining

/// The detail page behind the block page's "Load" tile (issues #977, #980): one column per
/// week of the block, stacked by the exercises with the most load and the rest, with the planned
/// load as a dashed mark and the deload week named; then the hard sets per muscle on one axis and,
/// below, the full list of muscle groups with their per-muscle half sheet.
///
/// Self-contained over `blockID` (its own queries, filtered to the block's athlete like
/// `BlockReviewReader`), so the block page opens it through `AppRouter.openBlockPage(_:of:)`.
struct SystemicLoadScreen: View {
    let blockID: UUID

    @Query private var blocks: [TrainingBlock]
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var allPhysiology: [StrengthSnapshot]
    var prefs = WeightUnitPreference()

    @State private var summary: BlockSystemicLoad.Summary?
    @State private var hardSets: TonnageDistribution.Result = .empty
    @State private var selectedGroup: GroupSelection?

    private struct GroupSelection: Identifiable {
        let index: Int
        var id: Int { index }
    }

    private var block: TrainingBlock? { blocks.first { $0.id == blockID } }

    private static let explanation = String(localized: """
        Systemic load: how much a hard set (RPE 7 or more) taxes the whole body beyond the muscles it \
        trains. Each exercise has a value from 0.05 (lateral raise) to 1.0 (squat), weighted by the \
        set's RPE. The mean per training week leaves out deload weeks.
        """)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                if let summary {
                    weeksCard(summary)
                }
                if hardSets.total > 0 {
                    musclesCard
                }
                Text(Self.explanation)
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
                    .padding(.horizontal, CapyTheme.space4)
            }
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.top, CapyTheme.space8)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
        .navigationTitle("Systemic load")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $selectedGroup) { selection in
            MuscleGroupDetailSheet(
                result: hardSets, groupIndex: selection.index, unit: prefs.unit, measure: .hardSets
            )
        }
        .onAppear(perform: refresh)
    }

    private func refresh() {
        guard let block else {
            summary = nil
            hardSets = .empty
            return
        }
        let profileID = block.profile?.id
        let snapshots = allPhysiology.filter { $0.profile?.id == profileID }
        summary = BlockSystemicLoad.summary(
            of: block,
            blocks: blocks.filter { $0.profile?.id == profileID },
            allMetrics: allMetrics,
            snapshots: snapshots
        )
        hardSets = TonnageDistribution.distribution(
            days: block.allDays, allMetrics: allMetrics, snapshots: snapshots,
            increment: prefs.effectiveStepKg, values: .actual, measure: .hardSets
        )
    }

    // MARK: - Weeks

    private func weeksCard(_ summary: BlockSystemicLoad.Summary) -> some View {
        let leading = summary.breakdown(leading: SystemicLoadStyle.leadingCount).leading
        return CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                HStack(alignment: .firstTextBaseline) {
                    StatsCardTitle("Per week")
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

    private var musclesCard: some View {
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
/// column. Each column is one accessibility element with its numbers.
private struct SystemicLoadWeekColumns: View {
    let summary: BlockSystemicLoad.Summary
    let leadingIDs: [UUID]

    private static let labelHeight: CGFloat = 16
    private static let columnGap: CGFloat = 8

    var body: some View {
        let scale = max(summary.weeks.map { max($0.done, $0.planned) }.max() ?? 0, 0.001) * 1.08
        GeometryReader { proxy in
            let chartHeight = max(0, proxy.size.height - Self.labelHeight - CapyTheme.space4)
            HStack(alignment: .bottom, spacing: Self.columnGap) {
                ForEach(Array(summary.weeks.enumerated()), id: \.element.id) { index, week in
                    VStack(spacing: CapyTheme.space4) {
                        column(week, scale: scale, height: chartHeight)
                            .frame(height: chartHeight, alignment: .bottom)
                        Text(verbatim: label(week, index: index))
                            .font(.capyMicro)
                            .foregroundStyle(CapyTheme.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(height: Self.labelHeight)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: accessibilityText(week, index: index)))
                }
            }
        }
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
/// Decorative for VoiceOver: the list below carries the same numbers.
private struct MuscleSetStrip: View {
    let hardSets: TonnageDistribution.Result

    private static let dot: CGFloat = 10

    var body: some View {
        let groups = hardSets.groups.filter { $0.group != nil }
        let top = max(20, (groups.map(\.tonnage).max() ?? 0).rounded(.up))
        let spread = BlockSystemicLoad.muscleSpread(hardSets)
        GeometryReader { proxy in
            let width = max(1, proxy.size.width - Self.dot)
            let x = { (value: Double) -> CGFloat in Self.dot / 2 + width * CGFloat(min(value, top) / top) }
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
        .accessibilityHidden(true)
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
