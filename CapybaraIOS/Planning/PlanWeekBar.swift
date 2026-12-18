import SwiftUI
import SwiftData
import CapybaraTraining

/// The week bar on top of the Plan tab (issue #517): this week and the next ones, Monday to
/// Sunday, with every strength and ride session of the running block and the drafts side by side.
/// Swipe for further weeks; page dots below say so (issue #968). Drag a session onto another day
/// of its week to move it, or use its menu ("Move to Wednesday", or "Delete", issue #569); the rule is `WeekPlan`'s. A tap edits a strength session and
/// swaps a ride. A day with strength and a hard ride gets a caution mark and a line below.
/// Every week's card is as tall as the fullest day of all weeks needs (issue #940).
/// The calendar button of a week adds its sessions to the calendar (issue #519). "Plan this week
/// with Claude" sits in the Plan tab's Claude group below (issue #947).
struct PlanWeekBar: View {
    /// The days of the running block and the drafts.
    let days: [TrainingDay]
    let now: Date

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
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
    @Environment(CalendarSync.self) private var calendarSync

    private var candidates: [WeekPlan.Candidate] {
        days.map(WeekPlan.candidate(for:))
    }

    /// This week and the next, and on up to the last week that holds a session (at most eight).
    private var weekCount: Int {
        let start = WeekPlan.weekStart(of: now)
        guard let last = days.map(\.date).max(), last > start else { return 2 }
        let weeks = Int((last.timeIntervalSince(start) / (7 * 86_400)).rounded(.down)) + 1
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
        .sessionDeleteConfirmation($dayToDelete)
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
                // Issue #519: the week's planned sessions into the calendar.
                Button {
                    calendarWeek = WeekRequest(start: week.start)
                } label: {
                    Image(systemName: "calendar.badge.plus")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(CapyTheme.accentText)
                        .frame(minWidth: CapyTheme.minTarget, minHeight: CapyTheme.minTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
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
        .animation(.easeOut(duration: 0.2), value: current)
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
            // Issue #956: today's date sits in a small dark circle, its weekday letter in `ink`.
            VStack(spacing: 2) {
                Text(verbatim: weekdaySymbol(day.weekday))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(day.isToday ? CapyTheme.ink : CapyTheme.muted)
                Text(verbatim: day.date.formatted(.dateTime.day()))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .capyWeekDayLabel(isToday: day.isToday, diameter: 24)
            }
            .accessibilityHidden(true)
            if day.hasStrengthAndHardRide {
                cautionMark
            } else if rows.caution {
                cautionMark.hidden().accessibilityHidden(true)
            }
            ForEach(day.sessions, id: \.id) { session in
                if let trainingDay = trainingDay(session.id) {
                    sessionChip(session, day: trainingDay)
                }
            }
            // Issue #940: room for the fullest day of all weeks, so every card is as tall.
            ForEach(0..<max(rows.sessions - day.sessions.count, 0), id: \.self) { _ in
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
        VStack(spacing: 2) {
            Color.clear.frame(width: CapyWeekStrip.markSize, height: CapyWeekStrip.markSize)
            if !dynamicTypeSize.isAccessibilitySize {
                Text(verbatim: "Strength").font(.caption2).lineLimit(1).hidden()
            }
        }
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
        .buttonStyle(.plain)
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
            if !targets.isEmpty { Divider() }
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
            Button(String(localized: "Delete")) { dayToDelete = day }
        }
    }

    /// Issue #958: the lift is felt.
    private func lifted(_ id: UUID) {
        draggedID = id
        CapyHaptics.play(.dragLift)
    }

    private func chipLabel(_ session: WeekPlan.Candidate, day: TrainingDay) -> some View {
        VStack(spacing: 2) {
            CapyWeekMark(
                systemImage: session.isCycling ? "bicycle" : "dumbbell.fill",
                color: session.isCycling ? CapyTheme.ride : CapyTheme.strength,
                state: markState(session)
            )
            // Seven columns leave a letter or two of the name at the accessibility sizes;
            // the symbol alone says more there (#698).
            if !dynamicTypeSize.isAccessibilitySize {
                Text(shortName(day))
                    .font(.caption2)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(CapyTheme.muted)
            }
        }
        .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget)
        .contentShape(Rectangle())
    }

    /// Issue #956: done lightly filled, planned as a ring, skipped with an ✕.
    private func markState(_ session: WeekPlan.Candidate) -> CapyWeekMark.Status {
        switch session.status {
        case .completed: .done
        case .planned: .planned
        case .skipped: .skipped
        }
    }

    private func shortName(_ day: TrainingDay) -> String {
        if day.isCycling {
            return day.rideName.isEmpty ? String(localized: "Ride") : day.rideName
        }
        return String(localized: "Strength")
    }

    // MARK: - Actions

    private func trainingDay(_ id: UUID) -> TrainingDay? {
        days.first { $0.id == id }
    }

    /// Strength: the plan editor while planned, else its log. Ride: swap while editable, else
    /// its log.
    private func open(_ day: TrainingDay) {
        if day.isCycling {
            if RideBlockPlanner.isEditable(day) {
                ridePick = .swap(dayID: day.id)
            } else {
                router.openWorkout(dayID: day.id)
            }
        } else if day.status == .planned {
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

    /// Moves the session if `WeekPlan` allows it; checked here again, whatever the gesture.
    @discardableResult
    private func move(_ id: UUID, to target: Date) -> Bool {
        dropTarget = nil
        guard let day = trainingDay(id),
              WeekPlan.canMove(WeekPlan.candidate(for: day), to: target, today: now) else { return false }
        withAnimation(.snappy) {
            WeekPlan.move(day, to: target)
        }
        modelContext.saveChanges()
        return true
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
