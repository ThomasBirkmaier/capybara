import SwiftUI
import CapybaraTraining
import SwiftData

/// The live ride (issue #448, design spec `docs/design/ride-view.md` §2): the
/// running segment with its countdown, the power, heart-rate and cadence cards (#466, spec §11),
/// Pause and Skip. One screen; only a screen too short for all cards scrolls (#484).
///
/// Time comes from the shared stopwatch slot (`ActiveWorkoutState`), so minimizing pauses it and
/// the Start tab's peek bar brings the ride back exactly like a strength session. The segment
/// position is rebuilt every tick from the elapsed time and the stored skips (`RideTimeline`).
///
/// Issue #449: while the screen is up it holds the paired devices and the ride's recording
/// (`SensorHub`), and keeps the hub on the ride's stopwatch. Every tick feeds the newest values
/// into the corridors and advances the recording; the hub also advances it on every device
/// notification, so it keeps going with the screen locked.
///
/// Issue #450: the ERG | Free control overrides the segment's planned mode until the next
/// segment starts (stored in `ActiveRideState`); the hub steers the trainer from it.
///
/// Issue #485: before the start the screen is "ready" — the devices connect and show their
/// values, the clock stands at 0:00, nothing is recorded and the trainer isn't steered, until
/// "Start ride" (`onStart`) claims the stopwatch.
struct RideSessionView: View {
    let day: TrainingDay
    /// The ride hasn't started yet.
    var isReady = false
    /// Starts the ride from the ready screen.
    var onStart: () -> Void = {}
    /// Opens the summary sheet; the owner stores the result. The flag says whether the ride was
    /// running when it ended, so cancelling the summary can let it run on.
    let onEnd: (_ resumeOnCancel: Bool) -> Void

    @AppStorage(ActiveWorkoutState.storageKey) private var workoutStateRaw = ""
    @AppStorage(ActiveRideState.storageKey) var rideStateRaw = ""

    @Environment(\.modelContext) var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(SensorHub.self) var sensors
    @Environment(\.scenePhase) private var scenePhase
    @Query private var profiles: [AthleteProfile]
    @State private var showDiscardConfirmation = false
    /// The corridors' smoothing and hysteresis, rebuilt when the segment changes.
    @State private var trackers: [TargetCorridor.Metric: CorridorTracker] = [:]
    @State var trackedSegment: Int?
    /// Issue #936: when the heart-rate hold last checked, so a gap (a pause, the background) quiets it.
    @State var lastHoldCheck: Date?
    /// Review R-4: the last skip and until when it can be taken back.
    @State private var undoableSkip: (elapsed: TimeInterval, until: Date)?
    /// Issue #958: when the ride's touch cues are due.
    @State private var rideCues = RideCueSchedule()

    /// How long "Undo" stays after a skip.
    private static let undoSkipWindow: TimeInterval = 5
    /// Issue #828: when the app last came back to the screen; a tap on "Skip interval" right
    /// after it is ignored (`RideSkipGuard`).
    @State var activeSince: Date?
    /// Issue #828: the segment a confirmed skip is meant for, while the question is up.
    @State private var skipToConfirm: Int?
    /// Issue #1054: the rider pulled the cards to hide the ride's controls.
    @State private var controlsHidden = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverOn
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControlOn

    var state: ActiveWorkoutState? {
        guard let state = ActiveWorkoutState.decode(workoutStateRaw), state.dayId == day.id else { return nil }
        return state
    }

    var isPaused: Bool { state?.isRunning != true }

    /// The plan: before the start a library ride's segments are resolved for the preview only;
    /// the start writes them onto the day.
    private var plannedSegments: [RideSegment] {
        isReady ? day.previewRideSegments(profile: profiles.ownProfile?.powerProfile) : day.effectiveRideSegments
    }

    private var modeOverride: RideErgPlan.Override? {
        ActiveRideState.modeOverride(in: rideStateRaw, forDayID: day.id)
    }

    func mode(_ segments: [RideSegment], index: Int) -> RideSegment.Mode {
        RideErgPlan.mode(of: segments, index: index, override: modeOverride)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let segments = plannedSegments
            let elapsed = state?.elapsed(at: context.date) ?? 0
            let position = RideTimeline.position(
                planned: segments.map(\.seconds),
                skips: ActiveRideState.skips(in: rideStateRaw, forDayID: day.id),
                at: elapsed
            )
            let parts = RideScreenChrome.visibleParts(
                controlsHidden: controlsHidden, isReady: isReady, isFinished: position.isFinished,
                isPaused: isPaused, assistiveAccess: voiceOverOn || switchControlOn
            )
            // Issue #484: on a screen too short for every card the content scrolls instead of
            // spilling under the navigation bar; the buttons stay pinned below.
            // Issue #1144: with room to spare the graphs grow instead.
            VStack(spacing: CapyTheme.rowGap) {
                RideDeviceRow(showsRings: parts.contains(.deviceRings))
                if position.isFinished, !isReady {
                    finishedCard
                } else if segments.indices.contains(position.index) {
                    intervalCard(segments: segments, position: position)
                        .fixedSize(horizontal: false, vertical: true)
                    corridors(
                        segments: segments, position: position, mode: mode(segments, index: position.index),
                        second: Int(elapsed)
                    )
                }
            }
            .padding(.horizontal, CapyTheme.screenMargin)
            // The last card clears the soft edge above the controls (issue #1098).
            .padding(.bottom, CapySoftEdge.height)
            .modifier(RideFillingCards())
            // Issue #1054: a pull far past the cards' edge hides or shows the controls.
            .rideControlsPull(
                controlsHidden: $controlsHidden,
                canToggle: !isReady && !position.isFinished && !isPaused && !voiceOverOn && !switchControlOn
            )
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: CapyTheme.space8) {
                    // Issue #852: the heart-rate brake shows itself only once it has cut the target.
                    if !isReady, let brake = brakeBar(position: position) {
                        RideBrakeBar(cutWatts: brake.cut, atFloor: brake.atFloor, onSwitchOff: switchBrakeOff)
                    }
                    // Issue #936: in a hold segment the hold says what it does, with "Off".
                    if !isReady, let hold = holdStatus(position: position) {
                        RideHoldBar(status: hold, band: segments[position.index].heartRate, switchOff: switchHoldOff)
                    }
                    // Issue #468: the form hint sits above the buttons until it is answered.
                    if !isReady, let advice = formAdvice.pending(in: position.index) {
                        RideFormHintBar(
                            direction: advice.direction,
                            onApply: { applyFormAdvice(advice) },
                            onDecline: declineFormAdvice
                        )
                    }
                    if !isReady, let skip = undoableSkip, context.date < skip.until {
                        undoSkipBar
                    }
                    // Issue #1144: always there, also with the controls put away.
                    if parts.contains(.bottomField), segments.indices.contains(position.index),
                       isReady || !position.isFinished {
                        nextField(segments: segments, position: position)
                    }
                    if isReady {
                        PrimaryTintButton(
                            title: "Start ride", systemImage: "play.fill", expands: true, action: onStart
                        )
                    } else if parts.contains(.actions) {
                        actionRow(isFinished: position.isFinished)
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
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(IOSFormat.stopwatch(elapsed))
                        .font(.capyNum)
                        .foregroundStyle(CapyTheme.ink)
                        .accessibilityLabel(Text("Ride time \(IOSFormat.stopwatch(elapsed))"))
                }
            }
            .onChange(of: position.isFinished, initial: true) { _, finished in
                // A discarded ride lets go of the stopwatch and, from the library, of its segments
                // too; an empty plan reads as run out, but there is no ride left to sum up.
                guard finished, !isReady, state != nil else { return }
                pauseAtPlanEnd()
                sensors.saveRecording()
                onEnd(false)
            }
            .onChange(of: context.date) { _, date in
                tick(at: date, position: position, segments: segments)
            }
            // Every 10 s of riding, refresh the crash anchor so an app kill keeps the time.
            .onChange(of: Int(elapsed) / 10) { _, _ in markSeenRunning() }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .rideBackGuard(isActive: !isReady)
        .toolbar {
            // Before the start there is nothing to end; Back leaves the ride planned.
            if !isReady {
                ToolbarItem(placement: .topBarTrailing) {
                    endMenu
                }
            }
        }
        .onAppear {
            activeSince = Date()
            // Issue #897: the screen stays on only while the ride runs.
            keepScreenAwake()
            sensors.hold(dayID: day.id, clock: state, segments: plannedSegments)
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            sensors.release(dayID: day.id)
        }
        .onChange(of: workoutStateRaw) { _, _ in
            // The start resolves a library ride's segments onto the day; the trainer steers by them.
            sensors.updatePlan(day.effectiveRideSegments)
            sensors.updateClock(state)
            keepScreenAwake()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                activeSince = Date()
                catchUp()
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

    private var endMenu: some View {
        Menu {
            Button {
                end()
            } label: {
                Label("Finish ride", systemImage: "checkmark.circle")
            }
            Button(role: .destructive) {
                showDiscardConfirmation = true
            } label: {
                Label("Discard ride", systemImage: "xmark.circle")
            }
        } label: {
            Text("End")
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
            Text(day.rideOrigin == nil
                ? "The ride time is thrown away and the day stays planned."
                : "The ride time and its recording are thrown away.")
        }
    }

    // MARK: - Interval card

    private func intervalCard(segments: [RideSegment], position: RideTimeline.Position) -> some View {
        RideIntervalCard(
            segments: segments, position: position, efforts: efforts(segments),
            mode: mode(segments, index: position.index),
            title: isPaused && !isReady ? String(localized: "Paused") : segments[position.index].name,
            holdSteers: holdSteers(position.index),
            // Before the start the trainer isn't steered, so there's nothing to switch yet.
            showsModeControl: sensors.paired[.trainer] != nil && !isReady,
            profile: zoneProfile
        ) { mode in
            setMode(mode, segment: position.index)
        }
    }

    private var finishedCard: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space8) {
                Text("Ride complete")
                    .font(.capyCardTitle)
                    .foregroundStyle(CapyTheme.ink)
                Text("Every segment is done. Save the ride to finish the day.")
                    .font(.capyRowTitle)
                    .foregroundStyle(CapyTheme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Overrides the running segment's mode; picking the planned mode again drops the override.
    private func setMode(_ mode: RideSegment.Mode, segment index: Int) {
        let segments = plannedSegments
        guard segments.indices.contains(index) else { return }
        // Issue #958: a switch of the mode is felt; a tap on the mode in use isn't one.
        if mode != self.mode(segments, index: index) { CapyHaptics.play(.toggle) }
        flow.updateRideState(dayID: day.id) {
            $0.modeOverride = mode == segments[index].mode ? nil : RideErgPlan.Override(segment: index, mode: mode)
        }
        sensors.steerNow()
    }

    /// One second: feeds the corridors and advances the recording.
    private func tick(at date: Date, position: RideTimeline.Position, segments: [RideSegment]) {
        feedTrackers(at: date, position: position, segments: segments)
        playCue(at: date, position: position, segments: segments)
        if !position.isFinished { sensors.screenTick() }
        checkFormAdvice(position: position, segments: segments)
        checkHeartRateBrake(position: position)
        checkHeartRateHold(position: position, at: date)
    }

    /// Back from the background (issue #480): the recording catches up and the corridors start
    /// over from the current values instead of averaging in readings from before the break.
    private func catchUp() {
        sensors.didBecomeActive()
        trackedSegment = nil
        let now = Date()
        let segments = plannedSegments
        let position = RideTimeline.position(
            planned: segments.map(\.seconds),
            skips: ActiveRideState.skips(in: rideStateRaw, forDayID: day.id),
            at: state?.elapsed(at: now) ?? 0
        )
        feedTrackers(at: now, position: position, segments: segments)
    }

    private func feedTrackers(at date: Date, position: RideTimeline.Position, segments: [RideSegment]) {
        if !position.isFinished, segments.indices.contains(position.index) {
            if trackedSegment != position.index {
                let segment = segments[position.index]
                // The hub already averages the last seconds (issues #481, #836).
                trackers = [
                    .power: CorridorTracker(
                        metric: .power, range: segment.power?.displayed(for: .power), smoothingWindow: 0
                    ),
                    .heartRate: CorridorTracker(metric: .heartRate, range: segment.heartRate, smoothingWindow: 0),
                    .cadence: CorridorTracker(metric: .cadence, range: segment.cadence, smoothingWindow: 0)
                ]
                trackedSegment = position.index
            }
            for metric in TargetCorridor.Metric.allCases {
                trackers[metric]?.record(sensors.average(metric)?.value, at: date)
            }
        }
    }

    // MARK: - Actions

    private func actionRow(isFinished: Bool) -> some View {
        HStack(spacing: CapyTheme.rowGap) {
            if isFinished {
                RideActionButton(title: String(localized: "Save ride"), systemImage: "checkmark") {
                    sensors.saveRecording()
                    onEnd(false)
                }
            } else {
                RideActionButton(
                    title: isPaused ? String(localized: "Resume") : String(localized: "Pause"),
                    systemImage: isPaused ? "play.fill" : "pause.fill",
                    action: togglePause
                )
                // Issue #1094: the quieter of the two, a grey secondary button.
                RideActionButton(
                    title: String(localized: "Skip interval"), systemImage: "forward.end.fill", isProminent: false,
                    action: skip
                )
                .disabled(isPaused)
                // Issue #1098: asked at the button.
                .confirmationDialog(
                    String(localized: "Skip this interval?"),
                    isPresented: Binding(get: { skipToConfirm != nil }, set: { if !$0 { skipToConfirm = nil } }),
                    titleVisibility: .visible
                ) {
                    Button(String(localized: "Skip interval"), role: .destructive, action: confirmSkip)
                    Button(String(localized: "Keep riding"), role: .cancel) { skipToConfirm = nil }
                } message: {
                    Text("The ride goes on with the next one.")
                }
            }
        }
    }

    /// What the ride does to the stopwatch slot and the ride state lives in the package
    /// (`SessionCoordinator`, issue #676), where the session walk plays it.
    var flow: SessionCoordinator {
        SessionCoordinator(
            slots: BoundSessionSlots(workout: $workoutStateRaw, ride: $rideStateRaw),
            recordings: sensors, context: modelContext
        )
    }

    private func togglePause() {
        flow.toggleRidePause(dayID: day.id, now: Date())
    }

    /// Review R-7: the ride stops exactly where the plan ended, as the sensor hub does with the
    /// screen locked — a tick that comes late doesn't add ride time.
    private func pauseAtPlanEnd() {
        flow.pauseRideAtPlanEnd(dayID: day.id, planned: plannedSegments.map(\.seconds), now: Date())
    }

    /// Ending freezes the clock first, so the summary and the segment times agree.
    private func end() {
        let wasRunning = flow.pauseRideForEnd(dayID: day.id, now: Date())
        sensors.saveRecording()
        onEnd(wasRunning)
    }

    private func markSeenRunning() {
        flow.markRideSeenRunning(dayID: day.id, now: Date())
    }

    /// Throws the started ride away: frees the stopwatch slot and the timeline (only when they
    /// are this day's) and leaves the day planned.
    private func discard() {
        let dayID = day.id
        flow.discardRide(day)
        dismiss()
        // A library ride started on the Ride tab (#464) only existed for this attempt.
        RideTabCleanup.removeLater(dayID: dayID, context: modelContext)
    }
}

// MARK: - Touch cues (issue #958)

extension RideSessionView {
    /// Once a second: the ticks before a segment ends, the next segment's effort and the one
    /// warning off target, as `RideCueSchedule` decides them. The heart-rate hold's segment
    /// doesn't watch its power, which the hold sets.
    private func playCue(at date: Date, position: RideTimeline.Position, segments: [RideSegment]) {
        let corridors = RideCueSchedule.watchedCorridors(trackers, holdsHeartRate: holdSteers(position.index))
        let cue = rideCues.cue(
            at: state?.elapsed(at: date) ?? 0, isRunning: !isReady && !isPaused,
            segments: segments, position: position, corridors: corridors
        )
        if let cue {
            CapyHaptics.play(CapyHaptics.moment(for: cue))
        } else if !position.isFinished, position.remaining <= 5 {
            // The countdown and the next segment's cue are due shortly; they play without delay.
            CapyHaptics.prepare(.intervalTick)
        }
    }
}

// MARK: - Form hint (issue #468)

extension RideSessionView {
    var formAdvice: RideFormAdvisor.Memory {
        ActiveRideState.formAdvice(in: rideStateRaw, forDayID: day.id)
    }

    /// Once a second: drops a hint whose segment ended and shows a new one when it is due.
    private func checkFormAdvice(position: RideTimeline.Position, segments: [RideSegment]) {
        guard !isReady, !isPaused, !position.isFinished, segments.indices.contains(position.index) else { return }
        var memory = formAdvice
        if let pending = memory.pending, pending.segment != position.index { memory.pending = nil }
        let recording = sensors.recording(for: day.id)
        let advisorPosition = RideFormAdvisor.Position(
            segment: segments[position.index], index: position.index, mode: mode(segments, index: position.index),
            intoSegment: Int(position.intoSegment)
        )
        if let advice = RideFormAdvisor.advice(
            at: advisorPosition, second: recording.count, samples: recording, profile: zoneProfile, memory: memory,
            brakeWorks: brakeWorks(in: position.index), movedByHand: day.hasEffortChange
        ) {
            memory.show(advice)
        }
        storeFormAdvice(memory)
    }

    /// The rider took the hint: the targets move from the hinted segment on and the trainer
    /// follows at once.
    private func applyFormAdvice(_ advice: RideFormAdvisor.Advice) {
        var memory = formAdvice
        memory.accept()
        storeFormAdvice(memory)
        let second = Int(state?.elapsed(at: Date()) ?? 0)
        RideDayActions.changeForm(
            by: advice.direction.percent, from: advice.segment, at: second, on: day, context: modelContext
        )
        // The corridors pick up the new target.
        trackedSegment = nil
        sensors.updatePlan(day.effectiveRideSegments)
        sensors.steerNow()
    }

    private func declineFormAdvice() {
        var memory = formAdvice
        memory.decline()
        storeFormAdvice(memory)
    }

    func storeFormAdvice(_ memory: RideFormAdvisor.Memory) {
        guard formAdvice != memory else { return }
        flow.updateRideState(dayID: day.id) { $0.formAdvice = memory }
    }
}

// MARK: - Metric cards (issue #466)

extension RideSessionView {
    /// The profile the zones come from: the one frozen at the start (#462), else the current one.
    var zoneProfile: PowerProfile? {
        day.rideScaling?.profile ?? profiles.ownProfile?.powerProfile
    }

    /// Power, heart rate and cadence as equal cards (issue #466). `second` is the ridden second
    /// the graphs end at; `position` holds the running segment.
    private func corridors(
        segments: [RideSegment], position: RideTimeline.Position, mode: RideSegment.Mode, second: Int
    ) -> some View {
        let segment = segments[position.index]
        // Issue #936: while the heart-rate hold steers, the power card shows the target it set.
        let holdTarget = holdPowerTarget(segment, index: position.index)
        let recording = sensors.recording(for: day.id)
        let profile = zoneProfile
        let isHolding = mode == .erg && sensors.trainerStatus == .erg
        let graphs = RideGraphInputs(
            day: day, segments: segments, position: position, second: second, isReady: isReady, rideState: rideStateRaw
        )
        let powerZones = TrainingZones.powerZones(profile: profile)
        let heartRateZones = TrainingZones.heartRateZones(profile: profile)
        return VStack(spacing: CapyTheme.rowGap) {
            metricCard(
                .power, target: segment.power?.displayed(for: .power), zones: powerZones,
                graph: graphs.columns(.power, values: recording.power, zones: powerZones),
                targetText: holdTarget ?? (mode == .erg ? segment.ergTarget.map { "\($0)" } : nil),
                inTargetText: isHolding ? String(localized: "Holding") : nil
            )
            // The heart rate sits on its fixed zone scale (issue #836).
            metricCard(
                .heartRate, target: segment.heartRate, zones: heartRateZones,
                graph: graphs.columns(.heartRate, values: recording.heartRate, zones: heartRateZones),
                noTargetText: heartRateShare(profile: profile)
            )
            // A planned ride's cadence target comes from the plan and can't be changed here.
            metricCard(
                .cadence, target: segment.cadence, zones: [],
                graph: graphs.segmentSpread(
                    recording.cadence, target: segment.cadence, value: trackers[.cadence]?.displayedValue
                )
            )
        }
    }

    private func metricCard(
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
            zones: zones,
            zone: value.flatMap { value in zones.last { value >= $0.lower } },
            graph: graph,
            inTargetText: inTargetText, noTargetText: noTargetText, isPaused: isPaused && !isReady
        )
    }

    /// "82 % LTHR" for a heart rate without a target, of the value the zones come from (issue
    /// #847); nil without an LTHR or maximum heart rate.
    private func heartRateShare(profile: PowerProfile?) -> String? {
        trackers[.heartRate]?.displayedValue.flatMap { RideZoneStyle.heartRateShareText($0, profile: profile) }
    }
}

// MARK: - Skip (review R-4)

extension RideSessionView {
    /// The running segment at `now`.
    func currentPosition(at now: Date) -> RideTimeline.Position {
        RideTimeline.position(
            planned: plannedSegments.map(\.seconds),
            skips: ActiveRideState.skips(in: rideStateRaw, forDayID: day.id),
            at: state?.elapsed(at: now) ?? 0
        )
    }

    /// Issue #828: a tap right after the app came back is ignored, and every skip asks first,
    /// since a stray tap once ended an interval unnoticed. After it, "Undo" still takes it back
    /// for a few seconds (review R-4).
    private func skip() {
        let now = Date()
        let position = currentPosition(at: now)
        guard !position.isFinished,
              RideSkipGuard.response(at: now, activeSince: activeSince) == .confirm
        else { return }
        skipToConfirm = position.index
    }

    /// The confirmed skip, only if the segment asked about is still running: one that ran out
    /// while the question was up must not take the next segment with it.
    private func confirmSkip() {
        guard let segment = skipToConfirm else { return }
        skipToConfirm = nil
        let now = Date()
        let position = currentPosition(at: now)
        guard !position.isFinished, position.index == segment else { return }
        performSkip(at: now)
    }

    /// Records a skip at the current elapsed time. Skipping the last segment ends the ride.
    private func performSkip(at now: Date) {
        guard let elapsed = flow.skipRideInterval(dayID: day.id, now: now) else { return }
        undoableSkip = (elapsed, now.addingTimeInterval(Self.undoSkipWindow))
        sensors.steerNow()
    }

    /// Review R-4: the skipped segment runs on as if the skip never happened.
    private func undoSkip() {
        guard let skip = undoableSkip else { return }
        undoableSkip = nil
        guard flow.undoRideSkip(dayID: day.id, at: skip.elapsed) else { return }
        // Issue #852: a cut the brake already carried into the skipped-to segment goes again.
        let position = currentPosition(at: Date())
        if RideDayActions.dropBrakeSteps(after: position.index, on: day, context: modelContext) {
            followNewTargets()
        } else {
            sensors.steerNow()
        }
    }

    private var undoSkipBar: some View {
        HStack(spacing: CapyTheme.space12) {
            Text("Interval skipped")
                .font(.capyLabel)
                .foregroundStyle(CapyTheme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Undo", action: undoSkip)
                .buttonStyle(RideBarButtonStyle(prominent: true))
        }
        .rideBarBackground()
        .accessibilityElement(children: .contain)
    }
}
