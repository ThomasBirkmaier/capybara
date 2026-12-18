import SwiftUI
import SwiftData
import CapybaraTraining

/// The review of a block as a sheet (issue #521): opened when a block is closed by hand, from the
/// finished last session of a block, and from "Earlier blocks". Its own plain stack, like
/// Settings, so "Claude exchange" can be pushed inside it.
struct BlockReviewSheet: View {
    let blockID: UUID

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            BlockReviewScreen(blockID: blockID)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}

/// The block's review (issue #521, review section 11): the main lifts' running 1RM estimate from
/// the start to the end of the block (issue #745), plan vs. actual, hard sets per muscle and
/// week, the bests, the rides and what the deload did; then "Plan next block with Claude" and the share menu (block
/// report as PDF, or the review as an image). All figures come from `BlockReview`.
struct BlockReviewScreen: View {
    let blockID: UUID

    @Query private var blocks: [TrainingBlock]
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var allPhysiology: [StrengthSnapshot]
    var prefs = WeightUnitPreference()

    @State private var review: BlockReview.Review?
    @State private var selectedGroup: GroupSelection?
    @State private var reportRequest = 0
    @State private var isRenderingReport = false
    @State private var sharedImage: SharedImage?

    private struct GroupSelection: Identifiable {
        let index: Int
        var id: Int { index }
    }

    private struct SharedImage: Identifiable {
        let id = UUID()
        let item: Any
    }

    private var block: TrainingBlock? { blocks.first { $0.id == blockID } }
    private var text: BlockReviewText { BlockReviewText(unit: prefs.unit) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                if let review {
                    Text(verbatim: text.period(review))
                        .font(.capyRowSubtitle)
                        .foregroundStyle(CapyTheme.muted)
                    tiles(review)
                    if !review.lifts.isEmpty {
                        liftsCard(review.lifts)
                    }
                    if !review.adherence.days.isEmpty {
                        CapyCard {
                            PlanActualKPIView(summary: review.adherence)
                        }
                    }
                    if review.hardSets.total > 0 {
                        hardSetsCard(review.hardSets)
                    }
                    if !review.records.isEmpty {
                        recordsCard(review.records)
                    }
                    if let ride = review.ride {
                        rideCard(ride)
                    }
                    if let deload = review.deload {
                        deloadCard(deload)
                    }
                    BlockReviewClaudeCard()
                    if let block {
                        BlockReviewRepeatCard(block: block)
                    }
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.top, CapyTheme.space8)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
        .navigationTitle(block.map { $0.name.isEmpty ? String(localized: "Block") : $0.name }
            ?? String(localized: "Block"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                shareMenu
            }
        }
        .modifier(BlockExportToolbar(
            blockID: review?.blockID, menuLabel: "Export report", request: reportRequest,
            onBusyChange: { isRenderingReport = $0 }
        ))
        .sheet(item: $sharedImage) { shared in
            ShareSheet(activityItems: [shared.item])
        }
        .sheet(item: $selectedGroup) { selection in
            if let review {
                MuscleGroupDetailSheet(
                    result: review.hardSets, groupIndex: selection.index, unit: prefs.unit, measure: .hardSets
                )
            }
        }
        .onAppear(perform: refresh)
    }

    private func refresh() {
        guard let block else {
            review = nil
            return
        }
        let profileID = block.profile?.id
        review = BlockReview.review(
            of: block,
            blocks: blocks.filter { $0.profile?.id == profileID },
            allMetrics: allMetrics,
            snapshots: allPhysiology.filter { $0.profile?.id == profileID },
            profile: block.profile?.powerProfile,
            increment: prefs.effectiveStepKg,
            oneRMIncrement: prefs.oneRMIncrementKg,
            curves: LoadCurves.learned(for: block.profile)
        )
    }

    // MARK: - Share

    private var shareMenu: some View {
        Menu {
            Button("Block report (PDF)", systemImage: "doc.richtext") { reportRequest += 1 }
                .disabled(isRenderingReport)
            Button("As image", systemImage: "photo") { shareImage() }
        } label: {
            if isRenderingReport {
                ProgressView()
                    .accessibilityLabel(Text("Share"))
            } else {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }
        .disabled(review == nil)
    }

    /// Renders the 4:5 review card and hands it to the share sheet; nothing leaves the device
    /// until the athlete picks a target there.
    private func shareImage() {
        guard let review else { return }
        let renderer = ImageRenderer(content: BlockReviewShareCard(review: review, text: text))
        renderer.scale = RideShareCard.scale
        guard let image = renderer.uiImage else { return }
        let name = review.name.isEmpty ? String(localized: "Block") : review.name
        if let item = RideImageItem.make(image: image, name: name) {
            sharedImage = SharedImage(item: item)
        } else {
            sharedImage = SharedImage(item: image)
        }
    }

    // MARK: - Cards

    private func cardTitle(_ title: LocalizedStringKey) -> some View {
        StatsCardTitle(title)
    }

    private func tiles(_ review: BlockReview.Review) -> some View {
        CapyCard {
            CapyTileRow {
                RideStatTile(title: String(localized: "Weeks"), value: "\(review.weeks)")
                RideStatTile(title: String(localized: "Sessions"), value: "\(review.completedDays)")
                RideStatTile(
                    title: String(localized: "Plan"),
                    value: review.adherence.planCompletion.map { IOSFormat.wholePercent($0) } ?? "—"
                )
                RideStatTile(title: String(localized: "Records"), value: "\(review.records.count)")
            }
        }
    }

    private func liftsCard(_ lifts: [BlockReview.LiftChange]) -> some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                cardTitle("Estimated 1RM, start → end")
                ForEach(lifts) { lift in
                    HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(lift.name)
                                .font(.capyRowTitle)
                                .foregroundStyle(CapyTheme.ink)
                            Text(verbatim: text.startToEnd(lift))
                                .font(.capyRowSubtitle)
                                .monospacedDigit()
                                .foregroundStyle(CapyTheme.muted)
                        }
                        Spacer(minLength: CapyTheme.space8)
                        if let change = lift.change {
                            CapyTag(label: text.change(lift), tint: text.tint(change))
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                Text("The running 1RM estimate from your rated sets, after the block's first and last session.")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// One list card (#957): the title as its first row, then a row per muscle.
    private func hardSetsCard(_ result: TonnageDistribution.Result) -> some View {
        CapyRowGroup {
            cardTitle("Hard sets per muscle and week")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, CapyTheme.cardPadding)
                .padding(.top, CapyTheme.cardPadding)
                .padding(.bottom, CapyTheme.space4)
            MuscleGroupListView(result: result, unit: prefs.unit, measure: .hardSets, framed: false) { index in
                selectedGroup = GroupSelection(index: index)
            }
        }
    }

    private func recordsCard(_ records: [StrengthSessionSummary.Record]) -> some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                cardTitle("Bests in this block")
                ForEach(records) { record in
                    HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(CapyTheme.success)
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
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func rideCard(_ ride: BlockReview.RideFigures) -> some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                cardTitle("Bike")
                CapyTileRow {
                    RideStatTile(title: String(localized: "Rides"), value: "\(ride.rides)")
                    RideStatTile(
                        title: String(localized: "Time"), value: IOSFormat.stopwatch(ride.durationSeconds)
                    )
                    RideStatTile(
                        title: String(localized: "Work"), value: RideSummaryText.kilojoules(ride.kilojoules)
                    )
                }
                if let threshold = ProgressText.threshold(
                    first: ride.firstThresholdWatts, last: ride.lastThresholdWatts
                ) {
                    Text(verbatim: threshold)
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
                if let efficiency = ride.efficiency, let unit = ride.unitName {
                    HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: unit)
                                .font(.capyRowTitle)
                                .foregroundStyle(CapyTheme.ink)
                            Text(verbatim: text.efficiency(efficiency))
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

    private func deloadCard(_ deload: BlockReview.DeloadEffect) -> some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                cardTitle("What the deload did")
                ForEach(deload.lifts) { lift in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lift.name)
                            .font(.capyRowTitle)
                            .foregroundStyle(CapyTheme.ink)
                        Text(verbatim: text.deloadLine(lift))
                            .font(.capyRowSubtitle)
                            .foregroundStyle(CapyTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
                if deload.lifts.contains(where: { $0.after == nil }) {
                    Text("The effect shows after your first session following the deload.")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
