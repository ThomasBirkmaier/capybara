import SwiftUI
import CapybaraTraining

/// Behind the block page's "Stronger" tile (issue #980): every exercise's change from the start
/// to the end of the block, main lifts with their variations and accessories apart, largest
/// change first; a row opens the exercise's charts. Then the block's bests, what the deload did and
/// the bike's threshold and efficiency.
struct BlockStrongerScreen: View {
    let blockID: UUID

    @Environment(AppRouter.self) private var router
    private var prefs = WeightUnitPreference()

    init(blockID: UUID) {
        self.blockID = blockID
    }

    private var text: BlockOverviewText { BlockOverviewText(unit: prefs.unit) }
    private var reviewText: BlockReviewText { BlockReviewText(unit: prefs.unit) }

    var body: some View {
        BlockReviewReader(blockID: blockID) { _, review in
            BlockPageScroll {
                let progress = review.progress
                if progress.main.isEmpty && progress.accessories.isEmpty {
                    CapyEmptyState.row(
                        "An exercise shows here once it was trained on two days of the block.",
                        systemImage: "chart.line.uptrend.xyaxis", framed: true
                    )
                }
                let scale = Self.scale(progress)
                if !progress.main.isEmpty {
                    BlockPageSection(
                        title: "Main lifts & variations",
                        info: "Estimated 1RM after the first and the last session."
                    ) {
                        changesCard(progress.main, scale: scale, blockID: review.blockID)
                    }
                }
                if !progress.accessories.isEmpty {
                    BlockPageSection(
                        title: "Accessories",
                        info: "Top set of the first and the last session, deload weeks left out."
                    ) {
                        changesCard(progress.accessories, scale: scale, blockID: review.blockID)
                    }
                }
                if !review.records.isEmpty {
                    recordsCard(review.records)
                }
                if let deload = review.deload {
                    deloadCard(deload)
                }
                if let ride = review.ride, hasBikeTrend(ride) {
                    bikeCard(ride)
                }
            }
        }
        .navigationTitle("Stronger")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The largest change on the page, at least 5 %, so every bar shares one scale.
    private static func scale(_ progress: BlockReview.StrengthProgress) -> Double {
        let changes = (progress.main + progress.accessories).compactMap(\.relativeChange).map(abs)
        return max(0.05, changes.max() ?? 0)
    }

    // MARK: - Changes

    private func changesCard(_ changes: [BlockReview.ExerciseChange], scale: Double, blockID: UUID) -> some View {
        CapyRowGroup {
            ForEach(Array(changes.enumerated()), id: \.element.id) { index, change in
                if index > 0 { CapyRowDivider() }
                Button {
                    router.openBlockPage(.exercise(change.id), of: blockID)
                } label: {
                    changeRow(change, scale: scale)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityValue(Text(verbatim: text.detail(change)))
                .accessibilityHint(Text("Shows the exercise's charts"))
            }
        }
    }

    private func changeRow(_ change: BlockReview.ExerciseChange, scale: Double) -> some View {
        HStack(spacing: CapyTheme.space12) {
            // One line (#1009): the start and end figures are on the exercise's page and read by
            // VoiceOver; a variation carries a small branch glyph instead of a "Variation" label.
            HStack(spacing: CapyTheme.space8) {
                if change.isVariation {
                    Image(systemName: "arrow.turn.down.right")
                        .font(.capyCaption.weight(.semibold))
                        .foregroundStyle(CapyTheme.faint)
                        .accessibilityHidden(true)
                }
                Text(verbatim: change.name)
                    .font(.capyRowTitle)
                    .foregroundStyle(CapyTheme.ink)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ChangeBar(change: change.relativeChange ?? 0, scale: scale, direction: change.direction)
                .frame(width: 64, height: 8)
                .accessibilityHidden(true)
            Text(verbatim: text.change(change))
                .font(.capyNum)
                .foregroundStyle(text.tint(change.direction) ?? CapyTheme.ink)
                .frame(minWidth: 52, alignment: .trailing)
            CapyRowChevron()
        }
        .capyGroupRow()
    }

    // MARK: - Bests, deload, bike

    /// The bests and the deload are lists, so their titles stand above the card (design language
    /// §6 "Section titles", issue #1033); the bike's figures are one thing and keep theirs inside.
    private func recordsCard(_ records: [StrengthSessionSummary.Record]) -> some View {
        BlockPageSection(title: "Bests in this block") {
            CapyRowGroup {
                ForEach(Array(records.enumerated()), id: \.element.id) { index, record in
                    if index > 0 { CapyRowDivider() }
                    HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                        Image(systemName: "star.fill")
                            .font(.capyCaption)
                            .foregroundStyle(CapyTheme.success)
                            .accessibilityHidden(true)
                        Text(record.name)
                            .font(.capyRowTitle)
                            .foregroundStyle(CapyTheme.ink)
                        Spacer(minLength: CapyTheme.space8)
                        Text(StrengthSummaryText(unit: prefs.unit).record(record.kind))
                            .font(.capyCaption)
                            .monospacedDigit()
                            .foregroundStyle(CapyTheme.muted)
                            .multilineTextAlignment(.trailing)
                    }
                    .capyGroupRow()
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func deloadCard(_ deload: BlockReview.DeloadEffect) -> some View {
        BlockPageSection(
            title: "What the deload did",
            caption: deload.lifts.contains(where: { $0.after == nil })
                ? "The effect shows after your first session following the deload." : nil
        ) {
            CapyRowGroup {
                ForEach(Array(deload.lifts.enumerated()), id: \.element.id) { index, lift in
                    if index > 0 { CapyRowDivider() }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lift.name)
                            .font(.capyRowTitle)
                            .foregroundStyle(CapyTheme.ink)
                        Text(verbatim: reviewText.deloadLine(lift))
                            .font(.capyRowSubtitle)
                            .foregroundStyle(CapyTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .capyGroupRow()
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func hasBikeTrend(_ ride: BlockReview.RideFigures) -> Bool {
        ProgressText.threshold(first: ride.firstThresholdWatts, last: ride.lastThresholdWatts) != nil
            || (ride.efficiency != nil && ride.unitName != nil)
    }

    private func bikeCard(_ ride: BlockReview.RideFigures) -> some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                StatsCardTitle("Bike")
                if let threshold = ProgressText.threshold(
                    first: ride.firstThresholdWatts, last: ride.lastThresholdWatts
                ) {
                    Text(verbatim: threshold)
                        .font(.capyRowSubtitle)
                        .foregroundStyle(CapyTheme.muted)
                }
                if let efficiency = ride.efficiency, let unit = ride.unitName {
                    HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: unit)
                                .font(.capyRowTitle)
                                .foregroundStyle(CapyTheme.ink)
                            Text(verbatim: reviewText.efficiency(efficiency))
                                .font(.capyRowSubtitle)
                                .foregroundStyle(CapyTheme.muted)
                        }
                        Spacer(minLength: CapyTheme.space8)
                        CapyTag(
                            label: RideHistoryText.delta(efficiency.delta, .efficiency),
                            tint: RideHistoryText.tint(efficiency.verdict)
                        )
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// A change as a bar to the right (up) or the left (down) of a middle line, on a scale every row
/// of the page shares.
private struct ChangeBar: View {
    let change: Double
    let scale: Double
    let direction: BlockReview.Direction

    var body: some View {
        GeometryReader { proxy in
            let half = proxy.size.width / 2
            let length = max(2, half * min(1, abs(change) / scale))
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(CapyTheme.faint)
                    .frame(width: 1, height: proxy.size.height + 6)
                    .offset(x: half - 0.5)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(color)
                    .frame(width: length, height: proxy.size.height)
                    .offset(x: change >= 0 ? half : half - length)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
        }
    }

    private var color: Color {
        switch direction {
        case .rising: CapyTheme.strength
        case .falling: CapyTheme.caution
        case .flat: CapyTheme.faint
        }
    }
}
