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
    @AppStorage(ActiveRideState.storageKey) private var rideStateRaw = ""

    @ScaledMetric(relativeTo: .largeTitle) private var heroSize: CGFloat = RideTypography.heroSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(SensorHub.self) private var sensors
    @Environment(\.scenePhase) private var scenePhase
    @Query private var profiles: [AthleteProfile]
    @State private var showDiscardConfirmation = false
    /// The corridors' smoothing and hysteresis, rebuilt when the segment changes.
    @State private var trackers: [TargetCorridor.Metric: CorridorTracker] = [:]
    @State private var trackedSegment: Int?
    /// Issue #481: the heart-rate zone a segment without a power target is framed with — the one
    /// the pulse was in when the segment began, held until the next one.
    @State private var heldHeartRateZone: TrainingZones.Zone?
    /// Review R-4: the last skip and until when it can be taken back.
    @State private var undoableSkip: (elapsed: TimeInterval, until: Date)?

    /// How long "Undo" stays after a skip.
    private static let undoSkipWindow: TimeInterval = 5

    private var state: ActiveWorkoutState? {
        guard let state = ActiveWorkoutState.decode(workoutStateRaw), state.dayId == day.id else { return nil }
        return state
    }

    private var isPaused: Bool { state?.isRunning != true }

    /// The plan: before the start a library ride's segments are resolved for the preview only;
    /// the start writes them onto the day.
    private var plannedSegments: [RideSegment] {
        isReady ? day.previewRideSegments(profile: profiles.ownProfile?.powerProfile) : day.effectiveRideSegments
    }

    private var modeOverride: RideErgPlan.Override? {
        ActiveRideState.modeOverride(in: rideStateRaw, forDayID: day.id)
    }

    private func mode(_ segments: [RideSegment], index: Int) -> RideSegment.Mode {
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
            // Issue #484: on a screen too short for every card the content scrolls instead of
            // spilling under the navigation bar; the buttons stay pinned below.
            ScrollView {
                VStack(spacing: CapyTheme.rowGap) {
                    RideDeviceRow()
                    if position.isFinished, !isReady {
                        finishedCard
                    } else if segments.indices.contains(position.index) {
                        intervalCard(segments: segments, position: position)
                        corridors(
                            segments[position.index], mode: mode(segments, index: position.index),
                            second: Int(elapsed)
                        )
                    }
                }
                .padding(.horizontal, CapyTheme.screenMargin)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: CapyTheme.space8) {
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
                    if isReady {
                        GradientPillButton(
                            title: "Start ride", systemImage: "play.fill", expands: true, action: onStart
                        )
                    } else {
                        actionRow(isFinished: position.isFinished)
                    }
                }
                .padding(.horizontal, CapyTheme.screenMargin)
                .padding(.vertical, CapyTheme.space8)
                .background(CapyTheme.background)
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(IOSFormat.stopwatch(elapsed))
                        .font(.capyNum.weight(.semibold))
                        .accessibilityLabel(Text("Ride time \(IOSFormat.stopwatch(elapsed))"))
                }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: position.index)
            .onChange(of: position.isFinished, initial: true) { _, finished in
                guard finished, !isReady else { return }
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
        .confirmationDialog(
            String(localized: "Discard this ride?"),
            isPresented: $showDiscardConfirmation,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Discard ride"), role: .destructive, action: discard)
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text(day.rideOrigin == nil
                ? "The ride time is thrown away and the day stays planned."
                : "The ride time and its recording are thrown away.")
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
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
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                catchUp()
            } else {
                sensors.saveRecording()
            }
        }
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
    }

    // MARK: - Interval card

    private func intervalCard(segments: [RideSegment], position: RideTimeline.Position) -> some View {
        let segment = segments[position.index]
        let next = position.index + 1 < segments.count ? segments[position.index + 1] : nil
        let isLastSeconds = position.remaining <= 5
        let planOffset = segments.startOffsets[position.index] + Int(position.intoSegment)
        return CapyCard(style: .classic) {
            VStack(alignment: .leading, spacing: CapyTheme.space8) {
                HStack {
                    Text(isPaused && !isReady ? String(localized: "Paused") : segment.name)
                        .capyOverline()
                        .foregroundStyle(.secondary)
                    Spacer(minLength: CapyTheme.space8)
                    Text("Interval \(position.index + 1) of \(segments.count)")
                        .capyOverline()
                        .foregroundStyle(.secondary)
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(RideFormat.clock(Int(position.remaining.rounded(.up))))
                        .font(.system(size: heroSize, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(isLastSeconds ? CapyTheme.accentAlt : .primary)
                        .contentTransition(.numericText(countsDown: true))
                        .animation(reduceMotion ? nil : CapyTheme.Motion.tap, value: position.remaining)
                    Spacer(minLength: CapyTheme.space8)
                    // Before the start the trainer isn't steered, so there's nothing to switch yet.
                    if sensors.paired[.trainer] != nil, !isReady {
                        modeControl(
                            segment: segment, index: position.index, mode: mode(segments, index: position.index)
                        )
                    } else {
                        // Without a trainer there is nothing to switch; the planned mode is a label.
                        CapyChip(label: segment.mode == .erg
                            ? String(localized: "ERG \(segment.ergTarget ?? 0)")
                            : String(localized: "Free"))
                    }
                }
                progressBar(fraction: segment.seconds > 0
                    ? position.intoSegment / Double(segment.seconds) : 1)
                if let next {
                    Text("Next: \(next.name) · \(RideFormat.clock(next.seconds))")
                        .font(.capyCaption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                ViewThatFits(in: .vertical) {
                    RideProfileStrip(segments: segments, progress: planOffset, height: 24)
                    EmptyView()
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The interval's progress — the screen's one gradient (spec §2).
    private func progressBar(fraction: Double) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(CapyTheme.surfaceRaised)
                Capsule()
                    .fill(CapyTheme.gradient)
                    .frame(width: proxy.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }

    private var finishedCard: some View {
        CapyCard(style: .classic) {
            VStack(alignment: .leading, spacing: CapyTheme.space8) {
                Text("Ride complete")
                    .font(.capyCardTitle)
                Text("Every segment is done. Save the ride to finish the day.")
                    .font(.capyBody)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// ERG | Free (spec §7): the segment's planned mode until tapped; ERG needs a power target.
    private func modeControl(segment: RideSegment, index: Int, mode: RideSegment.Mode) -> some View {
        HStack(spacing: 0) {
            modeButton(String(localized: "ERG"), selected: mode == .erg) { setMode(.erg, segment: index) }
                .disabled(segment.ergTarget == nil)
            modeButton(String(localized: "Free"), selected: mode == .free) { setMode(.free, segment: index) }
        }
        .padding(2)
        .frame(height: 44)
        .background(Capsule().fill(CapyTheme.surfaceRaised))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Trainer mode"))
    }

    private func modeButton(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.capyCaption.weight(.semibold))
                .foregroundStyle(selected ? CapyTheme.accent : .secondary)
                .padding(.horizontal, CapyTheme.space12)
                .frame(maxHeight: .infinity)
                .background(Capsule().fill(selected ? CapyTheme.accent.opacity(0.24) : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Overrides the running segment's mode; picking the planned mode again drops the override.
    private func setMode(_ mode: RideSegment.Mode, segment index: Int) {
        let segments = plannedSegments
        guard segments.indices.contains(index) else { return }
        flow.updateRideState(dayID: day.id) {
            $0.modeOverride = mode == segments[index].mode ? nil : RideErgPlan.Override(segment: index, mode: mode)
        }
        sensors.steerNow()
    }

    /// One second: feeds the corridors and advances the recording.
    private func tick(at date: Date, position: RideTimeline.Position, segments: [RideSegment]) {
        feedTrackers(at: date, position: position, segments: segments)
        if !position.isFinished { sensors.screenTick() }
        checkFormAdvice(position: position, segments: segments)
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
                // The hub already averages the last three seconds (issue #481).
                trackers = [
                    .power: CorridorTracker(metric: .power, range: segment.power, smoothingWindow: 0),
                    .heartRate: CorridorTracker(metric: .heartRate, range: segment.heartRate, smoothingWindow: 0),
                    .cadence: CorridorTracker(metric: .cadence, range: segment.cadence, smoothingWindow: 0)
                ]
                trackedSegment = position.index
                heldHeartRateZone = nil
            }
            for metric in TargetCorridor.Metric.allCases {
                trackers[metric]?.record(sensors.average(metric)?.value, at: date)
            }
            if heldHeartRateZone == nil, let bpm = trackers[.heartRate]?.displayedValue {
                heldHeartRateZone = TrainingZones.heartRateZone(for: bpm, profile: zoneProfile)
            }
        }
    }

    // MARK: - Actions

    private func actionRow(isFinished: Bool) -> some View {
        HStack(spacing: CapyTheme.rowGap) {
            if isFinished {
                actionButton(String(localized: "Save ride"), systemImage: "checkmark") {
                    sensors.saveRecording()
                    onEnd(false)
                }
            } else {
                actionButton(
                    isPaused ? String(localized: "Resume") : String(localized: "Pause"),
                    systemImage: isPaused ? "play.fill" : "pause.fill",
                    action: togglePause
                )
                actionButton(String(localized: "Skip interval"), systemImage: "forward.end.fill", action: skip)
                    .disabled(isPaused)
            }
        }
    }

    private func actionButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(CapyTheme.accent)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(CapyTheme.accent.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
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

// MARK: - Form hint (issue #468)

extension RideSessionView {
    private var formAdvice: RideFormAdvisor.Memory {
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
            at: advisorPosition, second: recording.count, samples: recording, profile: zoneProfile, memory: memory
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

    private func storeFormAdvice(_ memory: RideFormAdvisor.Memory) {
        guard formAdvice != memory else { return }
        flow.updateRideState(dayID: day.id) { $0.formAdvice = memory }
    }
}

// MARK: - Metric cards (issue #466)

extension RideSessionView {
    /// The profile the zones come from: the one frozen at the start (#462), else the current one.
    private var zoneProfile: PowerProfile? {
        day.rideScaling?.profile ?? profiles.ownProfile?.powerProfile
    }

    /// Power, heart rate and cadence as equal cards (issue #466). `second` is the ridden second
    /// the graphs end at.
    private func corridors(_ segment: RideSegment, mode: RideSegment.Mode, second: Int) -> some View {
        let recording = sensors.recording(for: day.id)
        let profile = zoneProfile
        let isHolding = mode == .erg && sensors.trainerStatus == .erg
        return VStack(spacing: CapyTheme.rowGap) {
            metricCard(
                .power, target: segment.power, values: recording.power, second: second,
                zones: TrainingZones.powerZones(profile: profile),
                suffix: mode == .erg ? segment.ergTarget.map { String(localized: "ERG \($0)") } : nil,
                inTargetText: isHolding ? String(localized: "Holding") : nil
            )
            // Without its own target the heart rate is framed by the zone the segment's power
            // belongs to, fixed for the segment (issue #481).
            metricCard(
                .heartRate, target: segment.heartRate, values: recording.heartRate, second: second,
                zones: TrainingZones.heartRateZones(profile: profile),
                frameZone: segment.heartRate == nil
                    ? TrainingZones.heartRateFrame(power: segment.power, profile: profile) ?? heldHeartRateZone
                    : nil,
                noTargetText: heartRateShare(profile: profile)
            )
            // A planned ride's cadence target comes from the plan and can't be changed here.
            metricCard(
                .cadence, target: segment.cadence, values: recording.cadence, second: second,
                zones: [], suffix: segment.cadence == nil ? nil : String(localized: "from plan")
            )
        }
    }

    private func metricCard(
        _ metric: TargetCorridor.Metric, target: TargetCorridor.Range?, values: [Int?], second: Int,
        zones: [TrainingZones.Zone], frameZone: TrainingZones.Zone? = nil, suffix: String? = nil,
        inTargetText: String? = nil, noTargetText: String? = nil
    ) -> some View {
        let tracker = trackers[metric]
        let value = tracker?.displayedValue
        return RideMetricCard(
            metric: metric,
            source: sensors.paired.isEmpty ? nil : sensors.value(metric).map { $0.source.title },
            target: target, targetSuffix: suffix, value: value,
            state: value == nil && target == nil ? .noTarget : tracker?.state ?? .noSignal,
            zones: zones,
            zone: value.flatMap { value in zones.last { value >= $0.lower } },
            frameZone: frameZone,
            history: RideMetricHistory.smoothed(RideMetricHistory.points(values, endingAt: second)),
            inTargetText: inTargetText, noTargetText: noTargetText, isPaused: isPaused && !isReady
        )
    }

    /// "76 % HRmax" for a heart rate without a target; nil without a max heart rate.
    private func heartRateShare(profile: PowerProfile?) -> String? {
        guard let maxHeartRate = profile?.maxHeartRate, maxHeartRate > 0,
              let value = trackers[.heartRate]?.displayedValue else { return nil }
        return String(localized: "\(Int((value / Double(maxHeartRate) * 100).rounded())) % HRmax")
    }
}

// MARK: - Skip (review R-4)

extension RideSessionView {
    /// Records a skip at the current elapsed time. Not confirmed: it isn't destructive, the
    /// segment is just recorded as skipped (spec §7), and for a few seconds "Undo" takes it back
    /// (review R-4: it sits beside Pause). Skipping the last segment ends the ride.
    private func skip() {
        let now = Date()
        guard let elapsed = flow.skipRideInterval(dayID: day.id, now: now) else { return }
        undoableSkip = (elapsed, now.addingTimeInterval(Self.undoSkipWindow))
        sensors.steerNow()
    }

    /// Review R-4: the skipped segment runs on as if the skip never happened.
    private func undoSkip() {
        guard let skip = undoableSkip else { return }
        undoableSkip = nil
        guard flow.undoRideSkip(dayID: day.id, at: skip.elapsed) else { return }
        sensors.steerNow()
    }

    private var undoSkipBar: some View {
        HStack(spacing: CapyTheme.space12) {
            Text("Interval skipped")
                .font(.capyLabel)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Undo", action: undoSkip)
                .buttonStyle(.borderedProminent)
                .tint(CapyTheme.accent)
        }
        .padding(CapyTheme.space12)
        .background(
            RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous)
                .fill(CapyTheme.surfaceRaised)
        )
        .accessibilityElement(children: .contain)
    }
}
