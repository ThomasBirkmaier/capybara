import SwiftUI
import EventKit
import CapybaraTraining

/// "Add week to calendar" (issue #519), from a week of the week bar: asks for calendar access
/// (the only place besides "Add to Calendar" that does), then adds every planned session of the
/// week from today on that has no entry yet — at the chosen time or all day, in the chosen
/// calendar (suggested: an own "Training" calendar). The entries then follow their sessions
/// (`CalendarSync`).
struct WeekCalendarSheet: View {
    /// The sessions of the week.
    let days: [TrainingDay]
    let now: Date

    @Environment(CalendarSync.self) private var sync
    @Environment(\.dismiss) private var dismiss
    @AppStorage(CalendarSync.strengthStartStorageKey) private var strengthStart = CalendarSync.defaultStrengthStart
    @AppStorage(CalendarSync.rideStartStorageKey) private var rideStart = CalendarSync.defaultRideStart
    @AppStorage(CalendarSync.calendarStorageKey) private var lastCalendarID = ""

    private enum Access {
        case checking, granted, denied
    }

    /// The picker's tag for "create a Training calendar".
    private static let newCalendarTag = "new-training-calendar"

    @State private var access = Access.checking
    @State private var calendars: [EKCalendar] = []
    @State private var calendarID = ""
    @State private var errorText: String?

    /// Review 57: an entry the calendar no longer holds (deleted there, or a restore on another
    /// iPhone) doesn't count as linked, so its session can be added again.
    private var week: (pending: [TrainingDay], linkedCount: Int) {
        CalendarSessionSync.weekToAdd(days, now: now, eventExists: sync.eventExists)
    }

    private var pending: [TrainingDay] { week.pending }

    private var linkedCount: Int { week.linkedCount }

    var body: some View {
        NavigationStack {
            List {
                switch access {
                case .checking:
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .capyListRow()
                case .denied:
                    Section {
                        Text("Capybara can't add the week without calendar access.")
                            .capyListRow()
                        // Issue #1098: the way to allow it, instead of naming it.
                        OpenSystemSettingsButton()
                            .capyListRow()
                    }
                case .granted:
                    grantedContent
                }
            }
            .textCase(nil)
            .capyListBackground()
            .navigationTitle("Add week to calendar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { add() }
                        .disabled(access != .granted || pending.isEmpty || calendarID.isEmpty)
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .task {
            guard access == .checking else { return }
            let granted = await sync.requestFullAccess()
            calendars = granted ? sync.writableCalendars : []
            calendarID = initialCalendarID()
            access = granted ? .granted : .denied
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var grantedContent: some View {
        Section {
            if pending.isEmpty {
                CapyEmptyState.row("Nothing left to add this week.", systemImage: "calendar")
                    .capyListRow()
            }
            ForEach(pending, id: \.id) { day in
                sessionRow(day)
                    .capyListRow()
            }
        } header: {
            Text("Sessions")
        } footer: {
            if linkedCount > 0 {
                Text(linkedCount == 1
                    ? "1 session of this week is already in your calendar and stays in step."
                    : "\(linkedCount) sessions of this week are already in your calendar and stay in step.")
            } else {
                Text("Moved, finished or skipped in Capybara, the entry follows. Nothing is deleted.")
            }
        }
        if !pending.isEmpty {
            Section("Time") {
                if pending.contains(where: { !$0.isCycling }) {
                    timePicker("Strength", selection: $strengthStart)
                }
                if pending.contains(where: \.isCycling) {
                    timePicker("Rides", selection: $rideStart)
                }
            }
            Section {
                Picker("Calendar", selection: $calendarID) {
                    if !calendars.contains(where: { $0.title == String(localized: "Training") }) {
                        Text("New calendar “Training”").tag(Self.newCalendarTag)
                    }
                    ForEach(calendars, id: \.calendarIdentifier) { calendar in
                        Text(verbatim: calendar.title).tag(calendar.calendarIdentifier)
                    }
                }
                .capyListRow()
            } footer: {
                if let errorText {
                    Text(verbatim: errorText)
                        .foregroundStyle(CapyTheme.cautionText)
                }
            }
        }
    }

    private func sessionRow(_ day: TrainingDay) -> some View {
        HStack(spacing: CapyTheme.space12) {
            CapyIconBadge(systemImage: day.isCycling ? "bicycle" : "dumbbell.fill")
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: day.isCycling
                    ? day.rideTitle
                    : String(localized: "Strength"))
                    .font(.capyCardTitle)
                    .foregroundStyle(CapyTheme.ink)
                Text(verbatim: day.date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                    .font(.capyRowSubtitle)
                    .foregroundStyle(CapyTheme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private func timePicker(_ title: LocalizedStringKey, selection: Binding<Int>) -> some View {
        Picker(title, selection: selection) {
            Text("All day").tag(CalendarSync.allDay)
            ForEach(Array(stride(from: 5 * 60, through: 22 * 60, by: 30)), id: \.self) { minute in
                Text(verbatim: timeLabel(minute)).tag(minute)
            }
        }
        .capyListRow()
    }

    /// The time of day for `minute`, on a day without a clock change (review 60: on the Sunday
    /// of one, midnight plus minutes was labelled an hour off).
    private func timeLabel(_ minute: Int) -> String {
        PlannedStartTime.label(minute)
    }

    // MARK: - Actions

    /// The last calendar used, else one called "Training", else a new "Training" calendar.
    private func initialCalendarID() -> String {
        if calendars.contains(where: { $0.calendarIdentifier == lastCalendarID }) { return lastCalendarID }
        if let training = calendars.first(where: { $0.title == String(localized: "Training") }) {
            return training.calendarIdentifier
        }
        return Self.newCalendarTag
    }

    private func add() {
        do {
            let target: EKCalendar
            if calendarID == Self.newCalendarTag {
                target = try sync.makeTrainingCalendar()
            } else if let picked = calendars.first(where: { $0.calendarIdentifier == calendarID }) {
                target = picked
            } else {
                return
            }
            let times = CalendarSessionSync.Times(
                strengthStartMinute: strengthStart == CalendarSync.allDay ? nil : strengthStart,
                rideStartMinute: rideStart == CalendarSync.allDay ? nil : rideStart
            )
            try sync.add(pending, to: target, times: times)
            lastCalendarID = target.calendarIdentifier
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}
