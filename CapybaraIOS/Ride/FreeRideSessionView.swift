import SwiftUI
import SwiftData
import CapybaraTraining

/// The live free ride (issue #464, mockup "2 · Free ride (live)"): the ride time counting up
/// with no fixed end, the power, heart-rate and cadence cards (#466), a quiet control bar for
/// the trainer (ERG | Free with the target watts or the resistance and ±), and Pause / Finish;
/// the bar's menu only discards the ride (issue #1094).
/// One screen; only a screen too short for all cards scrolls (#484).
///
/// Time comes from the shared stopwatch slot like a planned ride; the trainer settings live in
/// `ActiveRideState.freeRide`, which the sensor hub steers from (also with the screen locked).
/// Every change is logged there and becomes the day's segments when the ride is saved.
///
/// Issue #485: before the start the screen is "ready" — the devices connect, the clock stands at
/// 0:00 and the trainer settings can be chosen, but nothing is recorded or steered until
/// "Start ride" (`onStart`). The settings chosen while ready stay with the hosting screen
/// (`readySettings`, issue #677) and only reach the shared ride state with the start.
struct FreeRideSessionView: View {
    let day: TrainingDay
    /// The ride hasn't started yet.
    var isReady = false
    /// The settings chosen before the start; nil until one is changed. Kept by the host, which
    /// starts the ride with them.
    @Binding var readySettings: FreeRide.Settings?
    /// Starts the ride from the ready screen.
    var onStart: () -> Void = {}
    /// Opens the summary sheet; the flag says whether the ride was running when it ended.
    let onEnd: (_ resumeOnCancel: Bool) -> Void

    /// The ERG watts the next free ride starts at.
    static let lastErgWattsKey = "freeRideLastErgWatts"

    @AppStorage(ActiveWorkoutState.storageKey) private var workoutStateRaw = ""
    @AppStorage(ActiveRideState.storageKey) private var rideStateRaw = ""
    @AppStorage(FreeRideSessionView.lastErgWattsKey) private var lastErgWatts = 0

    @ScaledMetric(relativeTo: .largeTitle) private var heroSize: CGFloat = RideTypography.heroSize
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(SensorHub.self) private var sensors
    @Environment(\.scenePhase) private var scenePhase
    @Query private var profiles: [AthleteProfile]
    @State private var showDiscardConfirmation = false
    @State private var trackers: [TargetCorridor.Metric: CorridorTracker] = [:]
    /// The targets the trackers were built for; a change rebuilds them.
    @State private var trackedTargets: [TargetCorridor.Range?] = []
    /// Issue #958: when the one warning off target is due.
    @State private var rideCues = RideCueSchedule()
    /// Issue #1054: the rider pulled the cards to hide the ride's controls.
    @State private var controlsHidden = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverOn
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControlOn

    private var state: ActiveWorkoutState? {
        guard let state = ActiveWorkoutState.decode(workoutStateRaw), state.dayId == day.id else { return nil }
        return state
    }

    private var isPaused: Bool { state?.isRunning != true }

    private var profile: PowerProfile? {
        day.rideScaling?.profile ?? profiles.ownProfile?.powerProfile
    }

    /// The ride's settings: the stored ones once it runs, before the start the ones chosen on
    /// this screen; the start values when there are none yet.
    private var settings: FreeRide.Settings {
        let chosen = isReady ? readySettings : ActiveRideState.freeRide(in: rideStateRaw, forDayID: day.id)
        return chosen ?? FreeRide.start(profile: profile, lastErgWatts: lastErgWatts)
    }

    private var hasTrainer: Bool { sensors.paired[.trainer] != nil }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = state?.elapsed(at: context.date) ?? 0
            let current = settings
            // Issue #1054: a free ride has no end of its own, so only the start and a pause
            // bring the controls back by themselves.
            let parts = RideScreenChrome.visibleParts(
                controlsHidden: controlsHidden, isReady: isReady, isFinished: false,
                isPaused: isPaused, assistiveAccess: voiceOverOn || switchControlOn
            )
            // Issue #484: too tall for the screen, the cards scroll under the pinned controls.
            // Issue #1144: with room to spare the graphs grow instead.
            VStack(spacing: CapyTheme.rowGap) {
                RideDeviceRow(showsRings: parts.contains(.deviceRings))
                timeCard(elapsed: elapsed)
                    .fixedSize(horizontal: false, vertical: true)
                metricCards(current, second: Int(elapsed))
            }
            .padding(.horizontal, CapyTheme.screenMargin)
            // The last card clears the soft edge above the controls (issue #1098).
            .padding(.bottom, CapySoftEdge.height)
            .modifier(RideFillingCards())
            // Issue #1054: a pull far past the cards' edge hides or shows the controls.
            .rideControlsPull(
                controlsHidden: $controlsHidden,
                canToggle: !isReady && !isPaused && !voiceOverOn && !switchControlOn
            )
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: CapyTheme.rowGap) {
                    // Issue #1144: the trainer's bar stays when Pause and Finish are put away.
                    if parts.contains(.bottomField) {
                        controlBar(current)
                    }
                    if parts.contains(.actions) {
                        Group {
                            if isReady {
                                PrimaryTintButton(
                                    title: "Start ride", systemImage: "play.fill", expands: true, action: onStart
                                )
                            } else {
                                actionRow
                            }
                        }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, CapyTheme.screenMargin)
                .padding(.vertical, CapyTheme.space8)
                .background(CapyTheme.background)
                // Issue #1098: the cards fade into the ground above the controls.
                .capySoftEdge()
                .animation(CapyTheme.Motion.move(reduceMotion: reduceMotion), value: parts.contains(.actions))
            }
            .toolbarVisibility(parts.contains(.navigationBar) ? .visible : .hidden, for: .navigationBar)
            .onChange(of: context.date) { _, date in tick(at: date, settings: current) }
            .onChange(of: Int(elapsed) / 10) { _, _ in markSeenRunning() }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .rideBackGuard(isActive: !isReady)
        .toolbar {
            // Before the start there is nothing to end; Back leaves without a ride.
            if !isReady {
                ToolbarItem(placement: .topBarTrailing) {
                    endMenu
                }
            }
        }
        .onAppear {
            // Issue #897: the screen stays on only while the ride runs.
            keepScreenAwake()
            sensors.hold(dayID: day.id, clock: state, segments: [])
            sensors.steerNow()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            sensors.release(dayID: day.id)
        }
        .onChange(of: workoutStateRaw) { _, _ in
            sensors.updateClock(state)
            keepScreenAwake()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                // Issue #480: catch the recording up and restart the corridors from the current
                // values instead of averaging in readings from before the break.
                sensors.didBecomeActive()
                trackedTargets = []
                feedTrackers(at: Date(), settings: settings)
            } else if phase == .background {
                // Issue #897: a ride that doesn't run lets its devices go after a while.
                sensors.didEnterBackground()
            } else {
                sensors.saveRecording()
            }
        }
    }

    /// Issue #897: the screen's automatic lock is off only while the ride's stopwatch runs.
    private func keepScreenAwake() {
        UIApplication.shared.isIdleTimerDisabled =
            RideDeviceRest.keepsScreenAwake(isRunning: state?.isRunning == true)
    }

    /// Issue #1094: "Finish" is the button beside "Pause", so the menu only throws the ride away.
    private var endMenu: some View {
        Menu {
            Button(role: .destructive) {
                showDiscardConfirmation = true
            } label: {
                Label("Discard ride", systemImage: "xmark.circle")
            }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
        // Issue #1098: the question hangs on the menu that asked it.
        .confirmationDialog(
            String(localized: "Discard this ride?"),
            isPresented: $showDiscardConfirmation,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Discard ride"), role: .destructive) {
                CapyHaptics.play(.deleteConfirmed)
                discard()
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text("The ride time and its recording are thrown away.")
        }
    }

    // MARK: - Time

    private var timeTitle: String {
        if isReady { return String(localized: "Ride time · ready") }
        // Issue #1094: a running clock says it runs; only a pause is worth a word.
        return isPaused ? String(localized: "Ride time · paused") : String(localized: "Ride time")
    }

    private func timeCard(elapsed: TimeInterval) -> some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space4) {
                Text(timeTitle)
                    .font(.capyLabel)
                    .foregroundStyle(CapyTheme.muted)
                Text(IOSFormat.stopwatch(elapsed))
                    .font(.capyHero(size: heroSize))
                    .foregroundStyle(CapyTheme.ink)
                    .capyNumericText()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if isReady {
                    Text("Start when you're ready")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Metric cards

    /// The ERG target with the same tolerance as a planned one-value target (issue #836: ±5 %,
    /// at least ±5 W); nil in Free mode.
    private func powerTarget(_ settings: FreeRide.Settings) -> TargetCorridor.Range? {
        settings.ergTarget.map { TargetCorridor.Range(Double($0), Double($0)).displayed(for: .power) }
    }

    private func metricCards(_ settings: FreeRide.Settings, second: Int) -> some View {
        let recording = sensors.recording(for: day.id)
        let isHolding = settings.ergTarget != nil && sensors.trainerStatus == .erg
        // Issue #932: the graphs grow with the ride; its ERG settings are the steps behind them.
        let span = RideCardGraph.freeRideSpan(elapsed: second)
        let steps = RideCardGraph.freeRideSteps(settings, elapsed: second)
        let powerZones = TrainingZones.powerZones(profile: profile)
        let heartRateZones = TrainingZones.heartRateZones(profile: profile)
        return VStack(spacing: CapyTheme.rowGap) {
            card(
                .power, target: powerTarget(settings), zones: powerZones,
                graph: .columns(RideColumnGraphModel(
                    metric: .power, values: recording.power, elapsed: second, span: span,
                    steps: steps, zones: powerZones
                )),
                targetText: settings.ergTarget.map { "\($0)" },
                inTargetText: isHolding ? String(localized: "Holding") : nil
            )
            card(
                .heartRate, target: nil, zones: heartRateZones,
                graph: .columns(RideColumnGraphModel(
                    metric: .heartRate, values: recording.heartRate, elapsed: second, span: span,
                    steps: steps, zones: heartRateZones
                )),
                noTargetText: heartRateShare
            )
            cadenceCard(settings, values: recording.cadence, second: second)
        }
    }

    private func card(
        _ metric: TargetCorridor.Metric, target: TargetCorridor.Range?,
        zones: [TrainingZones.Zone], graph: RideCardGraphModel, targetText: String? = nil,
        inTargetText: String? = nil, noTargetText: String? = nil
    ) -> some View {
        let tracker = trackers[metric]
        let value = tracker?.displayedValue
        return RideMetricCard(
            metric: metric,
            source: sensors.paired.isEmpty ? nil : sensors.value(metric).map { $0.source.title },
            target: target, targetText: targetText, value: value,
            state: value == nil && target == nil ? .noTarget : tracker?.state ?? .noSignal,
            zones: zones, zone: value.flatMap { value in zones.last { value >= $0.lower } },
            graph: graph,
            inTargetText: inTargetText, noTargetText: noTargetText, isPaused: isPaused && !isReady
        )
    }

    /// Cadence with the target's ± in the header (60–120 rpm, off below 60).
    private func cadenceCard(_ settings: FreeRide.Settings, values: [Int?], second: Int) -> some View {
        let tracker = trackers[.cadence]
        let value = tracker?.displayedValue
        let target = settings.cadenceCorridor
        return RideMetricCard(
            metric: .cadence,
            source: sensors.paired.isEmpty ? nil : sensors.value(.cadence).map { $0.source.title },
            target: target, targetText: target == nil ? String(localized: "off") : nil, value: value,
            state: value == nil && target == nil ? .noTarget : tracker?.state ?? .noSignal,
            graph: .spread(RideSpreadGraphModel(
                spread: RideCardGraph.cadenceSpread(
                    values, window: RideCardGraph.freeRideSpreadWindow(elapsed: second), anchor: 0, target: target
                ),
                target: target, value: value, window: String(localized: "last 10 min")
            )),
            isPaused: isPaused && !isReady,
            onAdjust: { increase in updateSettings { $0.stepCadence(up: increase) } },
            accessory: {
                HStack(spacing: CapyTheme.space4) {
                    smallStep("minus", label: String(localized: "Lower target cadence")) {
                        updateSettings { $0.stepCadence(up: false) }
                    }
                    .disabled(settings.cadenceTarget == nil)
                    smallStep("plus", label: String(localized: "Raise target cadence")) {
                        updateSettings { $0.stepCadence(up: true) }
                    }
                    .disabled(settings.cadenceTarget == FreeRide.cadenceRange.upperBound)
                }
            }
        )
    }

    private func smallStep(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                // A symbol or label sized to its fixed frame, not to the text around it.
                // swiftlint:disable:next fixed_font_size
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 32, height: 32)
                .background(Circle().fill(CapyTheme.surfaceRaised))
                // Review L40: a slightly larger circle, and the full 44 pt to hit with a sweaty finger.
                .frame(width: CapyTheme.minTarget, height: CapyTheme.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.capyPress)
        .foregroundStyle(CapyTheme.ink)
        .accessibilityLabel(Text(label))
    }

    /// "82 % LTHR", of the value the zones come from (issue #847); nil without an LTHR or
    /// maximum heart rate.
    private var heartRateShare: String? {
        trackers[.heartRate]?.displayedValue.flatMap { RideZoneStyle.heartRateShareText($0, profile: profile) }
    }

    // MARK: - Control bar

    /// The trainer's setting, kept in the background: ERG | Free, the value with its hint, ±.
    private func controlBar(_ settings: FreeRide.Settings) -> some View {
        let mode = settings.current.mode
        return CapyAdaptiveStack(stackedSpacing: CapyTheme.space8) {
            modeToggle(mode)
            HStack(spacing: CapyTheme.space12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(mode == .erg ? String(localized: "ERG target") : String(localized: "Resistance"))
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                    ValueUnitText(
                        mode == .erg ? "\(settings.current.ergWatts)" : "\(settings.current.resistancePercent)",
                        unit: mode == .erg ? "W" : "%"
                    )
                    .capyNumericText()
                    Text(controlHint(settings))
                        .font(.capyMicro)
                        .foregroundStyle(CapyTheme.muted)
                        .capySingleLine(wrapsTo: 2)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                stepper(up: false, settings: settings)
                stepper(up: true, settings: settings)
            }
        }
        .padding(.horizontal, CapyTheme.cardPadding)
        .padding(.vertical, CapyTheme.space12)
        .capyCardBackground(CapyTheme.surface)
        .environment(\.capyInsideCard, true)
        .opacity(hasTrainer ? 1 : 0.5)
        .disabled(!hasTrainer)
    }

    private func controlHint(_ settings: FreeRide.Settings) -> String {
        guard hasTrainer else { return String(localized: "No trainer paired") }
        switch settings.current.mode {
        case .erg:
            let share = FreeRide.shareOfFTP(settings.current.ergWatts, profile: profile)
            return share.map { String(localized: "\($0) % FTP · hold for 25 W") }
                ?? String(localized: "Hold for 25 W")
        case .free:
            return String(localized: "You set the watts")
        }
    }

    private func modeToggle(_ mode: RideSegment.Mode) -> some View {
        RideModeControl(mode: mode, height: 40) { setMode($0) }
    }

    /// ± for the value in use. A tap moves 5 W (or 5 %), a long press 25 W in ERG.
    private func stepper(up increase: Bool, settings: FreeRide.Settings) -> some View {
        let atLimit: Bool = switch settings.current.mode {
        case .erg:
            increase ? settings.current.ergWatts >= FreeRide.ergRange.upperBound
                : settings.current.ergWatts <= FreeRide.ergRange.lowerBound
        case .free:
            increase ? settings.current.resistancePercent >= FreeRide.resistanceRange.upperBound
                : settings.current.resistancePercent <= FreeRide.resistanceRange.lowerBound
        }
        return Image(systemName: increase ? "plus" : "minus")
            // A symbol or label sized to its fixed frame, not to the text around it.
            // swiftlint:disable:next fixed_font_size
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(atLimit ? CapyTheme.faint : CapyTheme.ink)
            .frame(width: CapyTheme.minTarget, height: CapyTheme.minTarget)
            .background(Circle().fill(CapyTheme.surfaceRaised))
            .contentShape(Circle())
            .onTapGesture { step(up: increase, long: false) }
            .onLongPressGesture(minimumDuration: 0.45) { step(up: increase, long: true) }
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(Text(increase ? String(localized: "Increase") : String(localized: "Decrease")))
            .accessibilityAction { step(up: increase, long: false) }
            // Review L40: the long press's bigger step, by name.
            .accessibilityAction(named: increase ? Text("Big step up") : Text("Big step down")) {
                step(up: increase, long: true)
            }
            .capyHaptic(.formStep, trigger: settings.current)
    }

    // MARK: - Settings

    private var rideElapsed: TimeInterval { state?.elapsed(at: Date()) ?? 0 }

    /// Writes a change of the settings and steers the trainer right away.
    private func updateSettings(_ change: (inout FreeRide.Settings) -> Void) {
        var settings = self.settings
        change(&settings)
        if settings.current.mode == .erg { lastErgWatts = settings.current.ergWatts }
        // Issue #677: before the start the choice stays with the screen. The shared ride state
        // may still hold the timeline of another, paused ride, and nothing is steered yet.
        guard !isReady else {
            readySettings = settings
            return
        }
        flow.updateRideState(dayID: day.id) { $0.freeRide = settings }
        sensors.steerNow()
    }

    private func setMode(_ mode: RideSegment.Mode) {
        let elapsed = rideElapsed
        updateSettings { $0.setMode(mode, at: elapsed) }
    }

    private func step(up increase: Bool, long: Bool) {
        guard hasTrainer else { return }
        let elapsed = rideElapsed
        updateSettings { $0.step(up: increase, long: long, at: elapsed) }
    }

    // MARK: - Ticks

    private func tick(at date: Date, settings: FreeRide.Settings) {
        feedTrackers(at: date, settings: settings)
        playCue(at: date)
        sensors.screenTick()
    }

    private func feedTrackers(at date: Date, settings: FreeRide.Settings) {
        let targets = [powerTarget(settings), nil, settings.cadenceCorridor]
        if targets != trackedTargets {
            // The hub already averages the last seconds (issues #481, #836).
            trackers = [
                .power: CorridorTracker(metric: .power, range: targets[0], smoothingWindow: 0),
                .heartRate: CorridorTracker(metric: .heartRate, range: nil, smoothingWindow: 0),
                .cadence: CorridorTracker(metric: .cadence, range: targets[2], smoothingWindow: 0)
            ]
            trackedTargets = targets
        }
        for metric in TargetCorridor.Metric.allCases {
            trackers[metric]?.record(sensors.average(metric)?.value, at: date)
        }
    }
}

// MARK: - Touch cues (issue #958)

extension FreeRideSessionView {
    /// A free ride has no segments; its one cue is the warning after the ERG target or the
    /// cadence target has been missed for a while (`RideCueSchedule`).
    private func playCue(at date: Date) {
        let cue = rideCues.cue(
            at: state?.elapsed(at: date) ?? 0, isRunning: !isReady && !isPaused,
            corridors: RideCueSchedule.watchedCorridors(trackers)
        )
        if let cue { CapyHaptics.play(CapyHaptics.moment(for: cue)) }
    }
}

// MARK: - Actions

extension FreeRideSessionView {
    private var actionRow: some View {
        HStack(spacing: CapyTheme.rowGap) {
            RideActionButton(
                title: isPaused ? String(localized: "Resume") : String(localized: "Pause"),
                systemImage: isPaused ? "play.fill" : "pause.fill",
                action: togglePause
            )
            RideActionButton(title: String(localized: "Finish"), systemImage: "checkmark", action: end)
        }
    }

    /// What the ride does to the stopwatch slot and the ride state lives in the package
    /// (`SessionCoordinator`, issue #676), where the session walk plays it.
    private var flow: SessionCoordinator {
        SessionCoordinator(
            slots: BoundSessionSlots(workout: $workoutStateRaw, ride: $rideStateRaw),
            recordings: sensors, context: modelContext
        )
    }

    private func togglePause() {
        flow.toggleRidePause(dayID: day.id, now: Date())
    }

    /// Ending freezes the clock first, so the summary and the ride time agree.
    private func end() {
        let wasRunning = flow.pauseRideForEnd(dayID: day.id, now: Date())
        sensors.saveRecording()
        onEnd(wasRunning)
    }

    private func markSeenRunning() {
        flow.markRideSeenRunning(dayID: day.id, now: Date())
    }

    /// Throws the ride away: frees the stopwatch slot and the ride state, drops the recording,
    /// and leaves; the day, which only existed for this ride, goes once the screen is gone.
    private func discard() {
        let dayID = day.id
        flow.discardRide(day)
        dismiss()
        RideTabCleanup.removeLater(dayID: dayID, context: modelContext)
    }
}

/// Deletes a thrown-away Ride-tab ride (issue #464) once its screens are gone, so no view reads
/// a deleted day.
enum RideTabCleanup {
    @MainActor
    static func removeLater(dayID: UUID, context: ModelContext) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            let days = (try? context.fetch(FetchDescriptor<TrainingDay>())) ?? []
            let stopwatch = ActiveWorkoutState.decode(
                UserDefaults.standard.string(forKey: ActiveWorkoutState.storageKey) ?? ""
            )?.dayId
            RideTabStart.removeAbandoned(days.filter { $0.id == dayID }, stopwatchDayID: stopwatch, context: context)
        }
    }
}
