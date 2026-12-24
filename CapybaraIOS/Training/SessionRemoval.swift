import SwiftUI
import SwiftData
import CapybaraTraining

/// Issue #569: deleting one session, strength or ride, planned or done — the app side of
/// `TrainingDayRemoval`. Every screen of the day closes first; a moment later, once no view reads
/// it any more, the day goes, and with it what lives outside the store: the stopwatch slot (only
/// when it is this day's), a ride's timeline and recording, the rest timer, and the calendar entry
/// the app made for it. The backup is written right after.
@MainActor
enum SessionRemoval {

    /// How long the closing screens get before the day is deleted under them.
    private static let closeDelay: Duration = .milliseconds(600)

    /// What a delete reaches beyond the store: the screens to close, the calendar, the sensors
    /// and the backup.
    struct Services {
        let router: AppRouter
        let calendarSync: CalendarSync
        let sensors: SensorHub
        let backup: TrainingBackupController?
    }

    static func delete(dayID: UUID, context: ModelContext, services: Services) {
        let router = services.router, calendarSync = services.calendarSync
        let sensors = services.sensors, backup = services.backup
        router.closeScreens(ofDay: dayID)
        Task { @MainActor in
            try? await Task.sleep(for: Self.closeDelay)
            let descriptor = FetchDescriptor<TrainingDay>(predicate: #Predicate { $0.id == dayID })
            guard let day = (try? context.fetch(descriptor))?.first else { return }
            let eventID = day.calendarEventIdentifier
            // Only a delete that went through lets go of what the session holds.
            guard TrainingDayRemoval.delete(day, context: context) else { return }
            Self.release(dayID: dayID, sensors: sensors, context: context)
            if let eventID { calendarSync.removeEvent(identifier: eventID) }
            backup?.sessionEnded()
        }
    }

    /// Frees what the session holds outside the store, never another day's: the stopwatch, a
    /// ride's timeline and recording and the staged draft (`SessionCoordinator.release`), and
    /// the rest timer.
    static func release(dayID: UUID, sensors: SensorHub?, context: ModelContext) {
        SessionCoordinator(recordings: sensors, context: context).release(dayID: dayID)
        RestTimerController.shared.endSession(dayID: dayID)
    }

    /// The confirmation's message, in one sentence (issue #1098): what goes for good with the day,
    /// its calendar entry included.
    static func message(for day: TrainingDay) -> String {
        switch (TrainingDayRemoval.loss(of: day), day.calendarEventIdentifier != nil) {
        case (.nothing, false): String(localized: "It's taken out of the plan for good.")
        case (.nothing, true): String(localized: "It's taken out of the plan and your calendar for good.")
        case (.sets(1), false): String(localized: "Its logged set goes for good.")
        case (.sets(1), true): String(localized: "Its logged set and its calendar entry go for good.")
        case (.sets(let count), false): String(localized: "Its \(count) logged sets go for good.")
        case (.sets(let count), true):
            String(localized: "Its \(count) logged sets and its calendar entry go for good.")
        case (.ride, false): String(localized: "What was ridden goes for good.")
        case (.ride, true): String(localized: "What was ridden and its calendar entry go for good.")
        }
    }
}

extension View {
    /// Issue #569: "Delete this session?" for the day `day` holds; nil shows nothing. Confirming
    /// deletes it through `SessionRemoval`. Attach it to the button that asks (issue #1095), so the
    /// question opens there.
    func sessionDeleteConfirmation(_ day: Binding<TrainingDay?>) -> some View {
        modifier(SessionDeleteConfirmation(day: day))
    }
}

private struct SessionDeleteConfirmation: ViewModifier {
    @Binding var day: TrainingDay?

    @Environment(\.modelContext) private var modelContext
    @Environment(AppRouter.self) private var router
    @Environment(CalendarSync.self) private var calendarSync
    @Environment(SensorHub.self) private var sensors
    @Environment(TrainingBackupController.self) private var trainingBackup: TrainingBackupController?

    private var title: Text {
        day?.isCycling == true ? Text("Delete this ride?") : Text("Delete this session?")
    }

    func body(content: Content) -> some View {
        content.confirmationDialog(
            title,
            isPresented: Binding(get: { day != nil }, set: { if !$0 { day = nil } }),
            titleVisibility: .visible,
            presenting: day
        ) { target in
            // Issue #1095: the title asks, the button says one short word.
            Button(String(localized: "Delete"), role: .destructive) {
                CapyHaptics.play(.deleteConfirmed)
                let dayID = target.id
                day = nil
                SessionRemoval.delete(
                    dayID: dayID, context: modelContext,
                    services: .init(
                        router: router, calendarSync: calendarSync, sensors: sensors, backup: trainingBackup
                    )
                )
            }
        } message: { target in
            Text(verbatim: SessionRemoval.message(for: target))
        }
    }
}
