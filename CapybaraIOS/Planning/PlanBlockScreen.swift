import SwiftUI
import SwiftData
import CapybaraTraining

/// Wraps the day id for the plan editor's `navigationDestination(item:)`.
struct PlanDayRoute: Identifiable, Hashable {
    let dayID: UUID
    var id: UUID { dayID }
}

/// One block in the planner — the running block or a draft, editable at any time (issue #515):
/// a card per week with day rows under the week's title and menu (issue #1034: cards like Ride ›
/// All rides, each session with the week strip's mark; issue #1068: by date, done ones with a
/// muted title; issue #516: the weeks are created from
/// week 1 and the block's form, not per cycle). Tapping a planned day opens the plan editor;
/// finished or skipped days open their training log like everywhere else (no re-planning of done
/// units). The toolbar menu edits, closes or deletes the block; weeks not rolled out yet (#499)
/// show as a hint on top instead of the former "Finish planning" question.
struct PlanBlockScreen: View {
    let blockID: UUID

    @Environment(\.modelContext) private var modelContext
    @Environment(AppRouter.self) private var router
    @Environment(CalendarSync.self) private var calendarSync
    @Query private var blocks: [TrainingBlock]
    @Query private var profiles: [AthleteProfile]

    @State private var cycleToDelete: TrainingCycle?
    // Issue #465: the ride half of the block.
    @State private var ridePick: RidePickRequest?
    @State private var rideToRemove: TrainingDay?

    /// None while a plan import changes the block below a started session (issue #1114).
    private var block: TrainingBlock? {
        router.blockBeingImported == blockID ? nil : blocks.first { $0.id == blockID }
    }

    var body: some View {
        // Issue #1034: cards on the ground like Ride › All rides, not a system list.
        ScrollView {
            LazyVStack(alignment: .leading, spacing: CapyTheme.sectionGap) {
                if let block {
                    PlanBlockStatusSection(block: block)
                    let marks = BlockDayMark.marks(block: block, hasEnded: hasEnded(block))
                    ForEach(block.sortedCycles) { cycle in
                        cycleSection(cycle, in: block, marks: marks)
                    }
                }
            }
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.top, CapyTheme.space16)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
        .navigationTitle(block.map { $0.name.isEmpty ? String(localized: "Block") : $0.name }
            ?? String(localized: "Block"))
        .navigationBarTitleDisplayMode(.inline)
        .planBlockActions(block: block)
        .blockPlanExportToolbar(blockID: block?.id)
        #if DEBUG
        // Simulator smoke: `-openPlanDay` opens the block's first planned day
        // (falling back to any day when the seed has none left this week).
        .onAppear {
            if CommandLine.arguments.contains("-openPlanDay"),
               !router.planningPath.contains(where: { if case .planDay = $0 { true } else { false } }) {
                let days = block?.allDays ?? []
                if let day = days.first(where: { $0.status == .planned }) ?? days.first {
                    router.planningPath.append(.planDay(PlanDayRoute(dayID: day.id)))
                }
            }
        }
        #endif
        .sheet(item: $ridePick) { request in
            RidePickerSheet(request: request)
        }
    }

    // MARK: - Day rows

    /// Whether the block has ended (closed, or left open when a later one started), which moves
    /// what counts as missed from "before today" to "before its last session" (issue #1034).
    private func hasEnded(_ block: TrainingBlock) -> Bool {
        let profileID = block.profile?.id ?? profiles.ownProfile?.id
        return PlanOverview.runningBlock(in: blocks, profileID: profileID)?.id != block.id
    }

    /// A week: its title with the week menu above one card of its sessions (issue #1034).
    private func cycleSection(
        _ cycle: TrainingCycle, in block: TrainingBlock, marks: [UUID: BlockDayMark]
    ) -> some View {
        VStack(alignment: .leading, spacing: CapyTheme.sectionTitleGap) {
            // Issue #579: a coached athlete's block plans strength only; rides need the own
            // power profile and sensors. Issue #995: rides are added only before the block runs;
            // a running block's extra ride is started from the Ride tab and joins its week by itself.
            CycleHeaderRow(
                cycle: cycle,
                canAddRide: !(block.profile?.isCoachedAthlete ?? false) && RideBlockPlanner.offersAddRide(in: block),
                canDelete: BlockPlanner.offersDeleteWeek(cycle, in: block),
                onAddRide: { ridePick = .add(cycleID: cycle.id) },
                onDelete: { cycleToDelete = cycle }
            )
            // Issue #1098: asked at the week's menu, not over the whole page.
            .rowConfirmation(Text("Delete week “\(cycle.name)”?"), pending: $cycleToDelete, for: cycle) {
                Button("Delete week", role: .destructive) {
                    CapyHaptics.play(.deleteConfirmed)
                    delete(cycle)
                }
            } message: {
                Text("Its days and exercises go for good.")
            }
            let days = cycle.daysByDate
            if !days.isEmpty {
                CapyRowGroup {
                    ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                        if index > 0 { CapyRowDivider(afterMark: true) }
                        let mark = marks[day.id] ?? .planned
                        if day.isCycling {
                            rideRow(day, mark: mark)
                        } else {
                            dayRow(day, mark: mark)
                        }
                    }
                }
            }
        }
    }

    private func open(_ day: TrainingDay) {
        if day.status == .planned {
            router.planningPath.append(.planDay(PlanDayRoute(dayID: day.id)))
        } else {
            router.openWorkout(dayID: day.id)
        }
    }

    /// A ride; one still editable is taken out of the week from its long-press menu (issue #1034:
    /// no list, so no swipe).
    private func rideRow(_ day: TrainingDay, mark: BlockDayMark) -> some View {
        RidePlanRow(
            day: day,
            profile: day.ownerPowerProfile,
            mark: mark,
            onOpen: { open(day) },
            onSwap: { ridePick = .swap(dayID: day.id) },
            onRemove: { rideToRemove = day }
        )
        .capyGroupRow()
        .capyRowMenu(isEnabled: RideBlockPlanner.isEditable(day)) {
            if day.rideTemplate != nil {
                Button {
                    ridePick = .swap(dayID: day.id)
                } label: {
                    Label("Swap ride", systemImage: "arrow.left.arrow.right")
                }
            }
            Button(role: .destructive) {
                rideToRemove = day
            } label: {
                Label("Remove ride", systemImage: "trash")
            }
        }
        // Issue #1098: asked at the ride's row.
        .rowConfirmation(Text("Remove “\(day.rideName)”?"), pending: $rideToRemove, for: day) {
            Button("Remove ride", role: .destructive) {
                CapyHaptics.play(.deleteConfirmed)
                RideBlockPlanner.removeRide(day, context: modelContext)
                    .forEach { calendarSync.removeEvent(identifier: $0) }
                rideToRemove = nil
            }
        } message: {
            Text("It's taken out of this week.")
        }
    }

    /// A strength day: the week strip's mark (issue #1034) and the weekday with its main lifts
    /// (issue #903); the date only for VoiceOver (issue #1005). Rides carry the bicycle, so a
    /// strength day needs no "Strength" label of its own (issue #707).
    private func dayRow(_ day: TrainingDay, mark: BlockDayMark) -> some View {
        Button {
            open(day)
        } label: {
            HStack(spacing: CapyTheme.space12) {
                CapySessionRowMark(isCycling: false, mark: mark)
                // Issue #1005: the title alone, like the ride rows; VoiceOver reads the date.
                // Issue #1068: a done day's title steps back, so the open ones stand out.
                Text(verbatim: day.strengthRowTitle)
                    .font(.capyRowTitle)
                    .foregroundStyle(mark == .done ? CapyTheme.muted : CapyTheme.ink)
                    .capySingleLine()
                    .frame(maxWidth: .infinity, alignment: .leading)
                CapyRowChevron()
            }
            .capyGroupRow()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: day.strengthRowTitle))
            .accessibilityValue(Text(verbatim: "\(CapySessionRowMark.spoken(mark)), \(Self.dateLine(day))"))
        }
        .buttonStyle(.capyPress)
    }

    /// The date, and the planned start time while the day is still planned (issue #942).
    private static func dateLine(_ day: TrainingDay) -> String {
        let date = day.date.formatted(date: .abbreviated, time: .omitted)
        return day.startTimeLabel.map { "\(date) · \($0)" } ?? date
    }

    // MARK: - Actions

    private func delete(_ cycle: TrainingCycle) {
        guard let block else { return }
        let events = BlockPlanner.deleteCycle(cycle, from: block, context: modelContext)
        events.forEach { calendarSync.removeEvent(identifier: $0) }
        cycleToDelete = nil
    }
}
