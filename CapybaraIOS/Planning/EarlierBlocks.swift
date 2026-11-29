import SwiftUI
import SwiftData
import CapybaraTraining

/// One earlier block in the Plan tab and in "All earlier blocks": name, then
/// "1 Sep – 26 Oct · 22/24 days trained", on a card like a recent ride (issue #580). A closed
/// block opens read-only; an open one the running block superseded opens in the editor, where it
/// can be closed. A long press deletes, confirmed by the owning screen through `onDelete`.
struct EarlierBlockRow: View {
    let block: TrainingBlock
    let onDelete: () -> Void

    @Environment(AppRouter.self) private var router

    var body: some View {
        Button(action: open) {
            PlanBlockRowLabel(
                title: block.name.isEmpty ? String(localized: "Unnamed block") : block.name,
                caption: caption
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive, action: onDelete) {
                Label("Delete block", systemImage: "trash")
            }
        }
    }

    private var caption: String {
        let days = block.allDays
        let completed = days.count { $0.status == .completed }
        let trained = String(localized: "\(completed)/\(days.count) days trained")
        guard let first = days.map(\.date).min(), let last = days.map(\.date).max() else {
            return block.startDate.formatted(date: .abbreviated, time: .omitted)
        }
        return first.formatted(date: .abbreviated, time: .omitted)
            + " – " + last.formatted(date: .abbreviated, time: .omitted) + " · " + trained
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
/// badge, the name, one caption line below, and a chevron.
struct PlanBlockRowLabel: View {
    let title: String
    let caption: String?
    var systemImage: String?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: CapyTheme.space12) {
            if let systemImage {
                CapyIconBadge(systemImage: systemImage)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.capyBody.weight(.semibold))
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                if let caption {
                    Text(caption)
                        .font(.capyCaption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.capyCaption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .capyRowCard()
    }
}

/// Every earlier block of the own profile by year, newest first (issue #577) — the Plan tab's
/// "All ›" next to "Earlier blocks", which there shows only the latest few. Long press deletes.
struct AllEarlierBlocksScreen: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppRouter.self) private var router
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
            LazyVStack(alignment: .leading, spacing: CapyTheme.space8) {
                if years.isEmpty {
                    Text("Finished blocks appear here.")
                        .font(.capyBody)
                        .foregroundStyle(.secondary)
                }
                ForEach(years) { group in
                    Text(verbatim: String(group.year))
                        .capyOverline()
                        .foregroundStyle(.secondary)
                        .padding(.top, CapyTheme.space12)
                    ForEach(group.blocks) { block in
                        EarlierBlockRow(block: block) { blockToDelete = block }
                    }
                }
            }
            .padding(.horizontal, CapyTheme.screenMargin)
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
            Button("Delete block", role: .destructive) { delete(block) }
        } message: { _ in
            Text("""
                All weeks, days and logged sets of this block are deleted. \
                This can't be undone. Your 1RM history is kept.
                """)
        }
    }

    /// Like the Plan tab's delete: cascade, 1RM history kept, a pushed screen of the block popped.
    private func delete(_ block: TrainingBlock) {
        if router.planningPath.contains(.block(block.id)) || router.planningPath.contains(.earlierBlock(block.id)) {
            router.planningPath.removeAll()
        }
        modelContext.delete(block)
        modelContext.saveChanges()
        blockToDelete = nil
    }
}
