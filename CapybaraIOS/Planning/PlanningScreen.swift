import SwiftUI
import SwiftData
import CapybaraTraining

/// The Plan tab (issue #515), replacing the Planning and History tabs, laid out like the Ride tab
/// (issue #580): the week bar (issue #517), the running block as the gradient card, then
/// "New block" and "Plan from Claude", the scheduled blocks, the drafts, and the earlier blocks.
/// Which block lands where is `PlanOverview`'s call — a draft is still being planned and never
/// starts by itself, a scheduled block waits for its first day (issue #574),
/// exactly one started block runs, and everything closed or superseded is an earlier block.
struct PlanningScreen: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppRouter.self) private var router
    @Query private var blocks: [TrainingBlock]
    @Query private var profiles: [AthleteProfile]
    @Environment(\.scenePhase) private var scenePhase

    @State private var showNewBlock = false
    @State private var blockToEdit: TrainingBlock?
    @State private var blockToDelete: TrainingBlock?
    @State private var scheduleRequest: TrainingBlock?
    @State private var startEarlyRequest: TrainingBlock?
    /// "Today" for the scheduled/started split, refreshed on returning to the foreground so a
    /// scheduled block whose first day has come moves up without a relaunch.
    @State private var now = Date()

    /// How many earlier blocks the tab shows before "All ›" (issue #577), as many as recent rides.
    private static let recentEarlierCount = 3

    private var profile: AthleteProfile? {
        profiles.ownProfile
    }

    private var sections: PlanOverview.Sections {
        PlanOverview.sections(of: PlanOverview.entries(of: blocks, profileID: profile?.id), today: now)
    }

    private func block(_ id: UUID) -> TrainingBlock? {
        blocks.first { $0.id == id }
    }

    var body: some View {
        let overview = sections
        // Issue #580: built like the Ride tab — one scroll view of cards, the same margins, type,
        // radii and section titles (a List clipped the header's first letters at its row corners).
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                CapyTabHeader(title: "Plan", date: now)
                // Issue #517: this week and the next with every session of the running block and
                // the scheduled blocks, movable by dragging. Drafts don't run (#574), so their
                // days stay out.
                let weekDays = ([overview.running].compactMap { $0 } + overview.scheduled)
                    .compactMap(block)
                    .flatMap(\.allDays)
                if !weekDays.isEmpty {
                    PlanWeekBar(days: weekDays, now: now)
                }
                if let running = overview.running.flatMap(block) {
                    runningCard(running)
                }
                actionsSection
                // Issue #662: what Claude noted about the athlete; absent without a notebook.
                CoachNotesRow(profileID: nil)
                let scheduled = overview.scheduled.compactMap(block)
                if !scheduled.isEmpty {
                    blockSection(String(localized: "Scheduled"), blocks: scheduled)
                }
                let drafts = overview.drafts.compactMap(block)
                if !drafts.isEmpty {
                    blockSection(String(localized: "Drafts"), blocks: drafts)
                }
                earlierSection(overview.earlier.compactMap(block))
                // Issue #579: the athletes planned for, below the own plan.
                CoachedAthletesSection()
            }
            .padding(.top, CapyTheme.space12)
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
        .background(alignment: .top) { CapyTheme.backgroundWash.ignoresSafeArea() }
        // Issue #572: no gear (Settings sits on Today) and no "+" ("New block" is an action
        // below); the tab root hides its bar like Today, pushed screens keep theirs.
        .navigationTitle("Plan")
        .toolbarVisibility(.hidden, for: .navigationBar)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { now = Date() }
        }
        // Issue #389: every dynamic push on this tab — `PlanBlockScreen`, the plan-day editor
        // (`PlanDayScreen`, pushed further down via `PlanBlockScreen`), an earlier block, the
        // training session and the statistics — funnels through ONE shared path
        // (`router.planningPath`) so each lands on top of whatever's already pushed.
        .navigationDestination(for: PlanningRoute.self) { route in
            switch route {
            case .block(let id):
                PlanBlockScreen(blockID: id)
            case .earlierBlock(let id):
                EarlierBlockScreen(blockID: id)
            case .allEarlierBlocks:
                AllEarlierBlocksScreen()
            case .claudeExchange:
                ClaudeExchangeScreen()
            case .planDay(let planDay):
                PlanDayDestination(dayID: planDay.dayID)
            case .workout(let workout):
                SessionDestination(dayID: workout.dayID, readOnly: workout.readOnly)
            case .statistics(let id):
                BlockStatisticsScreen(blockID: id)
            case .coachedAthlete(let id):
                CoachedAthleteScreen(athleteID: id)
            case .coachedAthleteOneRepMaxes(let id):
                OneRepMaxSettingsScreen(profileID: id)
            case .coachNotes(let id):
                CoachNotesScreen(profileID: id)
            }
        }
        #if DEBUG
        // Simulator smokes: `-openPlanBlock` / `-openPlanDay` land in the editor of the first
        // draft (else the running block); `-openHistory` in the first earlier block;
        // `-openCoachNotes` on the coach notes (with `-seedCoachNotes` for a sample notebook).
        .onAppear {
            guard router.planningPath.isEmpty else { return }
            if CommandLine.arguments.contains("-openCoachNotes") {
                router.planningPath.append(.coachNotes(nil))
                return
            }
            if CommandLine.arguments.contains("-openPlanBlock") || CommandLine.arguments.contains("-openPlanDay"),
               let id = sections.drafts.first ?? sections.scheduled.first ?? sections.running {
                router.planningPath.append(.block(id))
            } else if CommandLine.arguments.contains("-openHistory"), let id = sections.earlier.first,
                      let target = block(id) {
                router.planningPath.append(
                    BlockLifecycle.isClosed(target.lifecycleCandidate) ? .earlierBlock(id) : .block(id)
                )
            }
        }
        #endif
        .sheet(isPresented: $showNewBlock) {
            BlockFormSheet(block: nil) { created in
                router.planningPath.append(.block(created.id))
            }
        }
        .scheduleBlockDialog(request: $scheduleRequest)
        .startEarlyDialog(request: $startEarlyRequest)
        .sheet(item: $blockToEdit) { block in
            BlockFormSheet(block: block) { _ in }
        }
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

    // MARK: - Sections

    /// The running block as the tab's one gradient card, like "Ride free" on the Ride tab.
    private func runningCard(_ block: TrainingBlock) -> some View {
        Button {
            router.planningPath.append(.block(block.id))
        } label: {
            HStack(spacing: CapyTheme.space12) {
                Image(systemName: "figure.strengthtraining.traditional")
                    .font(.system(size: 22, weight: .semibold))
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(.white.opacity(0.18)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(block.name.isEmpty ? String(localized: "Unnamed block") : block.name)
                        .font(.capyCardTitle)
                    Text(block.progressCaption)
                        .font(.capyCaption)
                        .opacity(0.85)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.capyCaption.weight(.semibold))
            }
            .foregroundStyle(.white)
            .padding(CapyTheme.cardPadding)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(CapyTheme.gradient))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                blockToEdit = block
            } label: {
                Label("Edit block…", systemImage: "pencil")
            }
            BlockScheduleMenuButtons(
                block: block, onSchedule: { scheduleRequest = block }, onStartEarly: { startEarlyRequest = block }
            )
        }
    }

    private var actionsSection: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            actionRow(String(localized: "New block"), systemImage: "plus") { showNewBlock = true }
            actionRow(String(localized: "Plan from Claude"), systemImage: "sparkles") {
                router.planningPath.append(.claudeExchange)
            }
        }
    }

    /// Scheduled blocks or drafts: neither runs yet, both open in the editor.
    private func blockSection(_ title: String, blocks: [TrainingBlock]) -> some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            CapySectionHeader(title: title)
            ForEach(blocks) { block in
                upcomingRow(block)
            }
        }
    }

    /// Issue #577/#580: only the latest few, like "Recent rides", with "All ›" always in the title.
    private func earlierSection(_ earlier: [TrainingBlock]) -> some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            CapySectionHeader(title: String(localized: "Earlier blocks"), link: String(localized: "All")) {
                router.planningPath.append(.allEarlierBlocks)
            }
            if earlier.isEmpty {
                Text("Finished blocks appear here.")
                    .font(.capyBody)
                    .foregroundStyle(.secondary)
            }
            ForEach(earlier.prefix(Self.recentEarlierCount)) { block in
                EarlierBlockRow(block: block) { blockToDelete = block }
            }
        }
    }

    // MARK: - Rows

    private func upcomingRow(_ block: TrainingBlock) -> some View {
        Button {
            router.planningPath.append(.block(block.id))
        } label: {
            PlanBlockRowLabel(
                title: block.name.isEmpty ? String(localized: "Unnamed block") : block.name,
                caption: upcomingCaption(block)
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                blockToEdit = block
            } label: {
                Label("Edit block…", systemImage: "pencil")
            }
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

    private func actionRow(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PlanBlockRowLabel(title: title, caption: nil, systemImage: systemImage)
        }
        .buttonStyle(.plain)
    }

    private func upcomingCaption(_ block: TrainingBlock) -> String {
        let first = block.lifecycleCandidate.firstDay.formatted(date: .abbreviated, time: .omitted)
        // Issue #574: a draft doesn't start by itself, so its date is only the planned one.
        guard block.isPlanningFinished else { return String(localized: "Not scheduled yet · from \(first)") }
        return String(localized: "Starts \(first)")
    }

    // MARK: - Actions

    /// Deletes a block with its cycles, days and logged sets (cascade). The athlete's 1RM
    /// snapshots are untouched (`StrengthSnapshot` has no block relation). A stopwatch pointing at
    /// one of the block's days self-heals via `StaleWorkoutSession` (#254).
    private func delete(_ block: TrainingBlock) {
        if router.planningPath.contains(.block(block.id)) || router.planningPath.contains(.earlierBlock(block.id)) {
            router.planningPath.removeAll()
        }
        modelContext.delete(block)
        modelContext.saveChanges()
        blockToDelete = nil
    }
}
