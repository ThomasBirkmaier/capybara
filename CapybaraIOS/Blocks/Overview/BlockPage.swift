import SwiftUI
import SwiftData
import CapybaraTraining

/// A page behind the block page's tiles (issue #980): the list a tile stands for, or one
/// exercise's charts. Pushed through `AppRouter.openBlockPage(_:of:)`, onto the path of the tab
/// that shows the block page: Progress (the running block) or Plan (a block's review).
enum BlockPage: Hashable {
    case sessions
    case stronger
    case effort
    case load
    case exercise(UUID)
}

/// The screen of a `BlockPage`.
struct BlockPageDestination: View {
    let blockID: UUID
    let page: BlockPage

    var body: some View {
        switch page {
        case .sessions: BlockSessionsScreen(blockID: blockID)
        case .stronger: BlockStrongerScreen(blockID: blockID)
        case .effort: BlockEffortScreen(blockID: blockID)
        case .load: SystemicLoadScreen(blockID: blockID)
        case .exercise(let id): BlockExerciseScreen(blockID: blockID, exerciseID: id)
        }
    }
}

/// A block's last computed review in `AppRouter.blockReviews`, with what it was computed for.
struct CachedBlockReview {
    /// The store, the weight steps and the day a review was computed for: while they stay, so
    /// does the review.
    struct Key: Equatable {
        var generation: Int
        var step: Double
        var oneRMStep: Double
        var day: Date
    }

    let review: BlockReview.Review
    let key: Key
}

/// Computes a block's review (issue #980) and hands it to its content. On every appearance it
/// first shows the last review of the block in `AppRouter.blockReviews` (so a page pushed from the
/// block page draws at once), then, after that first frame, computes it afresh only when the store,
/// the weight steps or the day moved on since, so a session finished meanwhile shows. Only the
/// block's own athlete's blocks and snapshots go in (a coached athlete's block never mixes with the
/// own history).
struct BlockReviewReader<Content: View>: View {
    let blockID: UUID
    let content: (TrainingBlock, BlockReview.Review) -> Content

    @Environment(AppRouter.self) private var router
    @Query private var blocks: [TrainingBlock]
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var allPhysiology: [StrengthSnapshot]
    private var prefs = WeightUnitPreference()
    private var storeChanges = StoreChanges.shared

    @State private var review: BlockReview.Review?

    init(
        blockID: UUID,
        @ViewBuilder content: @escaping (TrainingBlock, BlockReview.Review) -> Content
    ) {
        self.blockID = blockID
        self.content = content
    }

    private var block: TrainingBlock? { blocks.first { $0.id == blockID } }

    var body: some View {
        Group {
            if let block, let review {
                content(block, review)
            } else if block == nil {
                CapyEmptyState.page("Block not found", message: "This block no longer exists.")
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 200)
            }
        }
        .onAppear {
            if let cached = router.blockReviews[blockID] { review = cached.review }
        }
        .task {
            // After the first frame, so the cached review (or the spinner) shows meanwhile.
            await Task.yield()
            load()
        }
    }

    private func load() {
        guard let block else {
            review = nil
            return
        }
        let key = CachedBlockReview.Key(
            generation: storeChanges.generation, step: prefs.effectiveStepKg,
            oneRMStep: prefs.oneRMIncrementKg, day: Calendar.current.startOfDay(for: Date())
        )
        if let cached = router.blockReviews[blockID], cached.key == key {
            if review != cached.review { review = cached.review }
            return
        }
        let profileID = block.profile?.id
        let computed = BlockReview.review(
            of: block,
            blocks: blocks.filter { $0.profile?.id == profileID },
            allMetrics: allMetrics,
            snapshots: allPhysiology.filter { $0.profile?.id == profileID },
            profile: block.profile?.powerProfile,
            increment: prefs.effectiveStepKg,
            oneRMIncrement: prefs.oneRMIncrementKg,
            curves: LoadCurves.learned(for: block.profile)
        )
        router.blockReviews[blockID] = CachedBlockReview(review: computed, key: key)
        if review != computed { review = computed }
    }
}

/// The scroll page every block screen draws on: one column at the screen's edge, cards
/// `cardGap` apart.
struct BlockPageScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                content
            }
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.top, CapyTheme.space8)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
    }
}

/// A section's title above its card on a block page, `sectionTitleGap` above it.
struct BlockPageSection<Content: View>: View {
    let title: LocalizedStringKey
    var caption: LocalizedStringKey?
    /// What the section's figures are, behind an ⓘ beside the title instead of a caption (#1009).
    var info: LocalizedStringResource?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.sectionTitleGap) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 0) {
                    Text(title)
                        .capySectionTitle()
                        .foregroundStyle(CapyTheme.ink)
                        .accessibilityAddTraits(.isHeader)
                    if let info {
                        CapyInfoButton("What these figures are", lines: info)
                    }
                }
                if let caption {
                    Text(caption)
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            content
        }
        .padding(.top, CapyTheme.space8)
    }
}
