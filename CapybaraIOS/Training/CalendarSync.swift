import Foundation
import EventKit
import SwiftData
import SwiftUI
import UIKit
import CapybaraTraining

/// The calendar side of issue #519: "Add week to calendar" writes one event per planned session
/// and links it to its day (`TrainingDay.calendarEventIdentifier`); after every save and on
/// returning to the foreground, each linked event is brought in step with its day — moved,
/// finished or skipped (`CalendarSessionSync`). Only events the app created are ever touched.
///
/// Privacy: nothing here asks for calendar access on its own. Access is requested only when the
/// athlete taps "Add week to calendar" or "Add to Calendar"; without it, syncing does nothing.
@Observable @MainActor final class CalendarSync {
    /// The last calendar written to, shared with "Add to Calendar".
    static let calendarStorageKey = CalendarExportToolbar.lastUsedCalendarStorageKey
    /// Start of a planned strength entry in minutes after midnight; -1 = all day.
    static let strengthStartStorageKey = "calendarStrengthStartMinute"
    /// Start of a planned ride entry in minutes after midnight; -1 = all day.
    static let rideStartStorageKey = "calendarRideStartMinute"
    static let defaultStrengthStart = 18 * 60
    static let defaultRideStart = -1
    static let allDay = -1

    enum SyncError: LocalizedError {
        case noAccount

        var errorDescription: String? {
            String(localized: "There's no calendar account to add the Training calendar to.")
        }
    }

    let container: ModelContainer
    @ObservationIgnored let store = EKEventStore()
    @ObservationIgnored private var pendingSync: Task<Void, Never>?
    /// The scope of a sync asked for but not run yet — waiting for the debounce or for an open
    /// session to close (performance review H2).
    @ObservationIgnored private var waitingScope: CalendarSyncScope?
    /// `nonisolated(unsafe)` only so `deinit` can unregister it; written once, in `init`.
    @ObservationIgnored nonisolated(unsafe) private var saveObserver: (any NSObjectProtocol)?

    /// `nil` means the app's shared container; resolved in the body because a default argument is
    /// evaluated outside the main actor.
    init(container: ModelContainer? = nil) {
        self.container = container ?? PersistenceController.shared.container
        saveObserver = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleSync(.recent) }
        }
    }

    deinit {
        if let saveObserver { NotificationCenter.default.removeObserver(saveObserver) }
    }

    // MARK: - Access

    static var hasFullAccess: Bool {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess
    }

    /// Asks once (a decided status answers at once). Only call this from an explicit tap.
    func requestFullAccess() async -> Bool {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess:
            return true
        case .notDetermined:
            return (try? await store.requestFullAccessToEvents()) ?? false
        case .denied, .restricted, .writeOnly:
            return false
        @unknown default:
            return false
        }
    }

    /// The calendars an entry can go in, by name.
    var writableCalendars: [EKCalendar] {
        store.calendars(for: .event)
            .filter(\.allowsContentModifications)
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    /// Creates a calendar "Training" in the account new events go to by default.
    func makeTrainingCalendar() throws -> EKCalendar {
        guard let source = store.defaultCalendarForNewEvents?.source
                ?? store.sources.first(where: { $0.sourceType == .local }) else { throw SyncError.noAccount }
        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = String(localized: "Training")
        calendar.cgColor = UIColor(CapyTheme.accent).cgColor
        calendar.source = source
        try store.saveCalendar(calendar, commit: true)
        return calendar
    }

    // MARK: - Writing

    /// "Add week to calendar": one event per day without one yet, all committed together, then
    /// linked in one save. Returns how many were added; on a failure nothing is added.
    @discardableResult
    func add(_ days: [TrainingDay], to calendar: EKCalendar, times: CalendarSessionSync.Times) throws -> Int {
        var added: [(day: TrainingDay, event: EKEvent)] = []
        do {
            for day in days where day.calendarEventIdentifier == nil {
                let event = EKEvent(eventStore: store)
                event.calendar = calendar
                event.apply(CalendarSessionSync.newEvent(for: session(day), times: times))
                try store.save(event, span: .thisEvent, commit: false)
                added.append((day, event))
            }
            try store.commit()
        } catch {
            store.reset()
            throw error
        }
        for entry in added {
            entry.day.calendarEventIdentifier = entry.event.eventIdentifier
        }
        if !added.isEmpty { container.mainContext.saveChanges() }
        return added.count
    }

    /// Issue #569: a deleted session takes its calendar entry along. Only the event the app linked
    /// to that day is removed; one already deleted in the Calendar app is left alone.
    func removeEvent(identifier: String) {
        guard Self.hasFullAccess, let event = store.event(withIdentifier: identifier) else { return }
        do {
            try store.remove(event, span: .thisEvent, commit: true)
        } catch {
            store.reset()
        }
    }

    // MARK: - Keeping in step

    /// Syncs shortly after a burst of saves (a drag, a finish), once. While a strength session or
    /// a ride is open it only remembers the sync; `sessionsClosed()` runs it once the session
    /// ended (performance review H2: no calendar walk after every logged set).
    func scheduleSync(_ scope: CalendarSyncScope = .all) {
        guard Self.hasFullAccess else { return }
        let scope = scope.merged(with: waitingScope)
        waitingScope = scope
        pendingSync?.cancel()
        pendingSync = nil
        guard !OpenSessionSlots.isAnyOpen(in: .standard) else { return }
        pendingSync = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.syncNow(scope)
        }
    }

    /// The session or ride slot was cleared: run a sync that waited for it.
    func sessionsClosed() {
        guard let waitingScope, !OpenSessionSlots.isAnyOpen(in: .standard) else { return }
        scheduleSync(waitingScope)
    }

    /// Brings every linked event in `scope` in step with its day. An event deleted in the Calendar
    /// app (or in a calendar that isn't available right now) is left alone.
    func syncNow(_ scope: CalendarSyncScope = .all) {
        guard Self.hasFullAccess else { return }
        if waitingScope == scope || scope == .all { waitingScope = nil }
        let descriptor: FetchDescriptor<TrainingDay>
        if let cutoff = scope.cutoff(now: Date()) {
            descriptor = FetchDescriptor(
                predicate: #Predicate { $0.calendarEventIdentifier != nil && $0.date >= cutoff }
            )
        } else {
            descriptor = FetchDescriptor(predicate: #Predicate { $0.calendarEventIdentifier != nil })
        }
        guard let days = try? container.mainContext.fetch(descriptor), !days.isEmpty else { return }
        let travel = Self.travelMinutes
        var changed = false
        for day in days {
            guard let id = day.calendarEventIdentifier, let event = store.event(withIdentifier: id) else { continue }
            guard let next = CalendarSessionSync.updated(event.syncContent, for: session(day), travelMinutes: travel)
            else { continue }
            event.apply(next)
            do {
                try store.save(event, span: .thisEvent, commit: false)
                changed = true
            } catch {
                store.reset()
                return
            }
        }
        guard changed else { return }
        do {
            try store.commit()
        } catch {
            store.reset()
        }
    }

    // MARK: - Values

    func session(_ day: TrainingDay) -> CalendarSessionSync.Session {
        CalendarSessionSync.session(for: day, unit: Self.unit)
    }

    static var travelMinutes: Int {
        Int(UserDefaults.standard.double(forKey: TrainingSettingsScreen.travelTimeStorageKey))
    }

    private static var unit: UnitSystem {
        UserDefaults.standard.string(forKey: WeightUnitPreference.unitStorageKey).flatMap(UnitSystem.init) ?? .kg
    }
}

extension EKEvent {
    /// The parts the app owns, as they are in the calendar.
    var syncContent: CalendarSessionSync.Event {
        // `startDate`/`endDate` are implicitly unwrapped in the SDK; never trap on a nil one.
        let start: Date = startDate ?? Date()
        let end: Date = endDate ?? start
        return CalendarSessionSync.Event(
            title: title ?? "", notes: notes ?? "", start: start, end: end, isAllDay: isAllDay
        )
    }

    func apply(_ content: CalendarSessionSync.Event) {
        title = content.title
        notes = content.notes
        isAllDay = content.isAllDay
        startDate = content.start
        endDate = content.end
    }
}
