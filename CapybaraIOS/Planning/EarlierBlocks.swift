import SwiftUI
import SwiftData
import CapybaraTraining

/// One earlier block in the Plan tab and in "All earlier blocks": its name and a ring of how it
/// went (issue #997), one row of the earlier blocks' group (issue #957), or on a card of its own
/// with `card` (issue #580). A closed
/// block opens read-only; an open one the running block superseded opens in the editor, where it
/// can be closed. A long press deletes, confirmed by the owning screen through `onDelete`.
struct EarlierBlockRow: View {
    let block: TrainingBlock
    /// False inside a `CapyRowGroup`, which brings the card.
    var card = true
    let onDelete: () -> Void

    @Environment(AppRouter.self) private var router

    var body: some View {
        let counts = BlockOutcome.counts(block: block)
        Button(action: open) {
            PlanBlockRowLabel(
                title: title,
                caption: nil,
                card: card,
                trailing: AnyView(BlockOutcomeRing(counts: counts))
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: accessibilityLabel(counts)))
        .contextMenu {
            Button(role: .destructive, action: onDelete) {
                Label("Delete block", systemImage: "trash")
            }
        }
    }

    private var title: String {
        block.name.isEmpty ? String(localized: "Unnamed block") : block.name
    }

    /// "Base block, 13 strength sessions, 4 rides, 2 missed": the ring in words.
    private func accessibilityLabel(_ counts: BlockOutcome.Counts) -> String {
        let figures = counts.accessibilityText
        return figures.isEmpty ? title : title + ", " + figures
    }

    private func open() {
        if BlockLifecycle.isClosed(block.lifecycleCandidate) {
            router.planningPath.append(.earlierBlock(block.id))
        } else {
            router.planningPath.append(.block(block.id))
        }
    }
}

/// A block row's card on the Plan tab (issue #580), built like `RideListRow`: an optional icon
/// badge, the name, one caption line below, and a chevron. With `card` false it is one row of a
/// `CapyRowGroup` (issue #947) and brings no rounded card of its own.
struct PlanBlockRowLabel: View {
    let title: String
    let caption: String?
    var systemImage: String?
    /// The symbol's color: grey, or the accent text color for what Claude does (issue #957).
    var iconTint: Color = CapyTheme.muted
    var card = true
    /// Drawn before the chevron, such as an earlier block's ring (issue #997).
    var trailing: AnyView?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: CapyTheme.space12) {
            if let systemImage {
                CapyIconBadge(systemImage: systemImage, tint: iconTint)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.capyRowTitle)
                    .foregroundStyle(CapyTheme.ink)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                if let caption {
                    Text(caption)
                        .font(.capyRowSubtitle)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let trailing {
                trailing
            }
            CapyRowChevron()
        }
        .capyRowSurface(card: card)
    }
}

/// Every earlier block of the own profile by year, newest first (issue #577) — the Plan tab's
/// "All ›" next to "Earlier blocks", which there shows only the latest few. Long press deletes.
struct AllEarlierBlocksScreen: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppRouter.self) private var router
    @Environment(CalendarSync.self) private var calendarSync
    @Query private var blocks: [TrainingBlock]
    @Query private var profiles: [AthleteProfile]

    @State private var blockToDelete: TrainingBlock?

    private struct YearGroup: Identifiable {
        let year: Int
        var blocks: [TrainingBlock]
        var id: Int { year }
    }

    /// The earlier blocks as the Plan tab orders them (newest first), grouped by their start year.
    private var years: [YearGroup] {
        let profileID = profiles.ownProfile?.id
        let ids = PlanOverview.sections(of: PlanOverview.entries(of: blocks, profileID: profileID)).earlier
        let calendar = Calendar.current
        var result: [YearGroup] = []
        for block in ids.compactMap({ id in blocks.first { $0.id == id } }) {
            let year = calendar.component(.year, from: block.startDate)
            if let last = result.indices.last, result[last].year == year {
                result[last].blocks.append(block)
            } else {
                result.append(YearGroup(year: year, blocks: [block]))
            }
        }
        return result
    }

    var body: some View {
        // Issue #580: built like "All rides".
        ScrollView {
            LazyVStack(alignment: .leading, spacing: CapyTheme.sectionGap) {
                if years.isEmpty {
                    CapyEmptyState.page("No finished blocks yet", message: "Finished blocks appear here.")
                }
                ForEach(years) { group in
                    VStack(alignment: .leading, spacing: CapyTheme.sectionTitleGap) {
                        CapySectionHeader(title: String(group.year))
                        CapyRowGroup {
                            ForEach(Array(group.blocks.enumerated()), id: \.element.id) { index, block in
                                if index > 0 {
                                    CapyRowDivider()
                                }
                                EarlierBlockRow(block: block, card: false) { blockToDelete = block }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.top, CapyTheme.space16)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
        .navigationTitle("Earlier blocks")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "Delete “\(blockToDelete?.name ?? "")”?",
            isPresented: Binding(
                get: { blockToDelete != nil },
                set: { if !$0 { blockToDelete = nil } }
            ),
            titleVisibility: .visible,
            presenting: blockToDelete
        ) { block in
            Button("Delete block", role: .destructive) {
                CapyHaptics.play(.deleteConfirmed)
                delete(block)
            }
        } message: { _ in
            Text("""
                All weeks, days and logged sets of this block are deleted. \
                This can't be undone. Your 1RM history is kept.
                """)
        }
    }

    /// Like the Plan tab's delete (`AppRouter.delete`).
    private func delete(_ block: TrainingBlock) {
        router.delete(block, context: modelContext, calendarSync: calendarSync)
        blockToDelete = nil
    }
}
