import SwiftUI
import CapybaraTraining

/// A block at a glance (issue #980): the one screen of a block's figures, for the running block
/// (Progress) and a block's review, a page in Plan above the block's own page (#1015, #1019). The
/// period and sessions a week on top, then four tiles, Done, Stronger, Effort vs. plan and Load,
/// each one figure that holds for every block, with the list behind it a tap away. After "Close
/// block" and from "Block complete", "Repeat block" follows below. The share menu exports the
/// block report (PDF) or the review as an image. It replaced the statistics screen's tabs and the
/// former review cards.
struct BlockOverviewScreen: View {
    let blockID: UUID
    /// The review after "Close block" or from "Block complete" (issue #1019): "Repeat block" below
    /// the tiles.
    var showsNextBlock = false

    @Environment(AppRouter.self) private var router
    private var prefs = WeightUnitPreference()

    @State private var reportRequest = 0
    @State private var isRenderingReport = false
    @State private var sharedImage: SharedImage?

    init(blockID: UUID, showsNextBlock: Bool = false) {
        self.blockID = blockID
        self.showsNextBlock = showsNextBlock
    }

    private struct SharedImage: Identifiable {
        let id = UUID()
        let item: Any
    }

    private var text: BlockOverviewText { BlockOverviewText(unit: prefs.unit) }

    var body: some View {
        BlockReviewReader(blockID: blockID) { block, review in
            BlockPageScroll {
                Text(verbatim: text.header(review))
                    .font(.capyRowSubtitle)
                    .monospacedDigit()
                    .foregroundStyle(CapyTheme.muted)
                BlockOverviewTileGrid(review: review, text: text) { page in
                    router.openBlockPage(page, of: review.blockID)
                }
                if showsNextBlock {
                    BlockReviewRepeatCard(block: block)
                        .padding(.top, CapyTheme.space8)
                }
            }
            .navigationTitle(review.name.isEmpty ? String(localized: "Block") : review.name)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    shareMenu(review)
                }
            }
            .modifier(BlockExportToolbar(
                blockID: review.blockID, menuLabel: "Export report", request: reportRequest,
                onBusyChange: { isRenderingReport = $0 }
            ))
        }
        .background(CapyTheme.background)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $sharedImage) { shared in
            ShareSheet(activityItems: [shared.item])
        }
    }

    // MARK: - Share

    private func shareMenu(_ review: BlockReview.Review) -> some View {
        Menu {
            Button("Block report (PDF)", systemImage: "doc.richtext") { reportRequest += 1 }
                .disabled(isRenderingReport)
            Button("As image", systemImage: "photo") { shareImage(review) }
        } label: {
            if isRenderingReport {
                ProgressView()
                    .accessibilityLabel(Text("Share"))
            } else {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }
    }

    /// Renders the 4:5 review card and hands it to the share sheet; nothing leaves the device
    /// until the athlete picks a target there.
    private func shareImage(_ review: BlockReview.Review) {
        let renderer = ImageRenderer(
            content: BlockReviewShareCard(review: review, text: BlockReviewText(unit: prefs.unit))
        )
        renderer.scale = RideShareCard.scale
        guard let image = renderer.uiImage else { return }
        let name = review.name.isEmpty ? String(localized: "Block") : review.name
        if let item = RideImageItem.make(image: image, name: name) {
            sharedImage = SharedImage(item: item)
        } else {
            sharedImage = SharedImage(item: image)
        }
    }
}
