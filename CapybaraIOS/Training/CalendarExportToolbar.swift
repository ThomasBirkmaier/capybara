import SwiftUI
import EventKit
import SwiftData
import CapybaraTraining

/// The **Add to Calendar** flow (issue #392), since #513 an entry of the training session's share
/// menu (`trainingShareMenu`), offered only for a completed day whose event window resolves:
/// request calendar access, let the athlete pick a writable calendar, then write one `EKEvent` covering the day's resolved start/end
/// (`CalendarEventWindow`) with the composed title/notes (`CalendarEventContent`). Since issue #519
/// it builds the event with `CalendarSessionSync` like "Add week to calendar" and links it to the
/// day: a day already in a calendar gets its event updated (and moved to the picked calendar)
/// instead of a second one, and later changes to the day follow (`CalendarSync`).
///
/// Access is requested fresh before the picker opens every time, but a prior grant/denial answers
/// instantly (`EKEventStore.authorizationStatus` is synchronous) — there is no persistent
/// "already asked" state to track here. Denied or restricted surfaces one short explanatory
/// alert and stops; there is no retry loop, and nothing about the rest of the session screen is
/// blocked or degraded — the toolbar item simply presents the alert instead of the picker.
struct CalendarExportToolbar: ViewModifier {
    let day: TrainingDay?
    /// Issue #513: nil draws the modifier's own toolbar item; a number hands the trigger to the
    /// session's share menu (`trainingShareMenu`), which bumps it to start the flow.
    var request: Int?

    init(day: TrainingDay?, request: Int? = nil) {
        self.day = day
        self.request = request
    }

    /// Whether the flow can run for `day`: a completed day whose event window resolves. The
    /// travel-time buffers only shift the window, so they are left out here; the share menu asks
    /// this before offering the entry.
    static func isAvailable(for day: TrainingDay?) -> Bool {
        guard let day, day.status == .completed else { return false }
        return CalendarEventWindow.times(
            startedAt: day.startedAt, latestCompletedAt: day.latestCompletedAt,
            durationSeconds: day.durationSeconds, preBuffer: 0, postBuffer: 0
        ) != nil
    }

    var prefs = WeightUnitPreference()
    @AppStorage(TrainingSettingsScreen.travelTimeStorageKey)
    private var travelTimeMinutes = TrainingSettingsScreen.defaultTravelTimeMinutes
    @Environment(\.modelContext) private var modelContext
    /// `UserDefaults` key for the last calendar the athlete exported to — mirrors
    /// `TrainingSettingsScreen`'s own `static let ...StorageKey` convention so the string exists
    /// in exactly one place.
    static let lastUsedCalendarStorageKey = "calendarExportLastCalendarIdentifier"
    /// The last calendar the athlete exported to, remembered across exports/sessions. An
    /// identifier that no longer resolves to a calendar (deleted account, removed calendar) just
    /// falls back to no pre-selection — `CalendarPickerSheet` only uses it to place a checkmark.
    @AppStorage(Self.lastUsedCalendarStorageKey)
    private var lastUsedCalendarIdentifier = ""

    /// ONE store for the whole flow — the calendars `writableCalendarsBySource` lists, the
    /// `EKEvent` `createEvent` builds, and the `save` that commits it all read/write through this
    /// same instance. Must be `@State`: this `ViewModifier` is a struct SwiftUI re-creates on
    /// every render of the training session screen, which re-renders every second from
    /// `SessionHeaderView`'s stopwatch `TimelineView` — a plain `let` would allocate a fresh
    /// `EKEventStore` (Apple: expensive to create) on every tick, and would let the sheet's
    /// listed calendars and the eventually-saved event be read/written through DIFFERENT store
    /// instances if a re-render ever landed between presenting the sheet and its `onSelect`
    /// firing. `@State` makes it one instance for the modifier's whole lifetime instead.
    @State private var eventStore = EKEventStore()

    @State private var showPicker = false
    @State private var showPermissionAlert = false
    @State private var showSaveFailedAlert = false
    @State private var showSavedAlert = false
    /// The calendar the just-saved event went into — held alongside `showSavedAlert` so the
    /// confirmation alert can name it; set only on a successful `save`.
    @State private var savedCalendarTitle = ""

    /// The event's start/end, resolved once per render from the day's own fields plus the two
    /// travel-time settings above. `nil` for anything but a completed day, or a completed day
    /// with no resolvable start at all — the toolbar item disappears in either case.
    private var times: CalendarEventWindow.Times? {
        guard let day, day.status == .completed else { return nil }
        return CalendarEventWindow.times(
            startedAt: day.startedAt,
            latestCompletedAt: day.latestCompletedAt,
            durationSeconds: day.durationSeconds,
            preBuffer: travelTimeMinutes * 60,
            postBuffer: travelTimeMinutes * 60
        )
    }

    private var writableCalendarsBySource: [CalendarPickerSheet.SourceGroup] {
        let writable = eventStore.calendars(for: .event).filter(\.allowsContentModifications)
        // EKCalendar.source is `null_unspecified` in the SDK header, so Swift imports it as
        // EKSource! — an implicitly-unwrapped optional that traps on nil like a bare `!`. Guard
        // it and group a sourceless calendar under a fallback heading instead of dereferencing
        // directly.
        let grouped = Dictionary(grouping: writable) { $0.source?.title ?? String(localized: "Other") }
        return grouped.keys.sorted().map { sourceTitle in
            let calendars = (grouped[sourceTitle] ?? []).sorted {
                $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
            return CalendarPickerSheet.SourceGroup(source: sourceTitle, calendars: calendars)
        }
    }

    func body(content: Content) -> some View {
        content
            .toolbar {
                if request == nil, times != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            requestAccessThenPresentPicker()
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel(String(localized: "Add to Calendar"))
                    }
                }
            }
            .onChange(of: request) {
                if times != nil {
                    requestAccessThenPresentPicker()
                } else {
                    showSaveFailedAlert = true
                }
            }
            .sheet(isPresented: $showPicker) {
                CalendarPickerSheet(
                    groups: writableCalendarsBySource,
                    lastUsedIdentifier: lastUsedCalendarIdentifier,
                    onSelect: { calendar in createEvent(in: calendar) }
                )
            }
            .modifier(alertsModifier)
    }

    /// The permission, failure and success alerts — split out of `body` to keep it short.
    private var alertsModifier: CalendarExportAlerts {
        CalendarExportAlerts(
            showPermissionAlert: $showPermissionAlert,
            showSaveFailedAlert: $showSaveFailedAlert,
            showSavedAlert: $showSavedAlert,
            savedCalendarTitle: savedCalendarTitle
        )
    }

    /// Requests access (a no-op resolving instantly when already decided) before ever opening the
    /// picker — reading the calendar list requires it. Denied/restricted/write-only (can't list
    /// calendars to pick from) shows the explanatory alert instead of the picker.
    private func requestAccessThenPresentPicker() {
        Task {
            if await hasFullAccess() {
                showPicker = true
            } else {
                showPermissionAlert = true
            }
        }
    }

    private func hasFullAccess() async -> Bool {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess:
            return true
        case .notDetermined:
            return (try? await eventStore.requestFullAccessToEvents()) ?? false
        case .denied, .restricted, .writeOnly:
            return false
        @unknown default:
            return false
        }
    }

    private func createEvent(in calendar: EKCalendar) {
        guard let day, times != nil else { return }
        let linked = day.calendarEventIdentifier.flatMap { eventStore.event(withIdentifier: $0) }
        let event = linked ?? EKEvent(eventStore: eventStore)
        event.calendar = calendar
        let session = CalendarSessionSync.session(for: day, unit: prefs.unit)
        let noTimes = CalendarSessionSync.Times(
            strengthStartMinute: nil, rideStartMinute: nil, travelMinutes: Int(travelTimeMinutes)
        )
        event.apply(CalendarSessionSync.newEvent(for: session, times: noTimes))
        do {
            try eventStore.save(event, span: .thisEvent, commit: true)
            if day.calendarEventIdentifier != event.eventIdentifier {
                day.calendarEventIdentifier = event.eventIdentifier
                modelContext.saveChanges()
            }
            lastUsedCalendarIdentifier = calendar.calendarIdentifier
            savedCalendarTitle = calendar.title
            showSavedAlert = true
        } catch {
            showSaveFailedAlert = true
        }
    }
}

/// The Add to Calendar alerts (permission needed, save failed, saved).
private struct CalendarExportAlerts: ViewModifier {
    @Binding var showPermissionAlert: Bool
    @Binding var showSaveFailedAlert: Bool
    @Binding var showSavedAlert: Bool
    let savedCalendarTitle: String

    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content
            .alert(
                String(localized: "Calendar access needed"),
                isPresented: $showPermissionAlert
            ) {
                Button(String(localized: "Open Settings")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                Button(String(localized: "Not now"), role: .cancel) {}
            } message: {
                Text(String(localized: """
                    Capybara can't add this session without calendar access. Enable it in \
                    Settings → Capybara → Calendars.
                    """))
            }
            .alert(
                String(localized: "Couldn't add to calendar"),
                isPresented: $showSaveFailedAlert
            ) {
                Button(String(localized: "Close"), role: .cancel) {}
            } message: {
                Text(String(localized: "The event could not be created."))
            }
            .alert(
                String(localized: "Added to calendar"),
                isPresented: $showSavedAlert
            ) {
                Button(String(localized: "Done"), role: .cancel) {}
            } message: {
                Text(String(localized: "\(savedCalendarTitle) now has this session."))
            }
    }
}
