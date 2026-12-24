import SwiftUI
import SwiftData
import CapybaraTraining

/// The standalone training app for strength athletes: plans and logs training blocks entirely
/// on-device. No account, no sync, no external services; data leaves the device only on the
/// athlete's say-so (see CLAUDE.md), such as the backup folder they chose (issue #558).
@main
struct CapybaraIOSApp: App {
    /// Issue #894: the store failed to open; cleared when "Try again" opens it.
    @State private var storeFailed: Bool
    /// Issue #954: the color scheme. Created with the app, so the colors resolve against the
    /// athlete's scheme from the first frame (DEBUG: `-appearanceTheme <name>`).
    @State private var themeStore = ThemeStore()

    init() {
        _storeFailed = State(initialValue: PersistenceController.shared.storageError != nil)
        guard PersistenceController.shared.storageError == nil else { return }
        Self.prepareStore()
    }

    /// What the launch does with an opened store: the profile, the catalog, the one-time fixes,
    /// the starter block and a ride iOS ended. Also after the error screen's "Try again".
    private static func prepareStore() {
        let context = PersistenceController.shared.container.mainContext
        #if DEBUG
        DemoSeed.seedIfRequested(context: context)
        DemoSeed.missLastSessionIfRequested(context: context)
        // The demo builds its own self-contained scenario; seeding the real catalog on top of it
        // would only add duplicate main lifts.
        let demoMode = CommandLine.arguments.contains("-seedDemoData")
        #else
        let demoMode = false
        #endif
        // Fetched ONCE, before `ensureProfile` creates one.
        let profileCount = try? context.fetchCount(FetchDescriptor<AthleteProfile>())
        Self.ensureProfile(context: context, existingCount: profileCount)
        if !demoMode {
            ExerciseCatalog.seedDefaults(context: context)
            OneTimeDataFixes.runPending(context: context)
            Self.seedStarterBlockIfNeeded(context: context)
        }
        Self.resumeRideIfNeeded(context: context)
        // Issue #840: also when iOS launches the app in the background (a sensor, a refresh).
        RestTimerController.installNotificationDelegate()
        Task { await InstallExpiryReminderScheduler.refresh() }
        Task.detached(priority: .background) { InboxCopies.removeStale() }
    }

    /// Review R-8: a ride whose stopwatch still runs was ended by iOS, not by the rider. Its
    /// devices and recording are picked up right at launch, before any screen exists — also when
    /// iOS relaunches the app in the background because a sensor spoke (Bluetooth state
    /// restoration needs the central manager back during the launch).
    private static func resumeRideIfNeeded(context: ModelContext) {
        let day = SessionCoordinator(recordings: nil, context: context).rideToPickUpAtLaunch()
        // Issue #962: a ride Live Activity left from a ride iOS ended or one finished elsewhere
        // goes; the picked-up ride keeps its own, which the hub updates from here on.
        RideLiveActivityController.endStale(keeping: day?.id)
        // Issue #1058: the call-back an ended app left goes, unless the app picks a ride up; a ride
        // that runs on sets it again, one let go takes it away. Issue #1112 (review CR12): the
        // application's state can't be read this early in the launch (it reads as active), so
        // any picked-up ride keeps it.
        SensorHub.shared.callBack.clearLeftOver(keepsPending: day != nil)
        guard let day else { return }
        // A free ride steers from its own settings, a planned one from its segments.
        SensorHub.shared.resumeRideAtLaunch(
            dayID: day.id, segments: day.isFreeRide ? [] : day.effectiveRideSegments
        )
    }

    /// Ensures a local `AthleteProfile` exists — creates one on first launch. Never runs
    /// when any profile already exists (seeded or previously created).
    private static func ensureProfile(context: ModelContext, existingCount: Int?) {
        guard FirstLaunchSeedGate.shouldSeed(existingCount: existingCount) else { return }
        let profile = AthleteProfile()
        profile.name = String(localized: "Athlete")
        context.insert(profile)
        context.saveChanges()
        // Review L32: a new install weighs in the region's unit; one chosen before stays.
        let defaults = UserDefaults.standard
        if defaults.string(forKey: WeightUnitPreference.unitStorageKey) == nil {
            let unit = UnitSystem.startingUnit(for: Locale.current.measurementSystem)
            defaults.set(unit.rawValue, forKey: WeightUnitPreference.unitStorageKey)
        }
    }

    /// The `UserDefaults` key the first-launch date is stashed under, so the starter block's
    /// schedule (day-after-install) stays stable even if this runs again before any block exists.
    private static let firstLaunchDateKey = "firstLaunchDate"

    /// Seeds the "Starter block" (issue #261) exactly once — gated on no `TrainingBlock` existing
    /// yet and on a write-once flag, so it never re-appears after the athlete deletes it or builds
    /// their own (review 28). Runs after `ExerciseCatalog.seedDefaults` since it resolves
    /// exercises by catalog key.
    private static func seedStarterBlockIfNeeded(context: ModelContext) {
        let blockCount = try? context.fetchCount(FetchDescriptor<TrainingBlock>())
        let defaults = UserDefaults.standard
        let seededKey = FirstLaunchSeedGate.starterBlockSeededKey
        if FirstLaunchSeedGate.marksStarterBlockSeeded(existingCount: blockCount, seeded: false) {
            defaults.set(true, forKey: seededKey)
        }
        guard FirstLaunchSeedGate.shouldSeedStarterBlock(
            existingCount: blockCount, seededBefore: defaults.bool(forKey: seededKey)
        ) else { return }
        let profiles = (try? context.fetch(FetchDescriptor<AthleteProfile>())) ?? []
        guard let profile = profiles.ownProfile else { return }
        let referenceDate: Date
        if let stored = defaults.object(forKey: firstLaunchDateKey) as? Date {
            referenceDate = stored
        } else {
            referenceDate = Date()
            defaults.set(referenceDate, forKey: firstLaunchDateKey)
        }
        let seeded = StarterBlockSeeder.seed(
            profile: profile, context: context, referenceDate: referenceDate,
            name: String(localized: "Starter block")
        )
        if FirstLaunchSeedGate.marksStarterBlockSeeded(existingCount: blockCount, seeded: seeded != nil) {
            defaults.set(true, forKey: seededKey)
        }
    }

    var body: some Scene {
        WindowGroup {
            if !storeFailed {
                // Issue #641: the icon's line draws itself over Today on a cold start. DEBUG:
                // `-skipIntro` (and every `-open…`/`-start…` argument) leaves it out.
                LaunchIntroHost {
                    RootTabView()
                }
                .environment(themeStore)
                // On the view, not the scene: after "Try again" it is the reopened store's.
                .modelContainer(PersistenceController.shared.container)
            } else {
                StorageErrorView(error: PersistenceController.shared.storageError) {
                    guard PersistenceController.retryOpening() else { return false }
                    Self.prepareStore()
                    storeFailed = false
                    return true
                }
            }
        }
    }
}
