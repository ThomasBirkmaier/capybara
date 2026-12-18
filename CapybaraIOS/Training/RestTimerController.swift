@preconcurrency import ActivityKit
import AudioToolbox
import CapybaraDesignTokens
import CapybaraTraining
import Foundation
import Observation
import OSLog
import UIKit
import UserNotifications

/// The rest between sets (issue #514), owned app-wide so it keeps running when the athlete
/// leaves the training screen and so the Live Activity's buttons (`ShortenRestIntent`,
/// `LengthenRestIntent`, `SkipRestIntent`, which run in the app's process) reach the same state.
///
/// One rest at a time, persisted in `UserDefaults` so a relaunch picks it up. Its end is
/// signalled three ways: a vibration plus a soft sound while the app is in front, a local
/// notification while it isn't (iOS doesn't show it while the app is in front), and the Live
/// Activity switching to "Rest over" on the Lock Screen and in the Dynamic Island. Nothing
/// leaves the device: no push, no network.
@Observable
final class RestTimerController {
    static let shared = RestTimerController()

    /// `UserDefaults` key of the sound toggle in Training settings (on by default).
    static let soundKey = "restTimer.sound"
    private static let stateKey = "restTimer.state.v1"
    private static let nextKey = "restTimer.next.v1"
    /// The remembered rest durations per exercise; also in the backup (issue #637).
    static let durationsKey = "restTimer.durations.v1"
    private static let notificationID = "restTimer.end"
    /// Issue #918: a hold's end notification, followed by the hold's id.
    private static let holdNotificationPrefix = "hold.end."
    /// A soft system tone; respects the ring/silent switch.
    private static let endSoundID: SystemSoundID = 1013
    private static let log = Logger(subsystem: "com.thomasbirkmaier.capybara-ios", category: "rest")

    /// What comes after the rest, already formatted for display, plus which exercise and set
    /// it names, so deleting, skipping or replacing them voids the rest.
    struct NextUp: Codable, Equatable {
        var exerciseID: UUID
        var setID: UUID
        var exerciseName: String
        var nextSet: String
    }

    private(set) var timer: RestTimer?
    private(set) var next: NextUp?
    /// Review L36: notifications haven't been allowed or refused yet. The rest panel then says
    /// what they are for and asks on a tap, instead of the system asking unannounced.
    private(set) var notificationsUndecided = false

    @ObservationIgnored private var signalTask: Task<Void, Never>?
    /// The light tap 10 s before the end (design language §7), and the rest that already had it,
    /// so a +15 s afterwards never taps twice (`RestTimer.finalStretchCue`).
    @ObservationIgnored private var finalStretchTask: Task<Void, Never>?
    @ObservationIgnored private var cuedRest: RestTimer.Identity?
    /// Live review K-7: Live Activity calls run one after another, so with quick ±15 s taps the
    /// last change is the one that sticks.
    @ObservationIgnored private var activityTask: Task<Void, Never>?
    /// Issue #918: the latest end notification being planned, which `settled` waits for.
    @ObservationIgnored private var notificationTask: Task<Void, Never>?
    /// Live review K-7: how long "Rest over" stays on the Lock Screen before it goes.
    private static let restOverLinger: TimeInterval = 3 * 60
    /// Live review K-6: shows the end notification while the app is in front but not active.
    private static let notificationPresenter = RestNotificationPresenter()

    /// The app's one notification delegate. Set at launch (issue #840: the install reminders
    /// show while the app is in front) and again here, before the first rest's notification.
    static func installNotificationDelegate() {
        UNUserNotificationCenter.current().delegate = notificationPresenter
    }

    /// Bumped by every change, so a notification task that resumes after a later change
    /// (permission prompt, quick taps) doesn't add a stale request.
    @ObservationIgnored private var generation = 0
    private let defaults = UserDefaults.standard

    private init() {
        timer = RestTimer.decode(defaults.string(forKey: Self.stateKey) ?? "")
        next = (defaults.data(forKey: Self.nextKey)).flatMap { try? JSONDecoder().decode(NextUp.self, from: $0) }
        Self.installNotificationDelegate()
        scheduleSignal()
        // Live review K-7: a rest that ended while the app was away leaves its Live Activity on
        // "Rest over"; coming back retires it.
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.retireFinishedActivity() }
        }
        retireFinishedActivity()
    }

    private var soundEnabled: Bool {
        defaults.object(forKey: Self.soundKey) as? Bool ?? true
    }

    /// The rest running for `dayID` right now, nil once it ended or was skipped.
    func runningRest(for dayID: UUID, at now: Date) -> RestTimer? {
        guard let timer, timer.dayID == dayID, !timer.isFinished(at: now) else { return nil }
        return timer
    }

    // MARK: - Actions

    /// Starts the rest after a logged set: as long as the athlete last chose for this exercise,
    /// else the default for its kind.
    func start(
        dayID: UUID, setID: UUID, exerciseID: UUID?, kind: ExerciseKind?, next: NextUp, now: Date = Date()
    ) {
        let memory = RestDurationMemory.decode(defaults.string(forKey: Self.durationsKey) ?? "")
        let rest = RestTimer(
            dayID: dayID, setID: setID, exerciseID: exerciseID, startedAt: now,
            duration: memory.duration(for: exerciseID, kind: kind)
        )
        apply(rest, next: next)
    }

    /// −15 s / +15 s. The new length becomes this exercise's rest from now on, unless the tap
    /// ended the rest: that is a Skip, not a new length.
    func adjust(by delta: TimeInterval) {
        let now = Date()
        guard let timer, !timer.isFinished(at: now) else { return }
        let adjusted = timer.adjusted(by: delta, now: now)
        // Issue #958: the shorter or longer rest is felt, a light tap.
        CapyHaptics.play(.restAdjusted)
        if !adjusted.isFinished(at: now) {
            let memory = RestDurationMemory.decode(defaults.string(forKey: Self.durationsKey) ?? "")
            let remembered = memory.remembering(adjusted.duration, for: adjusted.exerciseID)
            defaults.set(remembered.encoded(), forKey: Self.durationsKey)
        }
        apply(adjusted, next: next)
    }

    /// Issue #565: the athlete switched exercises mid-rest, so the rest (its Live Activity and
    /// notification too) now leads to `next`.
    func retarget(next: NextUp) {
        guard let timer, !timer.isFinished(at: Date()), self.next != next else { return }
        apply(timer, next: next)
    }

    /// Ends the rest now, without the end signal and without changing the remembered length.
    func skip() {
        let now = Date()
        guard let timer, !timer.isFinished(at: now) else { return }
        apply(timer.skipped(at: now), next: next)
        retireFinishedActivity()
    }

    /// Issue #918: done once the latest change's end notification is planned and its Live Activity
    /// calls ran. A Lock Screen button (`RestActivity.swift`) returns only then: iOS may suspend
    /// the app as soon as the button's intent returns, which would leave the old notification
    /// removed and the new one not yet added, or the Live Activity on the old end.
    func settled() async {
        await notificationTask?.value
        await activityTask?.value
    }

    /// The set that started the rest was reopened (Undo, "Reopen set") or deleted, or the set
    /// the rest leads to was deleted: the rest is void, and so is its Live Activity until the
    /// next logged set starts a new one.
    func void(ifInvolving setID: UUID) {
        guard timer?.setID == setID || next?.setID == setID else { return }
        voidRest()
    }

    /// The exercise the rest leads to was skipped, replaced or removed.
    func void(ifLeadingTo exerciseID: UUID) {
        guard next?.exerciseID == exerciseID else { return }
        voidRest()
    }

    private func voidRest() {
        guard let dayID = timer?.dayID else { return }
        endSession(dayID: dayID)
    }

    /// The session finished or was skipped: no rest, and its Live Activity goes away.
    func endSession(dayID: UUID) {
        if timer?.dayID == dayID { clear() }
        for activity in Activity<RestActivityAttributes>.activities where activity.attributes.dayID == dayID {
            enqueueActivity { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// At launch and whenever the stopwatch slot changes: a rest or Live Activity whose session
    /// no longer runs (finished elsewhere, its block deleted). Live review K-8: when another day
    /// took the slot (a ride, another strength day), a rest that is still running stays and ends
    /// by itself; only a slot that went empty voids it at once.
    func endStaleSessions(activeDayID: UUID?) {
        let keepsRunningRest = activeDayID != nil && timer.map { !$0.isFinished(at: Date()) } == true
        if let timer, timer.dayID != activeDayID, !keepsRunningRest { clear() }
        let keptDayID = keepsRunningRest ? timer?.dayID : nil
        for activity in Activity<RestActivityAttributes>.activities
        where activity.attributes.dayID != activeDayID && activity.attributes.dayID != keptDayID {
            enqueueActivity { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// Vibration plus (unless muted) a soft tone, for a rest or a hold (#403) that ends at
    /// `endsAt`. A task the system suspended in the background wakes late; then nothing plays,
    /// so a long-past end never buzzes when the athlete comes back.
    /// Live review K-6: also while the app is in front but inactive (Control Center, a call
    /// banner); only the background is left to the notification.
    func playEndSignal(endingAt endsAt: Date) {
        guard abs(Date().timeIntervalSince(endsAt)) < 3,
              UIApplication.shared.applicationState != .background else { return }
        CapyHaptics.play(.restEnded)
        if soundEnabled {
            AudioServicesPlaySystemSound(Self.endSoundID)
        }
        // Review L41: VoiceOver says it too, also with the sound off.
        UIAccessibility.post(notification: .announcement, argument: String(localized: "Rest over"))
    }

    // MARK: - Hold end (issue #918)

    /// Issue #918: a hold's end while the app isn't in front (the athlete locked the phone during
    /// the hold). The in-app signal (`playEndSignal`) covers the app in front, and the presenter
    /// keeps this notification quiet there, as it does the rest's. One request per hold, so a hold
    /// that replaced another never loses its own to the old one's clean-up.
    func scheduleHoldEnd(id: UUID, countdown: HoldCountdown, exerciseName: String, now: Date = Date()) async {
        let identifier = Self.holdNotificationPrefix + id.uuidString
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        guard let delay = countdown.notificationDelay(at: now) else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Hold over")
        content.body = exerciseName
        content.sound = soundEnabled ? .default : nil
        content.interruptionLevel = .timeSensitive
        let request = UNNotificationRequest(
            identifier: identifier, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
        )
        try? await center.add(request)
    }

    /// The hold `id` was stopped, confirmed or left before its end: its notification goes.
    func cancelHoldEnd(id: UUID) {
        let identifier = Self.holdNotificationPrefix + id.uuidString
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
    }

    // MARK: - Plumbing

    private func apply(_ rest: RestTimer, next: NextUp?) {
        generation += 1
        timer = rest
        self.next = next
        defaults.set(rest.encoded(), forKey: Self.stateKey)
        if let next, let data = try? JSONEncoder().encode(next) {
            defaults.set(data, forKey: Self.nextKey)
        }
        scheduleSignal()
        scheduleNotification()
        updateActivity()
    }

    private func clear() {
        generation += 1
        signalTask?.cancel()
        finalStretchTask?.cancel()
        timer = nil
        next = nil
        defaults.removeObject(forKey: Self.stateKey)
        defaults.removeObject(forKey: Self.nextKey)
        removeNotification()
    }

    /// The in-app signal at the rest's end; in the background the notification does the job.
    private func scheduleSignal() {
        signalTask?.cancel()
        scheduleFinalStretchCue()
        guard let timer, !timer.isFinished(at: Date()) else { return }
        let endsAt = timer.endsAt
        signalTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(endsAt.timeIntervalSinceNow))
            guard !Task.isCancelled, let self, self.timer?.endsAt == endsAt else { return }
            self.playEndSignal(endingAt: endsAt)
            self.retireFinishedActivity()
        }
    }

    /// One light tap when 10 s are left, once per rest (design language §7). Only in front, and
    /// only on time: a task the system suspended in the background wakes late and stays quiet.
    private func scheduleFinalStretchCue() {
        finalStretchTask?.cancel()
        guard let timer, let cueAt = timer.finalStretchCue(at: Date(), cuedRest: cuedRest) else { return }
        let identity = timer.identity
        let endsAt = timer.endsAt
        finalStretchTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(cueAt.timeIntervalSinceNow))
            guard !Task.isCancelled, let self, self.timer?.identity == identity,
                  self.timer?.endsAt == endsAt else { return }
            self.cuedRest = identity
            guard abs(Date().timeIntervalSince(cueAt)) < 2,
                  UIApplication.shared.applicationState != .background else { return }
            // The light impact of the haptic vocabulary (issue #958), as a ride's countdown tick.
            CapyHaptics.play(.intervalTick)
        }
    }

    private func removeNotification() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
        center.removeDeliveredNotifications(withIdentifiers: [Self.notificationID])
    }

    /// The fallback while the app isn't in front. Permission is asked from the rest panel
    /// (`allowNotifications`, review L36); until it is given, the request is only refused by iOS.
    /// A newer change in the meantime drops this request.
    private func scheduleNotification() {
        removeNotification()
        guard let timer, !timer.isFinished(at: Date()) else { return }
        let endsAt = timer.endsAt
        let scheduledGeneration = generation
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Rest over")
        if let next {
            content.body = String(localized: "Next: \(next.exerciseName) · \(next.nextSet)")
        }
        content.sound = soundEnabled ? .default : nil
        // Live review K-6: a Focus shouldn't swallow the end of a rest. iOS honours this only
        // with the Time Sensitive entitlement (`CapybaraIOS-Support/Capybara-iOS.entitlements`,
        // issue #918); "Mac checks" fails when the built app lacks it.
        content.interruptionLevel = .timeSensitive
        notificationTask = Task {
            let center = UNUserNotificationCenter.current()
            notificationsUndecided = await center.notificationSettings().authorizationStatus == .notDetermined
            let interval = endsAt.timeIntervalSinceNow
            guard generation == scheduledGeneration, interval > 1 else { return }
            let request = UNNotificationRequest(
                identifier: Self.notificationID, content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
            )
            try? await center.add(request)
        }
    }

    /// Review L36: asks for notifications from the rest panel's line, then plans the running
    /// rest's end with the answer.
    func allowNotifications() {
        Task {
            let center = UNUserNotificationCenter.current()
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            notificationsUndecided = await center.notificationSettings().authorizationStatus == .notDetermined
            scheduleNotification()
        }
    }

    /// One Live Activity per rest stretch: started with a rest, updated by every change while it
    /// is still live (−15 s / +15 s, a new rest before it was retired). Its stale date is the
    /// rest's end, so the widget shows "Rest over" without a wake; `retireFinishedActivity` then
    /// lets it go a few minutes later (live review K-7), and the next rest starts a fresh one.
    private func updateActivity() {
        guard let timer else { return }
        let state = RestActivityAttributes.ContentState(
            startedAt: timer.startedAt, endsAt: timer.endsAt,
            exerciseName: next?.exerciseName ?? "", nextSet: next?.nextSet ?? ""
        )
        let content = ActivityContent(state: state, staleDate: timer.endsAt)
        let dayID = timer.dayID
        let activities = Activity<RestActivityAttributes>.activities
        if let activity = activities.first(where: { $0.attributes.dayID == dayID && Self.isLive($0) }) {
            enqueueActivity { await activity.update(content) }
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled, !timer.isFinished(at: Date()) else { return }
        for other in activities {
            enqueueActivity { await other.end(nil, dismissalPolicy: .immediate) }
        }
        do {
            _ = try Activity<RestActivityAttributes>.request(
                attributes: RestActivityAttributes(dayID: dayID, themeRawValue: ThemeRuntime.theme.rawValue),
                content: content, pushType: nil
            )
        } catch {
            Self.log.error("Rest Live Activity could not start: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Live review K-7: once the rest is over, its Live Activity ends and stays on "Rest over"
    /// for `restOverLinger` after the rest's end, then goes. Runs at the end signal, on Skip and
    /// whenever the app comes back to the front (a rest that ended in the background).
    private func retireFinishedActivity(now: Date = Date()) {
        guard let timer, timer.isFinished(at: now) else { return }
        let dismissAt = min(timer.endsAt, now).addingTimeInterval(Self.restOverLinger)
        let policy: ActivityUIDismissalPolicy = dismissAt <= now ? .immediate : .after(dismissAt)
        for activity in Activity<RestActivityAttributes>.activities
        where activity.attributes.dayID == timer.dayID && Self.isLive(activity) {
            enqueueActivity { await activity.end(nil, dismissalPolicy: policy) }
        }
    }

    /// Still on screen and changeable: running, or past its stale date ("Rest over"), which iOS
    /// reports as `.stale` once the rest's end has passed.
    private static func isLive(_ activity: Activity<RestActivityAttributes>) -> Bool {
        activity.activityState == .active || activity.activityState == .stale
    }

    /// Runs Live Activity calls strictly in order (live review K-7).
    private func enqueueActivity(_ operation: @escaping () async -> Void) {
        let previous = activityTask
        activityTask = Task {
            await previous?.value
            await operation()
        }
    }
}

/// Live review K-6: iOS doesn't show a local notification while the app is in front. The rest's
/// own in-app signal (vibration and tone, `playEndSignal`) covers an active and an inactive app;
/// while it is inactive (Control Center, a call banner) the notification adds its banner, without
/// a second sound.
///
/// Both callbacks run on the main actor. UIKit calls them through completion handlers and, for a
/// tapped notification, goes on to update the app's snapshot and scene state on the thread the
/// handler is called on. A nonisolated `async` method finishes on a background thread, so tapping
/// a notification while the app was in the background stopped the app ("Call must be made on main
/// thread"). Isolating the methods makes the handler come back on the main thread.
private final class RestNotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    @MainActor
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        // Issue #840: a reminder that the install runs out has no in-app signal, so it always shows.
        if InstallExpiryReminders.identifiers.contains(notification.request.identifier) {
            return [.banner, .list, .sound]
        }
        // Issue #928: a low battery waits quietly in Notification Center, also with the app in front.
        if DeviceBatteryAlerts.isBatteryAlert(notification.request.identifier) {
            return [.list]
        }
        return UIApplication.shared.applicationState == .active ? [] : [.banner, .list]
    }

    /// Tapping a notification only brings the app to the front; nothing to route.
    @MainActor
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {}
}
