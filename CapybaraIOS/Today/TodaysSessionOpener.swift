import CapybaraDesignTokens
import CapybaraTraining
import Observation
import SwiftData
import SwiftUI

/// Issue #1093: takes "Start today's session" — the intent (Lock Screen and Control Center
/// control, Action button, Siri, Shortcuts) and the Lock Screen widget's link — and holds it until
/// the app's root view can act on it (`opensTodaysSession(router:launchIntro:)`). The intent may
/// run before that view exists, on a launch it caused, so the request waits here.
@MainActor
@Observable
final class TodaysSessionOpener {
    static let shared = TodaysSessionOpener()

    /// A request not yet acted on.
    private(set) var isPending = false

    private init() {}

    /// Asks the root view to open today's session.
    func request() {
        isPending = true
    }

    /// Takes the pending request: true once, then false until the next `request()`.
    fileprivate func take() -> Bool {
        guard isPending else { return false }
        isPending = false
        return true
    }
}

extension View {
    /// Issue #1093: opens today's session (`TodaySessionLaunch`) whenever "Start today's session"
    /// asks for it, on the Today tab. The session opens as from Today, stopping at its start
    /// button; a ride not yet begun opens ready to start (issue #485). `router` and `launchIntro`
    /// are passed in because this sits outside the environment the root view sets.
    func opensTodaysSession(router: AppRouter, launchIntro: LaunchIntro?) -> some View {
        modifier(TodaysSessionOpening(router: router, launchIntro: launchIntro))
    }
}

private struct TodaysSessionOpening: ViewModifier {
    let router: AppRouter
    let launchIntro: LaunchIntro?

    private let opener = TodaysSessionOpener.shared
    @Environment(\.modelContext) private var modelContext
    @AppStorage(ActiveWorkoutState.storageKey) private var workoutStateRaw = ""
    @AppStorage(ActiveRideState.storageKey) private var rideStateRaw = ""

    func body(content: Content) -> some View {
        // `initial`: a request the intent made before this view appeared (a launch it caused).
        content.onChange(of: opener.isPending, initial: true) { _, pending in
            if pending { open() }
        }
    }

    private func open() {
        guard opener.take() else { return }
        launchIntro?.skip()
        router.isSettingsPresented = false
        let target = launchTarget(now: Date())
        router.selectedTab = .start
        guard case .session(let dayID, let readyToRide) = target else { return }
        // The "ready" mark is taken by the ride's screen as it appears: not when that screen is
        // already open (it only comes to the front), nor when another session's screen stays.
        let marksReady = readyToRide && router.workoutRoute?.dayID != dayID
        if marksReady { router.readyRideDayID = dayID }
        router.openWorkout(dayID: dayID)
        if marksReady, router.workoutRoute?.dayID != dayID, router.readyRideDayID == dayID {
            router.readyRideDayID = nil
        }
    }

    /// Where the action lands as of `now`: the own profile's running block, as on Today.
    private func launchTarget(now: Date) -> TodaySessionLaunch.Target {
        let blocks = (try? modelContext.fetch(FetchDescriptor<TrainingBlock>())) ?? []
        let profiles = (try? modelContext.fetch(FetchDescriptor<AthleteProfile>())) ?? []
        let days = (try? modelContext.fetch(FetchDescriptor<TrainingDay>())) ?? []
        let running = PlanOverview.runningBlock(in: blocks, profileID: profiles.ownProfile?.id, today: now)
        let candidates = (running?.allDays ?? []).map {
            TodaySessionLaunch.Candidate(
                id: $0.id, date: $0.date, status: $0.status, isCycling: $0.isCycling,
                hasBegun: $0.startedAt != nil, startMinute: $0.scheduledStartMinute
            )
        }
        return TodaySessionLaunch.target(
            underWay: storedSessionDayIDs(workoutStateRaw: workoutStateRaw, rideStateRaw: rideStateRaw),
            liveDayIDs: Set(days.map(\.id)), runningBlockDays: candidates, today: now
        )
    }
}
