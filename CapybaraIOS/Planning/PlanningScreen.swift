import SwiftUI
import SwiftData
import CapybaraTraining

/// The Plan tab (issue #515), replacing the Planning and History tabs, laid out like the Ride tab
/// (issue #580) and ordered by topic (issue #947): the week bar (issue #517), one group of what
/// Claude does (the week plan, a block plan, the coach notes), one card of the blocks (the running
/// one as the header, then the scheduled blocks and the drafts) with "New block" as its last row
/// (issue #957), the earlier blocks in one card, and the coached athletes.
/// Which block lands where is `PlanOverview`'s call — a draft is still being planned and never
/// starts by itself, a scheduled block waits for its first day (issue #574),
/// exactly one started block runs, and everything closed or superseded is an earlier block.
struct PlanningScreen: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppRouter.self) private var router
    @Environment(CalendarSync.self) private var calendarSync
    @Environment(ClaudeExchangeController.self) private var exchange
    @Environment(CoachNotesStore.self) private var coachNotes
    @Query private var blocks: [TrainingBlock]
    @Query private var profiles: [AthleteProfile]
    @Environment(\.scenePhase) private var scenePhase

    @State private var showNewBlock = false
    @State private var blockToEdit: TrainingBlock?
    @State private var blockToDelete: TrainingBlock?
    @State private var scheduleRequest: TrainingBlock?
    @State private var startEarlyRequest: TrainingBlock?
    @State private var showPlanWithClaude = false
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
        // Issue #517: this week and the next with every session of the running block and the
        // scheduled blocks, movable by dragging. Drafts don't run (#574), so their days stay out.
        let weekDays = ([overview.running].compactMap { $0 } + overview.scheduled)
            .compactMap(block)
            .flatMap(\.allDays)
        ScrollView {
            // Issue #957: the sections 32 pt apart; the week and Claude's group belong together.
            VStack(alignment: .leading, spacing: CapyTheme.sectionGap) {
                VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                    CapyTabHeader(title: "Plan", date: now)
                    if !weekDays.isEmpty {
                        PlanWeekBar(days: weekDays, now: now)
                    }
                    claudeGroup(hasWeek: !weekDays.isEmpty)
                }
                blocksSection(
                    running: overview.running.flatMap(block),
                    upcoming: overview.scheduled.compactMap(block) + overview.drafts.compactMap(block)
                )
                earlierSection(overview.earlier.compactMap(block))
                // Issue #579: the athletes planned for, below the own plan.
                CoachedAthletesSection()
            }
            .padding(.top, CapyTheme.space12)
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
        // Issue #572: no gear (Settings sits on Today) and no "+" in the bar ("New block" is the
        // plus in the Blocks title, issue #968); the tab root hides its bar like Today, pushed
        // screens keep theirs.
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
        .sheet(isPresented: $showPlanWithClaude) {
            PlanWeekWithClaudeSheet()
                .environment(exchange)
                .environment(router)
        }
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

    // MARK: - Sections

    /// Issue #947: everything Claude does for the plan in one group, right below the week it can
    /// plan. "Plan this week" needs the exchange and a week to plan (as the week bar's button did,
    /// issue #518); the coach notes only show with a notebook (issue #662).
    private func claudeGroup(hasWeek: Bool) -> some View {
        let showsWeek = exchange.isEnabled && hasWeek
        let showsNotes = coachNotes.notes(for: nil) != nil
        return CapyRowGroup {
            if showsWeek {
                Button {
                    showPlanWithClaude = true
                } label: {
                    PlanBlockRowLabel(
                        title: String(localized: "Plan this week with Claude"),
                        caption: String(localized: "Moves days, sets notes and times"),
                        systemImage: "calendar",
                        iconTint: CapyTheme.accentText,
                        card: false
                    )
                }
                .buttonStyle(.plain)
                CapyRowDivider(afterBadge: true)
            }
            Button {
                router.planningPath.append(.claudeExchange)
            } label: {
                PlanBlockRowLabel(
                    title: String(localized: "Plan a block with Claude"),
                    caption: String(localized: "Export, import, paste a plan"),
                    systemImage: "sparkles",
                    iconTint: CapyTheme.accentText,
                    card: false
                )
            }
            .buttonStyle(.plain)
            if showsNotes {
                CapyRowDivider(afterBadge: true)
                CoachNotesRow(profileID: nil, card: false)
            }
        }
    }

    /// Issue #947/#957: the running block, the scheduled blocks (next first) and the drafts in one
    /// card; "New block" is the plus in the section title (issue #968).
    private func blocksSection(running: TrainingBlock?, upcoming: [TrainingBlock]) -> some View {
        VStack(alignment: .leading, spacing: CapyTheme.sectionTitleGap) {
            CapySectionHeader(
                title: String(localized: "Blocks"),
                addLabel: String(localized: "New block"),
                onAdd: { showNewBlock = true }
            )
            if running != nil || !upcoming.isEmpty {
                CapyRowGroup {
                    if let running {
                        runningHeader(running)
                    }
                    ForEach(Array(upcoming.enumerated()), id: \.element.id) { index, block in
                        if index > 0 || running != nil {
                            CapyRowDivider()
                        }
                        upcomingRow(block)
                    }
                }
            } else {
                CapyEmptyState.row("Blocks you plan appear here.", systemImage: "calendar", framed: true)
            }
        }
    }

    /// The running block, the header of the blocks card (issue #957): the name in semibold with a
    /// "Running" tag and the progress in words, then the progress as a thin line in the strength
    /// color across the whole card, flat on it (issue #968; the week strip is on Today). The card
    /// clips its corners, so the long-press preview
    /// rounds only the top ones.
    private func runningHeader(_ block: TrainingBlock) -> some View {
        let radius = CapyTheme.radiusCard
        let preview = UnevenRoundedRectangle(
            topLeadingRadius: radius,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: radius,
            style: .continuous
        )
        return Button {
            router.planningPath.append(.block(block.id))
        } label: {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                HStack(alignment: .top, spacing: CapyTheme.space12) {
                    runningSummary(block)
                    Image(systemName: "chevron.right")
                        .font(.capyCaption.weight(.semibold))
                        .foregroundStyle(CapyTheme.faint)
                        .padding(.top, CapyTheme.space4)
                }
                PlanBlockProgressLine(fraction: block.trainedFraction)
            }
            .padding(.horizontal, CapyTheme.cardPadding)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(CapyTheme.surface)
            .contentShape(Rectangle())
            .contentShape(.contextMenuPreview, preview)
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

    /// The running block's name with its "Running" tag and its progress in words.
    private func runningSummary(_ block: TrainingBlock) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                Text(block.name.isEmpty ? String(localized: "Unnamed block") : block.name)
                    .font(.capyRowTitle.weight(.semibold))
                    .foregroundStyle(CapyTheme.ink)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                CapyTag(label: String(localized: "Running"), tint: CapyTheme.accentText)
            }
            Text(block.progressCaption)
                .font(.capyRowSubtitle)
                .foregroundStyle(CapyTheme.muted)
                .multilineTextAlignment(.leading)
        }
    }

    /// Issue #577/#580: only the latest few, like "Recent rides", with "All ›" always in the title,
    /// in one card (issue #957).
    private func earlierSection(_ earlier: [TrainingBlock]) -> some View {
        VStack(alignment: .leading, spacing: CapyTheme.sectionTitleGap) {
            CapySectionHeader(title: String(localized: "Earlier blocks"), link: String(localized: "All")) {
                router.planningPath.append(.allEarlierBlocks)
            }
            if earlier.isEmpty {
                CapyEmptyState.row("Finished blocks appear here.", systemImage: "clock.arrow.circlepath", framed: true)
            } else {
                CapyRowGroup {
                    let recent = Array(earlier.prefix(Self.recentEarlierCount))
                    ForEach(Array(recent.enumerated()), id: \.element.id) { index, block in
                        if index > 0 {
                            CapyRowDivider()
                        }
                        EarlierBlockRow(block: block, card: false) { blockToDelete = block }
                    }
                }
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
                caption: upcomingCaption(block),
                card: false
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

    private func upcomingCaption(_ block: TrainingBlock) -> String {
        let first = block.lifecycleCandidate.firstDay.formatted(date: .abbreviated, time: .omitted)
        // Issue #574: a draft doesn't start by itself, so its date is only the planned one.
        guard block.isPlanningFinished else { return String(localized: "Draft · not scheduled yet · from \(first)") }
        return String(localized: "Scheduled · starts \(first)")
    }

    // MARK: - Actions

    /// Deletes a block with its cycles, days and logged sets (`AppRouter.delete`).
    private func delete(_ block: TrainingBlock) {
        router.delete(block, context: modelContext, calendarSync: calendarSync)
        blockToDelete = nil
    }
}
