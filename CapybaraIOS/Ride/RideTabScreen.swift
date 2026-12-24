import SwiftUI
import SwiftData
import CapybaraTraining

/// The Ride tab (issue #464, mockup "1 · Bike tab"), top to bottom: the title (the tab header
/// shared with Today, issue #572; the power profile lives in Progress › Bike), the paired devices with
/// "Devices ›", "Ride free", the three library rides ridden most (issue #1094, `RideLibraryPicks`)
/// and "All ›" to the whole library with its search, category chips and sort button, and the
/// latest rides with "All ›" to the list of every ride (#483; History shows blocks only).
///
/// "Ride free" and "Start" on a library ride create a cycling day for today (`RideTabStart`:
/// in the running block, else in the "Free rides" container) and open its live route on this
/// tab's path, ready to start (issue #485). A minimized other session is only ended after the
/// same take-over prompt the plan's rides use.
struct RideTabScreen: View {
    @Environment(AppRouter.self) private var router
    @Environment(SensorHub.self) private var sensors
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [AthleteProfile]
    @Query private var days: [TrainingDay]
    @Query private var activities: [ExternalActivity]
    @AppStorage(ActiveWorkoutState.storageKey) private var workoutStateRaw = ""
    @Environment(TrainingBackupController.self) private var trainingBackup: TrainingBackupController?

    /// The day whose session holds the stopwatch, for the take-over prompt.
    private var stopwatchHolder: TrainingDay? {
        let holderID = ActiveWorkoutState.decode(workoutStateRaw)?.dayId
        return days.first { $0.id == holderID }
    }
    @Environment(\.scenePhase) private var scenePhase

    /// A start waiting for the take-over prompt.
    @State private var pendingStart: PendingStart?
    /// Issue #1112: the take-over couldn't end the other ride.
    @State private var showsTakeOverFailure = false
    /// Whether this screen keeps the paired devices connected (issue #485) — while it is on
    /// screen and the app is in the foreground.
    @State private var holdsLinks = false
    @State private var isVisible = false
    /// DEBUG `-openImportedRide` and `-openAllRides` fire once per launch, not on every return
    /// to the tab.
    @State private var didOpenImportedRide = false

    private struct PendingStart: Identifiable {
        let id = UUID()
        let template: RideTemplate?
        let scaling: DailyScaling
    }

    private var profile: AthleteProfile? { profiles.ownProfile }

    private var templates: [RideTemplate] {
        RideLibrary.templates + (profile?.customRideTemplates ?? [])
    }

    /// Issue #1094: the three library rides the own profile rode most, filled up by name.
    private var libraryPicks: [RideTemplate] {
        RideLibraryPicks.mostRidden(
            templates, custom: profile?.customRideTemplates ?? [], usage: RideLibraryPicks.usage(days: days)
        )
    }

    /// The latest rides of the own profile, trained or imported (issue #592), newest first.
    private var recentRides: [RideEntry] {
        Array(RideEntry.rides(days: days, activities: activities, profileID: profile?.id).prefix(3))
    }

    var body: some View {
        ScrollView {
            // Issue #957: sections 32 pt apart, the header block tighter.
            VStack(alignment: .leading, spacing: CapyTheme.sectionGap) {
                VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                    CapyTabHeader(title: "Ride")
                    deviceRow
                    freeRideButton
                }
                librarySection
                recentSection
            }
            .padding(.top, CapyTheme.space12)
            // Issue #572: the same side margin as Today, Plan and Progress, so the headers line up.
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
        // Issue #484: a ride left running (also across a relaunch) has a way back from here too,
        // the resume bar every tab's first page carries (issue #1097).
        // Issue #572: Today's header, no bar on the tab root; the power profile sits in Progress › Bike.
        .navigationTitle("Ride")
        .toolbarVisibility(.hidden, for: .navigationBar)
        .navigationDestination(for: RideRoute.self) { route in
            destination(route)
        }
        .alert(
            "Start this session anyway?",
            isPresented: Binding(get: { pendingStart != nil }, set: { if !$0 { pendingStart = nil } }),
            presenting: pendingStart
        ) { pending in
            Button(String(localized: "Start — end the other session's timer"), role: .destructive) {
                // Nothing is taken from the other session unless the new ride can open.
                guard canStart else { return }
                // Issue #1058: a ride that held the stopwatch is saved as ridden; one that ran under
                // a minute goes back to planned (review R-11, #677). A strength day keeps its time.
                let outcome = SessionCoordinator(recordings: sensors, context: modelContext)
                    .displaceForNewRide(now: Date())
                // The other ride couldn't be saved: it keeps the stopwatch, nothing starts, and
                // the rider is told (issue #1112).
                guard outcome != .saveFailed else {
                    // After the take-over alert's own dismissal (an alert over a closing one gets lost).
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(400))
                        showsTakeOverFailure = true
                    }
                    return
                }
                if outcome == .savedRide { trainingBackup?.sessionEnded() }
                start(pending.template, scaling: pending.scaling)
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: { _ in
            RideTakeOver.message(holder: stopwatchHolder, stopwatch: ActiveWorkoutState.decode(workoutStateRaw))
        }
        .modifier(RideTakeOverFailureAlert(isPresented: $showsTakeOverFailure))
        // Issue #485: the paired devices connect here already, so the row shows them green
        // before a ride starts.
        .onAppear {
            isVisible = true
            setLinkHold(scenePhase == .active)
            openImportedRideIfRequested()
        }
        .onDisappear {
            isVisible = false
            setLinkHold(false)
        }
        .onChange(of: scenePhase) { _, phase in setLinkHold(isVisible && phase == .active) }
        // A ride that was opened but never got going (or was thrown away) doesn't stay behind.
        .task {
            guard (try? await Task.sleep(for: .seconds(1))) != nil, router.workoutRoute == nil else { return }
            RideTabStart.removeAbandoned(
                days, stopwatchDayID: ActiveWorkoutState.decode(workoutStateRaw)?.dayId, context: modelContext
            )
        }
    }

    /// DEBUG `-openImportedRide` (with `-seedDemoData`): the newest imported ride's page, once.
    /// DEBUG `-openAllRides`: "All rides", once (the UI checks' search, issue #879).
    /// DEBUG `-openRideHistory`: the history of the newest ridden Capybara ride's unit, once (the UI
    /// checks' page swipe over the charts, issue #1045).
    private func openImportedRideIfRequested() {
        #if DEBUG
        guard !didOpenImportedRide, router.ridePath.isEmpty else { return }
        if CommandLine.arguments.contains("-openAllRides") {
            didOpenImportedRide = true
            router.ridePath.append(.allRides)
            return
        }
        if CommandLine.arguments.contains("-openRideHistory"),
           let key = days.filter({ $0.status == .completed })
               .sorted(by: { RideHistory.riddenAt($0) > RideHistory.riddenAt($1) })
               .lazy.compactMap({ RideHistory.key(of: $0) }).first {
            didOpenImportedRide = true
            router.ridePath.append(.history(key))
            return
        }
        guard CommandLine.arguments.contains("-openImportedRide"),
              let newest = activities.filter(\.sport.isCycling).max(by: { $0.startDate < $1.startDate })
        else { return }
        didOpenImportedRide = true
        router.ridePath.append(.activity(newest.id))
        #endif
    }

    /// Holds or lets go of the devices, once per change.
    private func setLinkHold(_ hold: Bool) {
        guard hold != holdsLinks else { return }
        holdsLinks = hold
        if hold {
            sensors.holdLinks()
        } else {
            sensors.releaseLinks()
        }
    }

    // MARK: - Destinations

    @ViewBuilder
    private func destination(_ route: RideRoute) -> some View {
        switch route {
        case .workout(let workout):
            SessionDestination(dayID: workout.dayID, readOnly: workout.readOnly)
        case .library:
            RideLibraryScreen()
        case .template(let id):
            if let template = RideLibrary.template(id: id, custom: profile?.customRideTemplates ?? []) {
                RideTemplateDetailScreen(
                    template: template,
                    onStart: { scaling in requestStart(template, scaling: scaling) },
                    historyKey: RideHistory.key(of: template, custom: profile?.customRideTemplates ?? [])
                )
            } else {
                CapyEmptyState.page("Ride not found", message: "It is no longer in the library.")
            }
        case .history(let key):
            // Issue #1094: a ride of the history opens on this tab's path; a trained one through
            // `openWorkout`, which keeps the router's session route in step (as All rides does).
            RideHistoryScreen(key: key) { route in
                if case .workout(let workout) = route {
                    router.openWorkout(dayID: workout.dayID, readOnly: true)
                } else {
                    router.ridePath.append(route)
                }
            }
        case .allRides:
            AllRidesScreen()
        case .devices:
            DevicesSettingsScreen()
        case .activity(let id):
            ImportedActivityScreen(activityID: id, opensRides: true)
        case .importActivities:
            ActivityImportScreen()
        }
    }

    // MARK: - Devices

    private var deviceRow: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space4) {
            CapyAdaptiveStack(spacing: CapyTheme.space8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: CapyTheme.space8) {
                        let roles = PairedSensors.Role.allCases.filter { sensors.paired[$0] != nil }
                        if roles.isEmpty, sensors.paired.shifting == nil {
                            Text("No devices paired")
                                .font(.capyCaption)
                                .foregroundStyle(CapyTheme.muted)
                        }
                        ForEach(roles, id: \.self) { role in
                            DeviceBatteryChip(kind: .role(role))
                        }
                        if sensors.paired.shifting != nil {
                            DeviceBatteryChip(kind: .shifting)
                        }
                    }
                }
                NavigationLink(value: RideRoute.devices) {
                    HStack(spacing: 2) {
                        Text("Devices")
                        CapyLinkMark()
                    }
                    .font(.capyCaption.weight(.semibold))
                    .foregroundStyle(CapyTheme.accentText)
                }
            }
            // Review L1, #896: Bluetooth off or not allowed, or a device that needs pairing again.
            DeviceProblemLabel()
        }
        .padding(.top, CapyTheme.space8)
    }

    // MARK: - Free ride

    private var freeRideButton: some View {
        Button {
            requestStart(nil)
        } label: {
            // Issue #956: a card with the bike in the ride color and a small play circle, not
            // an accent fill.
            HStack(spacing: CapyTheme.space12) {
                Image(systemName: "bicycle")
                    // A symbol or label sized to its fixed frame, not to the text around it.
                    // swiftlint:disable:next fixed_font_size
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(CapyTheme.ride)
                    // Issue #1094: the bike is wider than 28 pt; a centred fixed frame let it
                    // reach 5 pt past the cards' text edge. It starts at that edge now.
                    .fixedSize()
                    .frame(minWidth: 28, alignment: .leading)
                // #1009: the title alone, the bike and the play circle say the rest.
                Text("Ride free")
                    .font(.capyCardTitle)
                    .foregroundStyle(CapyTheme.ink)
                Spacer(minLength: 0)
                Image(systemName: "play.fill")
                    // A symbol or label sized to its fixed frame, not to the text around it.
                    // swiftlint:disable:next fixed_font_size
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(CapyTheme.accentText)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(CapyTheme.tint))
            }
            .padding(CapyTheme.cardPadding)
            .frame(maxWidth: .infinity)
            .capyRimSurface()
            .contentShape(RoundedRectangle(cornerRadius: CapyTheme.radiusCard, style: .continuous))
        }
        .buttonStyle(.capyPress)
        .accessibilityHint(Text("No plan, no fixed end. Set ERG watts or resistance as you go."))
        .disabled(profile == nil)
    }

    // MARK: - Library

    private var librarySection: some View {
        VStack(alignment: .leading, spacing: CapyTheme.sectionTitleGap) {
            sectionHeader(String(localized: "Library"), link: String(localized: "All")) {
                router.ridePath.append(.library)
            }
            // Issue #1094: the rides ridden most, no search or filter; those sit behind "All".
            CapyRowGroup {
                ForEach(Array(libraryPicks.enumerated()), id: \.element.id) { index, template in
                    if index > 0 { CapyRowDivider() }
                    NavigationLink(value: RideRoute.template(template.id)) {
                        RideLibraryRow(template: template, showsChevron: true)
                    }
                    .buttonStyle(.capyPress)
                }
            }
        }
    }

    // MARK: - Recent rides

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: CapyTheme.sectionTitleGap) {
            sectionHeader(String(localized: "Recent rides"), link: String(localized: "All")) {
                router.ridePath.append(.allRides)
            }
            if recentRides.isEmpty {
                CapyEmptyState.row("Your rides appear here.", systemImage: "bicycle", framed: true)
            } else {
                // Issue #957: the recent rides share one card.
                CapyRowGroup {
                    ForEach(Array(recentRides.enumerated()), id: \.element.id) { index, ride in
                        if index > 0 { CapyRowDivider() }
                        RideEntryRow(entry: ride)
                    }
                }
            }
        }
    }

    private func sectionHeader(_ title: String, link: String, action: @escaping () -> Void) -> some View {
        CapySectionHeader(title: title, link: link, action: action)
    }

    // MARK: - Starting

    /// Asks first when another session holds the stopwatch, else starts.
    private func requestStart(_ template: RideTemplate?, scaling: DailyScaling = DailyScaling()) {
        if ActiveWorkoutState.decode(workoutStateRaw) != nil {
            pendingStart = PendingStart(template: template, scaling: scaling)
        } else {
            start(template, scaling: scaling)
        }
    }

    /// A new ride needs the athlete's profile. A session page still open on another tab is no
    /// reason to refuse (review 22): `openWorkout` closes a finished one, and a running one holds
    /// the stopwatch, which `requestStart` asks about first.
    private var canStart: Bool { profile != nil }

    /// Creates today's ride and opens its live route as the tab's only level.
    private func start(_ template: RideTemplate?, scaling: DailyScaling) {
        guard canStart, let profile else { return }
        let day = RideTabStart.makeRide(
            template: template, scaling: scaling, freeRideName: String(localized: "Free ride"),
            profile: profile, context: modelContext
        )
        router.ridePath = []
        router.openWorkout(dayID: day.id)
    }
}
