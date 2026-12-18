import SwiftUI
import SwiftData
import CapybaraTraining

/// Wraps the day id for the plan editor's `navigationDestination(item:)`.
struct PlanDayRoute: Identifiable, Hashable {
    let dayID: UUID
    var id: UUID { dayID }
}

/// One block in the planner — the running block or a draft, editable at any time (issue #515):
/// a section per week with day rows, a week menu (delete) and "Add week" below the plan
/// (issue #516: the weeks are created from week 1 and the block's form, not per cycle). Tapping a planned day opens the plan editor;
/// finished or skipped days open their training log like everywhere else (no re-planning of done
/// units). The toolbar menu edits, closes or deletes the block; weeks not rolled out yet (#499)
/// show as a hint on top instead of the former "Finish planning" question.
struct PlanBlockScreen: View {
    let blockID: UUID

    @Environment(\.modelContext) private var modelContext
    @Environment(AppRouter.self) private var router
    @Environment(CalendarSync.self) private var calendarSync
    @Query private var blocks: [TrainingBlock]

    @State private var cycleToDelete: TrainingCycle?
    // Issue #465: the ride half of the block.
    @State private var ridePick: RidePickRequest?
    @State private var rideToRemove: TrainingDay?
    @State private var rideWeekID: UUID?

    private var block: TrainingBlock? { blocks.first { $0.id == blockID } }

    var body: some View {
        ScrollViewReader { proxy in
            List {
                if let block {
                    PlanBlockStatusSection(block: block)
                    if hasRides(block) {
                        Section {
                            RideWeekScaleCard(cycles: block.sortedCycles, selectedID: $rideWeekID) { cycle, percent in
                                RideBlockPlanner.setScale(percent, on: cycle, context: modelContext)
                            }
                            .capyListRow()
                        }
                    }
                    ForEach(block.sortedCycles) { cycle in
                        cycleSection(cycle, in: block)
                    }
                    Section {
                        weekButtons(block)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                }
            }
            .textCase(nil)
            .onChange(of: rideWeekID) { _, id in
                guard let id else { return }
                withAnimation { proxy.scrollTo(id, anchor: .top) }
            }
        }
        .capyListBackground()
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
        .confirmationDialog(
            "Remove “\(rideToRemove?.rideName ?? "")”?",
            isPresented: Binding(get: { rideToRemove != nil }, set: { if !$0 { rideToRemove = nil } }),
            titleVisibility: .visible,
            presenting: rideToRemove
        ) { day in
            Button("Remove ride", role: .destructive) {
                CapyHaptics.play(.deleteConfirmed)
                RideBlockPlanner.removeRide(day, context: modelContext)
                rideToRemove = nil
            }
        } message: { _ in
            Text("The ride is taken out of this week.")
        }
        .confirmationDialog(
            "Delete week “\(cycleToDelete?.name ?? "")”?",
            isPresented: Binding(get: { cycleToDelete != nil }, set: { if !$0 { cycleToDelete = nil } }),
            titleVisibility: .visible,
            presenting: cycleToDelete
        ) { cycle in
            Button("Delete week", role: .destructive) {
                CapyHaptics.play(.deleteConfirmed)
                delete(cycle)
            }
        } message: { _ in
            Text("All days and exercises of this week are deleted, including logged sets.")
        }
    }

    // MARK: - Day rows

    private func hasRides(_ block: TrainingBlock) -> Bool {
        block.allDays.contains(where: \.isCycling)
    }

    private func cycleSection(_ cycle: TrainingCycle, in block: TrainingBlock) -> some View {
        Section {
            CycleHeaderRow(
                cycle: cycle,
                canDelete: BlockPlanner.canDeleteCycle(cycle, in: block),
                onDelete: { cycleToDelete = cycle }
            )
            .capyListRow()
            .id(cycle.id)
            ForEach(cycle.sortedDays) { day in
                Group {
                    if day.isCycling {
                        rideRow(day)
                    } else {
                        dayRow(day)
                    }
                }
                .capyListRow()
            }
            // Issue #579: a coached athlete's block plans strength only; rides need the own
            // power profile and sensors.
            if !(block.profile?.isCoachedAthlete ?? false) {
                AddRideButton { ridePick = .add(cycleID: cycle.id) }
                    .capyListRow()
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

    private func rideRow(_ day: TrainingDay) -> some View {
        RidePlanRow(
            day: day,
            profile: day.ownerPowerProfile,
            onOpen: { open(day) },
            onSwap: { ridePick = .swap(dayID: day.id) }
        )
        .swipeActions(edge: .trailing) {
            if RideBlockPlanner.isEditable(day) {
                Button("Remove", systemImage: "trash", role: .destructive) { rideToRemove = day }
            }
        }
    }

    /// A strength day: status, weekday with its main lifts (issue #903), and date. Rides carry the
    /// bicycle, so a strength day needs no "Strength" label of its own (issue #707).
    private func dayRow(_ day: TrainingDay) -> some View {
        Button {
            open(day)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: day.status.symbolName)
                    .foregroundStyle(day.status == .completed ? CapyTheme.strength : CapyTheme.muted)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: Self.strengthTitle(day))
                        .font(.capyRowTitle)
                        .foregroundStyle(CapyTheme.ink)
                        .capySingleLine()
                    Text(verbatim: Self.dateLine(day))
                        .font(.capyRowSubtitle)
                        .foregroundStyle(CapyTheme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        // Plain, or the borderless list style tints the whole label —
        // hierarchical .primary/.secondary then resolve INSIDE the tint.
        .buttonStyle(.plain)
    }

    /// The date, and the planned start time while the day is still planned (issue #942).
    private static func dateLine(_ day: TrainingDay) -> String {
        let date = day.date.formatted(date: .abbreviated, time: .omitted)
        return day.startTimeLabel.map { "\(date) · \($0)" } ?? date
    }

    /// "Fri · Squat · Bench Press" like a ride's "Fri · Threshold 3 × 8"; the weekday alone
    /// for a day without exercises.
    private static func strengthTitle(_ day: TrainingDay) -> String {
        let weekday = day.date.formatted(.dateTime.weekday(.abbreviated))
        let summary = day.strengthSummary
        return summary.isEmpty ? weekday : "\(weekday) · \(summary)"
    }

    /// "Copy rides" (the selected week's rides into the next one) and "Add week".
    private func weekButtons(_ block: TrainingBlock) -> some View {
        VStack(spacing: CapyTheme.space12) {
            if hasRides(block), let source = copySource(block), let target = nextCycle(after: source, in: block) {
                Button {
                    RideBlockPlanner.copyRides(from: source, to: target, context: modelContext)
                } label: {
                    Label("Copy rides to \(target.name)", systemImage: "doc.on.doc")
                        .font(.capyLabel.weight(.semibold))
                        .foregroundStyle(CapyTheme.accentText)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            newIterationRow(block)
        }
    }

    private func copySource(_ block: TrainingBlock) -> TrainingCycle? {
        block.sortedCycles.first { $0.id == rideWeekID } ?? block.sortedCycles.first
    }

    private func nextCycle(after cycle: TrainingCycle, in block: TrainingBlock) -> TrainingCycle? {
        let cycles = block.sortedCycles
        guard let index = cycles.firstIndex(where: { $0.id == cycle.id }), index + 1 < cycles.count else { return nil }
        return cycles[index + 1]
    }

    /// Issue #516: one more week, one progression step on from the last ordinary week.
    private func newIterationRow(_ block: TrainingBlock) -> some View {
        CapyDashedButton(title: "Add week", systemImage: "plus.square.on.square") {
            BlockPlanner.addCycle(to: block, context: modelContext)
        }
    }

    // MARK: - Actions

    private func delete(_ cycle: TrainingCycle) {
        guard let block else { return }
        let events = BlockPlanner.deleteCycle(cycle, from: block, context: modelContext)
        events.forEach { calendarSync.removeEvent(identifier: $0) }
        cycleToDelete = nil
    }
}
