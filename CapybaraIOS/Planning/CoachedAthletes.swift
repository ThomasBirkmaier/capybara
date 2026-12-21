import SwiftUI
import SwiftData
import CapybaraTraining

/// Issue #579: "Coached athletes" at the bottom of the Plan tab — one row per athlete the user
/// plans for, with what their plan is doing, in one card (issue #947), "Add athlete" the plus in
/// the section title (issue #968). Their blocks, 1RMs and exercises
/// are their own profile's; nothing here reaches Today, Training, Ride or the calendar. Progress
/// shows them only once picked in its header (issue #714).
struct CoachedAthletesSection: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppRouter.self) private var router
    @Environment(CalendarSync.self) private var calendarSync
    @Query private var profiles: [AthleteProfile]
    @Query private var blocks: [TrainingBlock]

    @State private var showAdd = false
    @State private var failure: Failure?

    private struct Failure {
        let title: String
        let message: String
    }

    /// The athletes listed: all coached athletes but one whose delete is under way.
    private var athletes: [AthleteProfile] {
        profiles.coachedAthletes.filter { $0.id != router.deletingAthleteID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.sectionTitleGap) {
            CapySectionHeader(
                title: String(localized: "Coached athletes"),
                addLabel: String(localized: "Add athlete"),
                onAdd: { showAdd = true }
            )
            // Issue #947/#957: the athletes in one card like the blocks.
            if athletes.isEmpty {
                CapyEmptyState.row("Athletes you plan for appear here.", systemImage: "person", framed: true)
            } else {
                CapyRowGroup {
                    ForEach(Array(athletes.enumerated()), id: \.element.id) { index, athlete in
                        if index > 0 {
                            CapyRowDivider(afterBadge: true)
                        }
                        Button {
                            router.planningPath.append(.coachedAthlete(athlete.id))
                        } label: {
                            PlanBlockRowLabel(
                                title: athlete.name,
                                caption: CoachedAthleteCaption.text(for: athlete, blocks: blocks),
                                systemImage: "person",
                                card: false
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .sheet(isPresented: $showAdd) {
            AthleteNameSheet(title: String(localized: "New athlete"), initialName: "") { name in
                add(name)
            }
        }
        .alert(
            failure?.title ?? "",
            isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } }),
            presenting: failure
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { failure in
            Text(failure.message)
        }
        .task(id: router.deletingAthleteID) { await deletePendingAthlete() }
    }

    private func add(_ name: String) {
        do {
            let id = try AthleteRoster.addCoachedAthlete(named: name, container: modelContext.container)
            router.planningPath.append(.coachedAthlete(id))
        } catch {
            failure = Failure(
                title: String(localized: "The athlete couldn't be added."), message: error.localizedDescription
            )
        }
    }

    /// Deletes the athlete `CoachedAthleteScreen` asked to delete, a moment after their screens
    /// popped, so no view reads them any more. Their row is hidden from the request on; if the
    /// delete fails it comes back with the reason.
    private func deletePendingAthlete() async {
        guard let id = router.deletingAthleteID else { return }
        try? await Task.sleep(for: .milliseconds(600))
        guard !Task.isCancelled else { return }
        do {
            let events = try AthleteRoster.deleteCoachedAthlete(id, container: modelContext.container)
            events.forEach { calendarSync.removeEvent(identifier: $0) }
        } catch {
            failure = Failure(
                title: String(localized: "The athlete couldn't be deleted."), message: error.localizedDescription
            )
        }
        router.deletingAthleteID = nil
    }
}

/// What a coached athlete's row says about their plan: the running block's progress, the next
/// scheduled block, a draft, or that there is no block yet.
enum CoachedAthleteCaption {
    @MainActor
    static func text(for athlete: AthleteProfile, blocks: [TrainingBlock], today: Date = Date()) -> String {
        let sections = PlanOverview.sections(of: PlanOverview.entries(of: blocks, profileID: athlete.id), today: today)
        let block = { (id: UUID) in blocks.first { $0.id == id } }
        if let running = sections.running.flatMap(block) {
            return running.name.isEmpty ? running.progressCaption : "\(running.name) · \(running.progressCaption)"
        }
        if let scheduled = sections.scheduled.first.flatMap(block) {
            let first = scheduled.lifecycleCandidate.firstDay.formatted(date: .abbreviated, time: .omitted)
            return String(localized: "Next block starts \(first)")
        }
        if !sections.drafts.isEmpty {
            return String(localized: "Block in planning")
        }
        return String(localized: "No block yet")
    }
}

/// A name for a coached athlete, new or renamed. Save stays disabled while the name is empty.
struct AthleteNameSheet: View {
    let title: String
    let initialName: String
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var loaded = false
    @FocusState private var focused: Bool

    private var canSave: Bool { AthleteRoster.cleanedName(name) != nil }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                    .textContentType(.name)
                    .submitLabel(.done)
                    .focused($focused)
                    .onSubmit(save)
            }
            .textCase(nil)
            .capyListBackground()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(!canSave)
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                name = initialName
                focused = true
            }
        }
        .presentationDetents([.medium])
    }

    private func save() {
        guard canSave else { return }
        onSave(name)
        dismiss()
    }
}

/// One coached athlete (issue #579): their 1-rep maxes and blocks, "New block" for them, and the
/// menu to rename or delete them. A block opens in the same editor as the own blocks, where
/// "Share as PDF" prints it with this athlete's 1RMs.
struct CoachedAthleteScreen: View {
    let athleteID: UUID

    @Environment(\.modelContext) private var modelContext
    @Environment(AppRouter.self) private var router
    @Environment(CalendarSync.self) private var calendarSync
    @Environment(ClaudeExchangeController.self) private var exchange
    @Query private var profiles: [AthleteProfile]
    @Query private var blocks: [TrainingBlock]
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var allClusters: [ExerciseCategory]
    @Query private var allPhysiology: [StrengthSnapshot]
    var prefs = WeightUnitPreference()

    @State private var showNewBlock = false
    @State private var showRename = false
    @State private var showDelete = false
    @State private var blockToDelete: TrainingBlock?
    @State private var scheduleRequest: TrainingBlock?
    @State private var startEarlyRequest: TrainingBlock?
    @State private var errorMessage: String?
    @State private var now = Date()
    /// Issue #579: this athlete's context file for Claude, handed to the share sheet.
    @State private var sharedFile: ExportedPDF?

    private var athlete: AthleteProfile? {
        profiles.first { $0.id == athleteID && $0.isCoachedAthlete }
    }

    private var sections: PlanOverview.Sections {
        PlanOverview.sections(of: PlanOverview.entries(of: blocks, profileID: athleteID), today: now)
    }

    private func block(_ id: UUID) -> TrainingBlock? {
        blocks.first { $0.id == id }
    }

    private var mainLifts: [Exercise] {
        ExerciseLibrary.exercises(for: athlete, allMetrics: allMetrics, allClusters: allClusters)
            .filter { $0.kind == .mainLift }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var currentSnapshot: StrengthSnapshot? {
        PhysiologyResolver.snapshot(for: now, in: allPhysiology.filter { $0.profile?.id == athleteID })
    }

    var body: some View {
        withDialogs(page)
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.sectionGap) {
                if athlete != nil {
                    // Issue #662: what Claude noted about this athlete; absent without a notebook.
                    CoachNotesRow(profileID: athleteID)
                    oneRepMaxSection
                    blocksSection
                    sheetColorSection
                }
            }
            .padding(.top, CapyTheme.space12)
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
        .navigationTitle(athlete?.name ?? String(localized: "Athlete"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { actionsMenu }
    }

    private var actionsMenu: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button {
                    showRename = true
                } label: {
                    Label("Rename…", systemImage: "pencil")
                }
                Button {
                    shareForClaude()
                } label: {
                    Label("Share for Claude…", systemImage: "square.and.arrow.up")
                }
                .disabled(!exchange.isEnabled)
                Button(role: .destructive) {
                    showDelete = true
                } label: {
                    Label("Delete athlete", systemImage: "trash")
                }
            } label: {
                Label("Athlete actions", systemImage: "ellipsis.circle")
            }
            .disabled(athlete == nil)
        }
    }

    /// The sheets and confirmations, kept out of `body` so it stays readable.
    private func withDialogs(_ content: some View) -> some View {
        content
            .sheet(isPresented: $showNewBlock) {
                BlockFormSheet(block: nil, profileID: athleteID) { created in
                    router.planningPath.append(.block(created.id))
                }
            }
            .sheet(isPresented: $showRename) {
                AthleteNameSheet(
                    title: String(localized: "Rename athlete"), initialName: athlete?.name ?? ""
                ) { name in
                    rename(to: name)
                }
            }
            .sheet(item: $sharedFile) { file in
                ShareSheet(activityItems: [file.url])
            }
            .scheduleBlockDialog(request: $scheduleRequest).startEarlyDialog(request: $startEarlyRequest)
            .confirmationDialog(
                "Delete “\(athlete?.name ?? "")”?",
                isPresented: $showDelete,
                titleVisibility: .visible
            ) {
                Button("Delete athlete", role: .destructive) { deleteAthlete() }
            } message: {
                Text("""
                    Their blocks, 1RMs and exercises are deleted. This can't be undone. \
                    Your own training is not affected.
                    """)
            }
            .confirmationDialog(
                "Delete “\(blockToDelete?.name ?? "")”?",
                isPresented: Binding(get: { blockToDelete != nil }, set: { if !$0 { blockToDelete = nil } }),
                titleVisibility: .visible,
                presenting: blockToDelete
            ) { block in
                Button("Delete block", role: .destructive) { delete(block) }
            } message: { _ in
                Text("""
                    All weeks and days of this block are deleted. This can't be undone. \
                    The 1RM history is kept.
                    """)
            }
            .alert(
                "That didn't work.",
                isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
    }

    // MARK: - Sections

    private var oneRepMaxSection: some View {
        VStack(alignment: .leading, spacing: CapyTheme.sectionTitleGap) {
            // Issue #1016: their progress in the Progress tab, with them picked there; the link
            // carries the arrow of a tab switch (issue #1020).
            CapySectionHeader(
                title: String(localized: "1-rep maxes"), link: String(localized: "Progress"),
                tabHint: String(localized: "Shows this athlete in Progress")
            ) {
                router.openProgress(ofAthlete: athleteID)
            }
            if mainLifts.isEmpty {
                CapyEmptyState.row("No main lifts yet.", systemImage: "scalemass", framed: true)
            } else {
                CapyRowGroup {
                    ForEach(Array(mainLifts.enumerated()), id: \.element.id) { index, lift in
                        if index > 0 {
                            CapyRowDivider()
                        }
                        oneRepMaxRow(lift)
                    }
                }
            }
        }
    }

    /// One main lift's effective 1RM, as a row of the 1-rep max card (issue #957). It opens the
    /// lift's page, where its 1RM entries are added and corrected (issue #1016).
    private func oneRepMaxRow(_ lift: Exercise) -> some View {
        Button {
            router.planningPath.append(.coachedAthleteLift(lift.id))
        } label: {
            HStack {
                Text(lift.name)
                    .font(.capyRowTitle)
                    .foregroundStyle(CapyTheme.ink)
                Spacer()
                if let value = OneRepMax.effective(for: lift, allMetrics: allMetrics, snapshot: currentSnapshot) {
                    ValueUnitText(
                        IOSFormat.weight(value, unit: prefs.unit), unit: prefs.unit.unitLabel, size: .rowValue
                    )
                } else {
                    Text("Not set")
                        .font(.capyRowValue)
                        .foregroundStyle(CapyTheme.muted)
                }
                CapyRowChevron()
            }
            .capyGroupRow()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    /// One open block of the athlete with its caption, a row of the blocks card.
    private struct OpenBlockEntry: Identifiable {
        let block: TrainingBlock
        let caption: String
        var id: UUID { block.id }
    }

    private var blocksSection: some View {
        let overview = sections
        // Each open block with its caption: the running one, then scheduled, then drafts.
        var open: [OpenBlockEntry] = []
        if let running = overview.running.flatMap(block) {
            open.append(OpenBlockEntry(block: running, caption: running.progressCaption))
        }
        for scheduled in overview.scheduled.compactMap(block) {
            let first = scheduled.lifecycleCandidate.firstDay.formatted(date: .abbreviated, time: .omitted)
            open.append(OpenBlockEntry(block: scheduled, caption: String(localized: "Starts \(first)")))
        }
        for draft in overview.drafts.compactMap(block) {
            let first = draft.lifecycleCandidate.firstDay.formatted(date: .abbreviated, time: .omitted)
            open.append(OpenBlockEntry(block: draft, caption: String(localized: "Not scheduled yet · from \(first)")))
        }
        let earlier = overview.earlier.compactMap(block)
        return VStack(alignment: .leading, spacing: CapyTheme.sectionTitleGap) {
            // Issue #957/#968: the open blocks in one card, "New block" the plus in the title as
            // on the Plan tab.
            CapySectionHeader(
                title: String(localized: "Blocks"),
                addLabel: String(localized: "New block"),
                onAdd: { showNewBlock = true }
            )
            if open.isEmpty {
                CapyEmptyState.row("Blocks you plan appear here.", systemImage: "calendar", framed: true)
            } else {
                CapyRowGroup {
                    ForEach(Array(open.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 {
                            CapyRowDivider()
                        }
                        blockRow(entry.block, caption: entry.caption)
                    }
                }
            }
            if !earlier.isEmpty {
                CapySectionHeader(title: String(localized: "Earlier blocks"))
                    .padding(.top, CapyTheme.sectionGap - CapyTheme.sectionTitleGap)
                CapyRowGroup {
                    ForEach(Array(earlier.enumerated()), id: \.element.id) { index, block in
                        if index > 0 {
                            CapyRowDivider()
                        }
                        EarlierBlockRow(block: block, card: false) { blockToDelete = block }
                    }
                }
            }
        }
    }

    /// Issue #751: the accent of this athlete's printed week sheets.
    @ViewBuilder
    private var sheetColorSection: some View {
        if let athlete {
            VStack(alignment: .leading, spacing: CapyTheme.sectionTitleGap) {
                CapySectionHeader(title: String(localized: "Sheet color"))
                ExportAccentPicker(profile: athlete)
                    .capyRowCard()
            }
        }
    }

    private func blockRow(_ block: TrainingBlock, caption: String) -> some View {
        Button {
            router.planningPath.append(.block(block.id))
        } label: {
            PlanBlockRowLabel(
                title: block.name.isEmpty ? String(localized: "Unnamed block") : block.name,
                caption: caption,
                card: false
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            BlockScheduleMenuButtons(
                block: block, onSchedule: { scheduleRequest = block }, onStartEarly: { startEarlyRequest = block }
            )
            Button(role: .destructive) {
                blockToDelete = block
            } label: {
                Label("Delete block", systemImage: "trash")
            }
        }
    }

    // MARK: - Actions

    /// Issue #579: the athlete's context file, as "Share…" in Settings › Claude exchange makes it
    /// for the own profile (e.g. as an attachment in the Claude app).
    private func shareForClaude() {
        if let url = exchange.makeShareFile(profileID: athleteID) {
            sharedFile = ExportedPDF(url: url)
        } else {
            errorMessage = exchange.lastError
        }
    }

    private func rename(to name: String) {
        guard let athlete else { return }
        do {
            try AthleteRoster.rename(athlete, to: name, context: modelContext)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Pops back to the Plan tab and hands the delete to `CoachedAthletesSection`, which hides the
    /// athlete's row at once and deletes them once no pushed screen of theirs is left.
    private func deleteAthlete() {
        CapyHaptics.play(.deleteConfirmed)
        router.deletingAthleteID = athleteID
        router.planningPath.removeAll()
        // Issue #714: the Progress tab goes back to the own profile instead of showing them.
        if router.progressAthleteID == athleteID {
            router.progressPath = []
            router.progressAthleteID = nil
        }
    }

    private func delete(_ block: TrainingBlock) {
        CapyHaptics.play(.deleteConfirmed)
        router.delete(block, context: modelContext, calendarSync: calendarSync)
        blockToDelete = nil
    }
}
