import SwiftUI
import SwiftData
import CapybaraTraining

/// The week bar on top of the Plan tab (issue #517): this week and the next ones, Monday to
/// Sunday, with every strength and ride session of the running block and the drafts side by side.
/// Swipe for further weeks. Drag a session onto another day of its week to move it, or use its
/// menu ("Move to Wednesday", or "Delete", issue #569); the rule is `WeekPlan`'s. A tap edits a strength session and
/// swaps a ride. A day with strength and a hard ride gets a caution mark and a line below.
/// "Plan week with Claude" below the weeks explains the week plan (issue #518); the calendar
/// button of a week adds its sessions to the calendar (issue #519).
struct PlanWeekBar: View {
    /// The days of the running block and the drafts.
    let days: [TrainingDay]
    let now: Date

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(AppRouter.self) private var router
    @State private var ridePick: RidePickRequest?
    @State private var dropTarget: Date?
    @State private var showPlanWithClaude = false
    @State private var calendarWeek: WeekRequest?
    /// Issue #569: the session whose "Delete" was chosen from its menu.
    @State private var dayToDelete: TrainingDay?
    @Environment(CalendarSync.self) private var calendarSync
    @Environment(ClaudeExchangeController.self) private var exchange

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
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(Array(weeks.enumerated()), id: \.element.start) { index, week in
                        weekPage(week, index: index)
                            .containerRelativeFrame(.horizontal)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            // Issue #580: each page keeps 4 pt sideways so two weeks don't touch while swiping;
            // the pager reaches 4 pt past the tab's margin so the cards line up with the others.
            .padding(.horizontal, -CapyTheme.space4)
            if exchange.isEnabled {
                planWithClaudeButton
            }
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
        .sheet(isPresented: $showPlanWithClaude) {
            PlanWeekWithClaudeSheet()
                .environment(exchange)
                .environment(router)
        }
    }

    /// Issue #518: refresh the export and explain how Claude plans the week.
    private var planWithClaudeButton: some View {
        Button {
            showPlanWithClaude = true
        } label: {
            Label("Plan week with Claude", systemImage: "sparkles")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget)
        }
        .buttonStyle(.bordered)
        .tint(CapyTheme.accent)
    }

    // MARK: - Week

    private func weekPage(_ week: WeekPlan.Week, index: Int) -> some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            HStack(spacing: CapyTheme.space8) {
                Text(title(of: week, index: index))
                    .font(.capyCardTitle)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                // Issue #519: the week's planned sessions into the calendar.
                Button {
                    calendarWeek = WeekRequest(start: week.start)
                } label: {
                    Image(systemName: "calendar.badge.plus")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(CapyTheme.accent)
                        .frame(minWidth: CapyTheme.minTarget, minHeight: CapyTheme.minTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Add week to calendar"))
            }
            CapyCard(padding: CapyTheme.space8) {
                HStack(alignment: .top, spacing: 2) {
                    ForEach(week.days, id: \.date) { day in
                        dayColumn(day)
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
                .font(.footnote)
                .foregroundStyle(CapyTheme.caution)
            } else {
                Text("Drag a session to another day of its week.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, CapyTheme.space4)
    }

    private func title(of week: WeekPlan.Week, index: Int) -> String {
        switch index {
        case 0: String(localized: "This week")
        case 1: String(localized: "Next week")
        default: String(localized: "Week of \(week.start.formatted(.dateTime.day().month(.abbreviated)))")
        }
    }

    // MARK: - Day

    private func dayColumn(_ day: WeekPlan.Day) -> some View {
        VStack(spacing: CapyTheme.space4) {
            VStack(spacing: 0) {
                Text(verbatim: weekdaySymbol(day.weekday))
                    .font(.caption2.weight(.bold))
                Text(verbatim: day.date.formatted(.dateTime.day()))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
            }
            .foregroundStyle(day.isToday ? Color.primary : Color.secondary)
            .accessibilityHidden(true)
            if day.hasStrengthAndHardRide {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(CapyTheme.caution)
                    .accessibilityLabel(Text("Strength and a hard ride"))
            }
            ForEach(day.sessions, id: \.id) { session in
                if let trainingDay = trainingDay(session.id) {
                    sessionChip(session, day: trainingDay)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .top)
        .padding(.vertical, CapyTheme.space4)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(dropTarget == day.date ? CapyTheme.accent.opacity(0.18) : Color.clear)
        )
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first.flatMap(UUID.init(uuidString:)) else { return false }
            return move(id, to: day.date)
        } isTargeted: { targeted in
            if targeted {
                dropTarget = day.date
            } else if dropTarget == day.date {
                dropTarget = nil
            }
        }
    }

    private func sessionChip(_ session: WeekPlan.Candidate, day: TrainingDay) -> some View {
        let targets = WeekPlan.targets(for: session, today: now)
        return Button {
            open(day)
        } label: {
            VStack(spacing: 2) {
                Image(systemName: session.isCycling ? "bicycle" : "dumbbell.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(chipForeground(session))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(chipFill(session)))
                // Seven columns leave a letter or two of the name at the accessibility sizes;
                // the symbol alone says more there (#698).
                if !dynamicTypeSize.isAccessibilitySize {
                    Text(shortName(day))
                        .font(.caption2)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(DraggableIf(isEnabled: !targets.isEmpty, payload: session.id.uuidString))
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

    private func chipFill(_ session: WeekPlan.Candidate) -> AnyShapeStyle {
        switch session.status {
        case .completed: AnyShapeStyle(CapyTheme.accent)
        case .skipped, .planned: AnyShapeStyle(CapyTheme.surfaceRaised)
        }
    }

    private func chipForeground(_ session: WeekPlan.Candidate) -> Color {
        session.status == .completed ? .white : (session.isCycling ? CapyTheme.accentAlt : CapyTheme.accent)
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

/// The week "Add week to calendar" was asked for, by its Monday.
private struct WeekRequest: Identifiable {
    let start: Date
    var id: Date { start }
}

/// `.draggable` only for a session that may still move, so a logged one never starts a drag.
private struct DraggableIf: ViewModifier {
    let isEnabled: Bool
    let payload: String

    func body(content: Content) -> some View {
        if isEnabled {
            content.draggable(payload)
        } else {
            content
        }
    }
}
