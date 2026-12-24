import SwiftUI
import SwiftData
import CapybaraTraining

/// The hints on top of `PlanBlockScreen` (issues #515, #574): "Schedule block" for a draft, and
/// the block's weeks not created yet (#499, #516) — asked here, in the plan, once week 1 is planned.
struct PlanBlockStatusSection: View {
    let block: TrainingBlock

    @Environment(\.modelContext) private var modelContext
    @Environment(CalendarSync.self) private var calendarSync
    @State private var scheduleRequest: TrainingBlock?

    var body: some View {
        // Issue #1034: on the page's ground like the weeks below, no list sections.
        if BlockLifecycle.canSchedule(block.lifecycleCandidate) {
            VStack(alignment: .leading, spacing: CapyTheme.space8) {
                Button {
                    scheduleRequest = block
                } label: {
                    Label("Schedule block", systemImage: "calendar.badge.checkmark")
                        .font(.capyCardTitle)
                        .foregroundStyle(CapyTheme.accentText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .capyRowCard()
                }
                .buttonStyle(.capyPress)
                .scheduleBlockDialog(request: $scheduleRequest)
                Text("""
                    This block is a draft and doesn't start by itself. Once it's planned, schedule it: \
                    it runs from its first day, right away if that day has come.
                    """)
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
            }
        }
        let pending = BlockPlanner.pendingIterationCount(in: block)
        if pending > 0, !BlockPlanner.pendingWeeksHaveTemplate(in: block) {
            // Issue #516: nothing to create the weeks from yet.
            Label(
                pending == 1
                    ? String(localized: "Plan week 1 first. Then the other week is created from it.")
                    : String(localized: "Plan week 1 first. Then the other \(pending) weeks are created from it."),
                systemImage: "calendar.badge.plus"
            )
            .font(.capyRowSubtitle)
            .foregroundStyle(CapyTheme.muted)
        } else if pending > 0 {
            CapyHintBand(
                title: pending == 1
                    ? String(localized: "Create the other week?")
                    : String(localized: "Create the other \(pending) weeks?"),
                message: String(
                    localized: """
                    They are copied from the planned week with the block's progression and deload. \
                    Every week stays editable afterwards.
                    """
                ),
                acceptTitle: String(localized: "Create \(CountText.weeks(pending))"),
                declineTitle: String(localized: "Only the planned weeks"),
                onAccept: {
                    BlockPlanner.expandPendingIterations(in: block, context: modelContext) {
                        calendarSync.removeEvent(identifier: $0)
                    }
                },
                onDecline: { BlockPlanner.dropPendingIterations(in: block, context: modelContext) }
            )
        }
    }
}

/// `PlanBlockScreen`'s block menu (issues #515, #574, #1005): add a week, edit the block's name and schedule, schedule
/// it or take it back to a draft, close it, or delete it. Deleting pops the Plan stack back to the
/// block list; closing leads to the block's review, above its earlier-block page (issue #1019).
private struct PlanBlockActions: ViewModifier {
    let block: TrainingBlock?

    @Environment(\.modelContext) private var modelContext
    @Environment(AppRouter.self) private var router
    @State private var showEdit = false
    @State private var blockToDelete: TrainingBlock?
    @State private var blockToClose: TrainingBlock?
    @State private var scheduleRequest: TrainingBlock?
    @State private var startEarlyRequest: TrainingBlock?

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        if let block { menuItems(block) }
                    } label: {
                        Label("Block actions", systemImage: "ellipsis")
                    }
                    .disabled(block == nil)
                    // Issue #1098: every question of the menu hangs on it.
                    .blockDeleteQuestion(block, pending: $blockToDelete)
                    .scheduleBlockDialog(request: $scheduleRequest).startEarlyDialog(request: $startEarlyRequest)
                    .closeActiveBlockDialog(block: $blockToClose) { closed in
                        router.popPlanning(belowBlock: closed.id)
                        // Issue #521: the block's review right away, as a page above its earlier-block
                        // page (issue #1019).
                        router.openBlockReview(of: closed)
                    }
                }
            }
            .sheet(isPresented: $showEdit) {
                if let block {
                    BlockFormSheet(block: block) { _ in }
                }
            }
    }

    /// The block menu's items: add a week first (issue #1005), then edit, schedule, close, delete.
    @ViewBuilder
    private func menuItems(_ block: TrainingBlock) -> some View {
        // Issue #1005: "Add week" moved here from under the plan.
        Button {
            BlockPlanner.addCycle(to: block, context: modelContext)
        } label: {
            Label("Add week", systemImage: "plus.square.on.square")
        }
        Button {
            showEdit = true
        } label: {
            Label("Edit block…", systemImage: "pencil")
        }
        BlockScheduleMenuButtons(
            block: block,
            onSchedule: { scheduleRequest = block }, onStartEarly: { startEarlyRequest = block }
        )
        CloseBlockMenuButton(block: block) { blockToClose = block }
        Button(role: .destructive) {
            blockToDelete = block
        } label: {
            Label("Delete block", systemImage: "trash")
        }
    }
}

extension View {
    /// Attaches `PlanBlockScreen`'s block menu with its sheet and confirmations.
    func planBlockActions(block: TrainingBlock?) -> some View {
        modifier(PlanBlockActions(block: block))
    }
}

/// "Schedule block" for a draft, or "Back to draft" for a scheduled block still waiting for its
/// first day, nothing of which is trained (issue #574). Shared by the block menu and the Plan tab's
/// rows; `onSchedule` hands the block to `scheduleBlockDialog`. Back to draft is disabled while a
/// workout or ride of the block holds the session slot.
struct BlockScheduleMenuButtons: View {
    let block: TrainingBlock
    let onSchedule: () -> Void
    /// Hands the block to `startEarlyDialog` (issue #784).
    let onStartEarly: () -> Void

    @Environment(\.modelContext) private var modelContext
    @AppStorage(ActiveWorkoutState.storageKey) private var workoutStateRaw = ""
    @AppStorage(ActiveRideState.storageKey) private var rideStateRaw = ""

    var body: some View {
        let candidate = block.lifecycleCandidate
        StartEarlyMenuButton(block: block, action: onStartEarly)
        if BlockLifecycle.canSchedule(candidate) {
            Button(action: onSchedule) {
                Label("Schedule block", systemImage: "calendar.badge.checkmark")
            }
        } else if BlockLifecycle.canReturnToDraft(candidate, hasTrainingRecord: block.hasTrainingRecord) {
            let sessionRunning = block.closeAvailability(
                workoutStateRaw: workoutStateRaw, rideStateRaw: rideStateRaw
            ) == .sessionRunning
            Button {
                block.returnToDraft()
                modelContext.saveChanges()
            } label: {
                Label {
                    Text("Back to draft")
                    if sessionRunning {
                        Text("Finish or discard the running session first.")
                    }
                } icon: {
                    Image(systemName: "pencil.and.list.clipboard")
                }
            }
            .disabled(sessionRunning)
        }
    }
}

/// Schedules the block put into `request` (issue #574). A draft whose first day is still ahead is
/// scheduled at once; one whose first day has come would start right away and take over from the
/// running block, so that is confirmed first, naming the block it replaces.
private struct ScheduleBlockDialog: ViewModifier {
    @Binding var request: TrainingBlock?

    @Environment(\.modelContext) private var modelContext
    @Query private var blocks: [TrainingBlock]
    @Query private var profiles: [AthleteProfile]

    /// The request while it waits for "Start block": no state of its own, so the question
    /// survives wherever it hangs, a toolbar menu included (issue #1098).
    private var confirming: TrainingBlock? {
        request.flatMap { BlockLifecycle.startsWhenScheduled($0.lifecycleCandidate) ? $0 : nil }
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: request?.id) { _, _ in
                // A first day still ahead schedules at once; one that has come waits in `request`.
                guard let block = request, confirming == nil else { return }
                schedule(block)
            }
            .confirmationDialog(
                "Start “\(confirming?.name ?? "")” now?",
                isPresented: Binding(
                    get: { confirming != nil },
                    set: { if !$0 { request = nil } }
                ),
                titleVisibility: .visible,
                presenting: confirming
            ) { block in
                Button("Start block") { schedule(block) }
            } message: { block in
                Text(message(for: block))
            }
    }

    private func message(for block: TrainingBlock) -> String {
        let first = block.lifecycleCandidate.firstDay.formatted(date: .abbreviated, time: .omitted)
        // Issue #579: the running block of this block's athlete, a coached athlete's or the own.
        let running = PlanOverview.runningBlock(in: blocks, profileID: block.profile?.id ?? profiles.ownProfile?.id)
        guard let running, running.id != block.id else {
            return String(localized: "Its first day (\(first)) has come, so it runs right away.")
        }
        let name = running.name.isEmpty ? String(localized: "Unnamed block") : running.name
        return String(localized: """
            Its first day (\(first)) has come, so it runs right away and “\(name)” moves to Earlier blocks.
            """)
    }

    private func schedule(_ block: TrainingBlock) {
        request = nil
        block.schedule()
        modelContext.saveChanges()
    }
}

extension View {
    /// Attaches the scheduling of `request`'s block with its confirmation (issue #574).
    func scheduleBlockDialog(request: Binding<TrainingBlock?>) -> some View {
        modifier(ScheduleBlockDialog(request: request))
    }
}

/// "Start now" for a scheduled block still waiting for its first day (issue #784), in the block
/// menu and the Plan tab's rows. Disabled while any workout or ride holds the session slot.
struct StartEarlyMenuButton: View {
    let block: TrainingBlock
    let action: () -> Void

    @AppStorage(ActiveWorkoutState.storageKey) private var workoutStateRaw = ""
    @AppStorage(ActiveRideState.storageKey) private var rideStateRaw = ""

    var body: some View {
        let availability = block.earlyStartAvailability(
            sessionDayIDs: storedSessionDayIDs(workoutStateRaw: workoutStateRaw, rideStateRaw: rideStateRaw)
        )
        if availability != .notApplicable {
            Button(action: action) {
                Label {
                    Text("Start now")
                    if availability == .sessionRunning {
                        Text("Finish or discard the running session first.")
                    }
                } icon: {
                    Image(systemName: "play.circle")
                }
            }
            .disabled(availability != .allowed)
        }
    }
}

/// The day ids the two stored session slots point at, `nil` for an empty slot.
func storedSessionDayIDs(workoutStateRaw: String, rideStateRaw: String) -> [UUID?] {
    [ActiveWorkoutState.decode(workoutStateRaw)?.dayId, ActiveRideState.decode(rideStateRaw)?.dayId]
}

/// Starts the block put into `request` today (issue #784), after a confirmation that names the
/// session that moves and the running block, which stays open (#788). The rule is checked again on
/// confirm, since a session may have started while the dialog was open.
private struct StartEarlyDialog: ViewModifier {
    @Binding var request: TrainingBlock?

    @Environment(\.modelContext) private var modelContext
    @Query private var blocks: [TrainingBlock]
    @Query private var profiles: [AthleteProfile]
    @AppStorage(ActiveWorkoutState.storageKey) private var workoutStateRaw = ""
    @AppStorage(ActiveRideState.storageKey) private var rideStateRaw = ""

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Start “\(request?.name ?? "")” now?",
            isPresented: Binding(
                get: { request != nil },
                set: { if !$0 { request = nil } }
            ),
            titleVisibility: .visible,
            presenting: request
        ) { block in
            Button("Start now") { start(block) }
        } message: { block in
            Text(message(for: block))
        }
    }

    /// The running block of this block's athlete (issue #579: a coached athlete's or the own).
    private func running(for block: TrainingBlock) -> TrainingBlock? {
        let running = PlanOverview.runningBlock(in: blocks, profileID: block.profile?.id ?? profiles.ownProfile?.id)
        return running?.id == block.id ? nil : running
    }

    private func message(for block: TrainingBlock) -> String {
        let moved: String
        if let first = block.earlyStartSession() {
            let date = first.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
            moved = String(localized: "Its first session (\(date)) moves to today")
        } else {
            moved = String(localized: "Its first session moves to today")
        }
        // One sentence (issue #1098): the moved session, and the running block that stays open.
        guard let running = running(for: block) else { return moved + "." }
        let name = running.name.isEmpty ? String(localized: "Unnamed block") : running.name
        let open = String(localized: "“\(name)” stays open under Earlier blocks.")
        return moved + "; " + open
    }

    private func start(_ block: TrainingBlock) {
        defer { request = nil }
        let started = block.startEarly(
            sessionDayIDs: storedSessionDayIDs(workoutStateRaw: workoutStateRaw, rideStateRaw: rideStateRaw)
        )
        guard started != nil else { return }
        modelContext.saveChanges()
    }
}

extension View {
    /// Attaches "Start now" for `request`'s block with its confirmation (issue #784).
    func startEarlyDialog(request: Binding<TrainingBlock?>) -> some View {
        modifier(StartEarlyDialog(request: request))
    }

    /// "Schedule block" and "Start now" asked at one block's row (issue #1098). Every row shares the
    /// two requests, so each row sees only its own block in them and the question opens at the row
    /// whose menu asked.
    func blockScheduleQuestions(
        for block: TrainingBlock, schedule: Binding<TrainingBlock?>, startEarly: Binding<TrainingBlock?>
    ) -> some View {
        scheduleBlockDialog(request: schedule.only(block)).startEarlyDialog(request: startEarly.only(block))
    }
}
