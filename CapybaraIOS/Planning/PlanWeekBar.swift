import SwiftUI
import SwiftData
import CapybaraTraining

/// The week bar on top of the Plan tab (issue #517): this week and the next ones, Monday to
/// Sunday, with every strength and ride session of the running block and the drafts side by side.
/// Swipe for further weeks; page dots below say so (issue #968). Drag a session onto another day
/// of its week to move it, or use its menu ("Move to Wednesday", "Swap ride" or "Delete", issue
/// #569); the rule is `WeekPlan`'s. A tap opens the session, a ride as much as a strength day
/// (its page skips or swaps it). A day with strength and a hard ride gets a caution mark and a
/// line below.
/// Every week's card is as tall as the fullest day of all weeks needs (issue #940).
/// The calendar button of a week adds its sessions to the calendar (issue #519). "Plan this week
/// with Claude" sits in the Plan tab's Claude group below (issue #947).
struct PlanWeekBar: View {
    /// The days of the running block and the scheduled ones.
    let days: [TrainingDay]
    /// Stays open when a move starts a scheduled block.
    let running: TrainingBlock?
    let now: Date

    @Environment(\.modelContext) private var modelContext
    @Environment(AppRouter.self) private var router
    @State private var ridePick: RidePickRequest?
    @State private var dropTarget: Date?
    /// Issue #958: the session lifted for a drag, so a hover can tell a day it may go to.
    @State private var draggedID: UUID?
    @State private var calendarWeek: WeekRequest?
    /// Issue #968: the start of the week the pager shows, for the page dots.
    @State private var shownWeek: Date?
    /// Issue #569: the session whose "Delete" was chosen from its menu.
    @State private var dayToDelete: TrainingDay?
    /// A move that would start the session's block, until confirmed (review 21).
    @State private var blockStartMove: BlockStartMove?
    @AppStorage(ActiveWorkoutState.storageKey) private var workoutStateRaw = ""
    @AppStorage(ActiveRideState.storageKey) private var rideStateRaw = ""
    @Environment(CalendarSync.self) private var calendarSync

    private var candidates: [WeekPlan.Candidate] {
        days.map(WeekPlan.candidate(for:))
    }

    /// This week and the next, and on up to the last week that holds a session (at most eight).
    private var weekCount: Int {
        let start = WeekPlan.weekStart(of: now)
        guard let last = days.map(\.date).max(), last > start else { return 2 }
        // Review CR22: in calendar days, so a clock change in between costs no week.
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: last)).day ?? 0
        let weeks = days / 7 + 1
        return min(max(weeks, 2), 8)
    }

    var body: some View {
        let weeks = WeekPlan.weeks(of: candidates, today: now, count: weekCount)
        let rows = Rows(weeks)
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            ScrollView(.horizontal, showsIndicators: false) {
                // Issue #940: a plain HStack, so the pager is as tall as its tallest week; a lazy
                // one took its height from the first weeks and cut a fuller later week off.
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(weeks.enumerated()), id: \.element.start) { index, week in
                        weekPage(week, index: index, rows: rows)
                            .containerRelativeFrame(.horizontal)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $shownWeek)
            // Issue #580: each page keeps 4 pt sideways so two weeks don't touch while swiping;
            // the pager reaches 4 pt past the tab's margin so the cards line up with the others.
            .padding(.horizontal, -CapyTheme.space4)
            pageDots(count: weeks.count, current: weeks.firstIndex { $0.start == shownWeek } ?? 0)
        }
        .sheet(item: $ridePick) { request in
            RidePickerSheet(request: request)
        }
        .sheet(item: $calendarWeek) { request in
            WeekCalendarSheet(
                days: days.filter { WeekPlan.weekStart(of: $0.date) == request.start }, now: now
            )
            .environment(calendarSync)
        }
    }

    // MARK: - Week

    private func weekPage(_ week: WeekPlan.Week, index: Int, rows: Rows) -> some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            HStack(spacing: CapyTheme.space8) {
                // The 18 pt section title, like "This week" on Today.
                Text(title(of: week, index: index))
                    .capySectionTitle()
                    .foregroundStyle(CapyTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                // Issue #519: the week's planned sessions into the calendar. Issue #1099: flush
                // with the card's edge like the plus of "Blocks" below, and its 44 pt target
                // reaches over the title's line instead of pushing the card down (`CapyAddButton`).
                Button {
                    calendarWeek = WeekRequest(start: week.start)
                } label: {
                    Image(systemName: "calendar.badge.plus")
                        .font(.capyRowTitle.weight(.semibold))
                        .foregroundStyle(CapyTheme.accentText)
                        .frame(minWidth: CapyTheme.minTarget, minHeight: CapyTheme.minTarget, alignment: .trailing)
                        .contentShape(Rectangle())
                        .padding(.vertical, -CapyTheme.space12)
                }
                .buttonStyle(.capyPress)
                .accessibilityLabel(Text("Add week to calendar"))
            }
            CapyCard(padding: CapyTheme.space8) {
                HStack(alignment: .top, spacing: 2) {
                    ForEach(week.days, id: \.date) { day in
                        dayColumn(day, rows: rows)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            let flagged = week.days.filter(\.hasStrengthAndHardRide)
            if !flagged.isEmpty {
                let names = flagged.map { weekdayName($0.weekday) }.formatted()
                Label(
                    String(localized: "Strength and a hard ride on \(names)"),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.cautionText)
            }
        }
        .padding(.horizontal, CapyTheme.space4)
    }

    /// Issue #968: one dot per week under the pager, the shown week's in `ink`, the others
    /// `faint`, in place of a line of instructions: the usual sign that the card swipes sideways.
    private func pageDots(count: Int, current: Int) -> some View {
        HStack(spacing: 7) {
            ForEach(0..<count, id: \.self) { index in
                Circle()
                    .fill(index == current ? CapyTheme.ink : CapyTheme.faint)
                    .frame(width: 7, height: 7)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(CapyTheme.Motion.tap, value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Week \(current + 1) of \(count)"))
    }

    private func title(of week: WeekPlan.Week, index: Int) -> String {
        switch index {
        case 0: String(localized: "This week")
        case 1: String(localized: "Next week")
        default: String(localized: "Week of \(week.start.formatted(.dateTime.day().month(.abbreviated)))")
        }
    }

    // MARK: - Day

    private func dayColumn(_ day: WeekPlan.Day, rows: Rows) -> some View {
        VStack(spacing: CapyTheme.space4) {
            // Issue #956: today's date sits in a small dark circle, its weekday letter in `ink`;
            // the same head as Today's strip (issue #1034).
            CapyWeekDayHeader(weekdaySymbol: weekdaySymbol(day.weekday), date: day.date, isToday: day.isToday)
            if day.hasStrengthAndHardRide {
                cautionMark
            } else if rows.caution {
                cautionMark.hidden().accessibilityHidden(true)
            }
            ForEach(day.sessions, id: \.id) { session in
                if let trainingDay = trainingDay(session.id) {
                    askingChip(session, day: trainingDay)
                }
            }
            // Issue #1099: a day without a session shows the faint dot, as on Today's strip.
            if day.sessions.isEmpty {
                CapyWeekStrip.emptyDay
                    .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget)
                    .accessibilityHidden(true)
            }
            // Issue #940: room for the fullest day of all weeks, so every card is as tall.
            ForEach(0..<max(rows.sessions - max(day.sessions.count, 1), 0), id: \.self) { _ in
                chipPlaceholder
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .top)
        .padding(.vertical, CapyTheme.space4)
        .background(
            RoundedRectangle(cornerRadius: CapyTheme.radiusSegment, style: .continuous)
                .fill(dropTarget == day.date ? CapyTheme.tint : Color.clear)
        )
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first.flatMap(UUID.init(uuidString:)) else { return false }
            draggedID = nil
            // Put back on its own day: nothing moved and nothing went wrong.
            if let from = trainingDay(id)?.date, Calendar.current.isDate(from, inSameDayAs: day.date) {
                return false
            }
            let moved = move(id, to: day.date)
            // Issue #958: the drop is felt, an error where the session may not go.
            CapyHaptics.play(moved ? .dragDrop : .dragRejected)
            return moved
        } isTargeted: { targeted in
            if targeted {
                // Issue #958: one click over each day the session may move to.
                if dropTarget != day.date, mayDrop(on: day.date) { CapyHaptics.play(.dragOverDay) }
                dropTarget = day.date
            } else if dropTarget == day.date {
                dropTarget = nil
            }
        }
    }

    private var cautionMark: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .font(.caption2)
            .foregroundStyle(CapyTheme.caution)
            .accessibilityLabel(Text("Strength and a hard ride"))
    }

    /// Takes the room of one session chip and shows nothing.
    private var chipPlaceholder: some View {
        Color.clear
            .frame(width: CapyWeekStrip.markSize, height: CapyWeekStrip.markSize)
            .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget)
            .accessibilityHidden(true)
    }

    private func sessionChip(_ session: WeekPlan.Candidate, day: TrainingDay) -> some View {
        let targets = WeekPlan.targets(for: session, today: now)
        return Button {
            open(day)
        } label: {
            chipLabel(session, day: day)
        }
        .buttonStyle(.capyPress)
        .modifier(DraggableIf(isEnabled: !targets.isEmpty, payload: session.id.uuidString) {
            lifted(session.id)
        })
        .contextMenu {
            ForEach(targets, id: \.self) { target in
                Button {
                    _ = move(session.id, to: target)
                } label: {
                    Label(
                        String(localized: "Move to \(target.formatted(.dateTime.weekday(.wide)))"),
                        systemImage: "calendar"
                    )
                }
            }
            if Self.canSwap(day) {
                Button {
                    ridePick = .swap(dayID: day.id)
                } label: {
                    Label("Swap ride", systemImage: "arrow.left.arrow.right")
                }
            }
            if !targets.isEmpty || Self.canSwap(day) { Divider() }
            // Issue #569: planned, started or done — any session can go, after a confirmation.
            Button(String(localized: "Delete"), systemImage: "trash", role: .destructive) {
                dayToDelete = day
            }
        }
        .accessibilityLabel(Text(accessibilityLabel(session, day: day)))
        .accessibilityActions {
            ForEach(targets, id: \.self) { target in
                Button(String(localized: "Move to \(target.formatted(.dateTime.weekday(.wide)))")) {
                    _ = move(session.id, to: target)
                }
            }
            if Self.canSwap(day) {
                Button(String(localized: "Swap ride")) { ridePick = .swap(dayID: day.id) }
            }
            Button(String(localized: "Delete")) { dayToDelete = day }
        }
    }

    /// The session's mark with what its menu and a drag of it ask (issue #1098): each question opens
    /// at the mark it is about.
    private func askingChip(_ session: WeekPlan.Candidate, day: TrainingDay) -> some View {
        sessionChip(session, day: day)
            .sessionDeleteConfirmation($dayToDelete.only(day))
            .confirmationDialog(
                Text(blockStartTitle(day)),
                isPresented: Binding(
                    get: { blockStartMove?.dayID == day.id },
                    set: { if !$0 { blockStartMove = nil } }
                ),
                titleVisibility: .visible,
                presenting: blockStartMove
            ) { request in
                Button("Move and start block") { confirmBlockStart(request) }
            } message: { request in
                Text(PlanSessionDatePicker.startsBlockMessage(movingTo: request.target, running: running))
            }
    }

    /// A ride not yet begun can be swapped for one from the library.
    private static func canSwap(_ day: TrainingDay) -> Bool {
        RideBlockPlanner.isEditable(day)
    }

    /// Issue #958: the lift is felt.
    private func lifted(_ id: UUID) {
        draggedID = id
        CapyHaptics.play(.dragLift)
    }

    /// Issue #1034: the mark alone, as on Today. A name under it was cut to a few letters in the
    /// seven columns ("Thresh…"); the tap opens the session, and VoiceOver reads its name.
    private func chipLabel(_ session: WeekPlan.Candidate, day: TrainingDay) -> some View {
        CapyWeekMark(
            systemImage: session.isCycling ? "bicycle" : "dumbbell.fill",
            color: session.isCycling ? CapyTheme.ride : CapyTheme.strength,
            state: markState(session)
        )
        .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget)
        .contentShape(Rectangle())
    }

    /// Issue #956: done filled (a full disc since #1068), planned as a ring, skipped with an ✕.
    private func markState(_ session: WeekPlan.Candidate) -> CapyWeekMark.Status {
        switch session.status {
        case .completed: .done
        case .planned: .planned
        case .skipped: .skipped
        }
    }

    private func shortName(_ day: TrainingDay) -> String {
        if day.isCycling {
            return day.rideTitle
        }
        return String(localized: "Strength")
    }

    // MARK: - Actions

    private func trainingDay(_ id: UUID) -> TrainingDay? {
        days.first { $0.id == id }
    }

    /// Planned: the plan editor, or a ride's page (its menu skips or swaps it). Else its log.
    /// A ride under way goes back to its live screen.
    private func open(_ day: TrainingDay) {
        if day.status == .planned, !(day.isCycling && day.startedAt != nil) {
            router.planningPath.append(.planDay(PlanDayRoute(dayID: day.id)))
        } else {
            router.openWorkout(dayID: day.id)
        }
    }

    /// Issue #958: whether the lifted session may move to `date`; a drag the bar didn't lift
    /// counts as allowed, and `move` checks again on the drop.
    private func mayDrop(on date: Date) -> Bool {
        guard let draggedID, let day = trainingDay(draggedID) else { return true }
        return WeekPlan.canMove(WeekPlan.candidate(for: day), to: date, today: now)
    }

    /// Moves the session if `WeekPlan` allows it; checked here again, whatever the gesture. A move
    /// that starts the session's block asks first, like the date in the plan, and is refused while
    /// a session is held (review 21).
    @discardableResult
    private func move(_ id: UUID, to target: Date) -> Bool {
        dropTarget = nil
        guard let day = trainingDay(id) else { return false }
        switch WeekPlan.barMove(day, to: target, sessionDayIDs: sessionDayIDs, today: now) {
        case .refused:
            return false
        case .startsBlock:
            // A drop's animation is still settling; a dialog asked for now would not show.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                blockStartMove = BlockStartMove(dayID: id, target: target)
            }
            return true
        case .moves:
            withAnimation(CapyTheme.Motion.move) {
                WeekPlan.move(day, to: target)
            }
            modelContext.saveChanges()
            return true
        }
    }

    /// "Move and start block": checked again, a session may have started while the dialog was open.
    private func confirmBlockStart(_ request: BlockStartMove) {
        blockStartMove = nil
        guard let day = trainingDay(request.dayID),
              WeekPlan.barMove(day, to: request.target, sessionDayIDs: sessionDayIDs, today: now) == .startsBlock
        else { return }
        withAnimation(CapyTheme.Motion.move) {
            WeekPlan.move(day, to: request.target)
        }
        modelContext.saveChanges()
    }

    private var sessionDayIDs: [UUID?] {
        storedSessionDayIDs(workoutStateRaw: workoutStateRaw, rideStateRaw: rideStateRaw)
    }

    private func blockStartTitle(_ day: TrainingDay) -> String {
        let name = day.cycle?.block?.name ?? ""
        return String(localized: "Start “\(name.isEmpty ? String(localized: "Block") : name)” now?")
    }

    // MARK: - Labels

    private func weekdaySymbol(_ weekday: Int) -> String {
        let symbols = BlockProgress.mondayFirstVeryShortWeekdaySymbols()
        return symbols.indices.contains(weekday) ? symbols[weekday] : ""
    }

    private func weekdayName(_ weekday: Int) -> String {
        let symbols = BlockProgress.mondayFirstWeekdaySymbols()
        return symbols.indices.contains(weekday) ? symbols[weekday] : ""
    }

    private func accessibilityLabel(_ session: WeekPlan.Candidate, day: TrainingDay) -> String {
        let date = session.date.formatted(.dateTime.weekday(.wide).day().month(.wide))
        let state = switch session.status {
        case .completed: String(localized: "done")
        case .skipped: String(localized: "skipped")
        case .planned: String(localized: "planned")
        }
        return "\(date), \(shortName(day)), \(state)"
    }
}

/// What every day column of the shown weeks makes room for (issue #940): as many sessions as the
/// fullest day holds, and the caution mark if any day carries it.
private struct Rows {
    let sessions: Int
    let caution: Bool

    init(_ weeks: [WeekPlan.Week]) {
        let days = weeks.flatMap(\.days)
        sessions = days.map(\.sessions.count).max() ?? 0
        caution = days.contains(where: \.hasStrengthAndHardRide)
    }
}

/// A move in the bar that starts the session's block, waiting for "Move and start block".
private struct BlockStartMove: Identifiable {
    let dayID: UUID
    let target: Date
    var id: UUID { dayID }
}

/// The week "Add week to calendar" was asked for, by its Monday.
private struct WeekRequest: Identifiable {
    let start: Date
    var id: Date { start }
}

/// `.draggable` only for a session that may still move, so a logged one never starts a drag.
private struct DraggableIf: ViewModifier {
    let isEnabled: Bool
    let payload: String
    /// Issue #958: called as the drag begins.
    var onLift: () -> Void = {}

    func body(content: Content) -> some View {
        if isEnabled {
            content.draggable(lift())
        } else {
            content
        }
    }

    /// `draggable` asks for its payload only once a drag begins, so asking is the lift.
    private func lift() -> String {
        onLift()
        return payload
    }
}
