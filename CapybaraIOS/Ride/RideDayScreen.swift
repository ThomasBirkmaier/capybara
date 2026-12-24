import SwiftUI
import SwiftData
import CapybaraTraining

/// A cycling day (issues #446, #448). Planned and not started: the plan (mockup artboard
/// "Ride day in the plan", design spec §9) — date eyebrow, title, duration/segment chips, profile
/// strip, segment table, note — with "Start ride". That opens the ride screen ready to go
/// (issue #485), whose own "Start ride" starts the stopwatch; from then on it is the live ride
/// (`RideSessionView`). Ridden: the plan plus the result.
///
/// The plan is read-only — rides are planned by Claude and arrive through the plan import. The
/// toolbar menu logs a ride done without the app, skips it, swaps a ride not yet begun for one
/// from the library, reopens it, or deletes it (#569).
///
/// Pushed wherever a strength day would open `PlanDayScreen` or `TrainingSessionScreen` (see
/// `SessionDestination`/`PlanDayDestination`), so it shares the strength session's stopwatch
/// slot, minimize/peek and routing.
struct RideDayScreen: View {
    let dayID: UUID
    /// Whether this screen is the tab's live workout route (`.workout`, not read-only). Only that
    /// one may run the ride, because `RootTabView` pauses and resumes the stopwatch on exactly
    /// that route; a plan or History push hands over to it instead.
    var hostsSession = false
    /// False on a read-only (History) route, which can't hand over to a live one.
    var allowsStart = true

    @Query private var days: [TrainingDay]
    @Query private var profiles: [AthleteProfile]
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(AppRouter.self) private var router
    @Environment(SensorHub.self) private var sensors
    /// Issue #558: backs the finished ride up. Optional, so a host without it still works.
    @Environment(TrainingBackupController.self) private var trainingBackup: TrainingBackupController?
    @AppStorage(ActiveWorkoutState.storageKey) private var workoutStateRaw = ""
    @AppStorage(ActiveRideState.storageKey) private var rideStateRaw = ""
    @AppStorage(FreeRideSessionView.lastErgWattsKey) private var lastFreeRideErgWatts = 0

    @State private var summary: SummaryRequest?
    @State private var didSaveSummary = false
    /// Let the stopwatch run on when the summary is cancelled (the ride was ended by hand while
    /// running).
    @State private var resumeOnCancel = false
    @State private var showTakeoverConfirmation = false
    @State private var confirmsSkip = false
    /// Issue #1112: "Start ride" on a reopened ride asks first.
    @State private var confirmsRideAgain = false
    /// Issue #1112: the take-over couldn't end the other ride.
    @State private var showsTakeOverFailure = false
    /// Issue #485: the ride screen is up but the ride hasn't started.
    @State private var isReady = false
    /// Issue #677: a free ride's trainer settings chosen on the ready screen. They stay here
    /// until the start, so leaving before it leaves nothing behind and the shared ride state of
    /// another, paused ride is never touched.
    @State private var readyFreeRide: FreeRide.Settings?
    /// Issue #569: the ride asked to be deleted.
    @State private var dayToDelete: TrainingDay?
    /// Review R-2: the summary whose save failed, offered again once the sheet is gone.
    @State private var failedSave: FailedSave?
    @State private var showSaveFailure = false
    /// Issue #1043: the ridden page's share image, offered in the menu.
    @State private var rideImage = RideImageControl()
    /// Issue #1092: the ride was saved on this screen just now, so its overview plays its entrance.
    @State private var justFinished = false
    /// "Swap ride" in the menu: the library picker for this day.
    @State private var ridePick: RidePickRequest?
    /// Issue #999: the day's form sheet, opened from the button beside Start.
    @State private var showsForm = false

    /// Which summary the sheet shows: the end of a live ride, or a ride logged afterwards.
    private struct SummaryRequest: Identifiable {
        let id = UUID()
        let isLive: Bool
    }

    private var day: TrainingDay? { days.first { $0.id == dayID } }

    private var storedState: ActiveWorkoutState? { ActiveWorkoutState.decode(workoutStateRaw) }

    /// This day owns the stopwatch slot and isn't resolved yet: a ride is under way.
    private func isUnderWay(_ day: TrainingDay) -> Bool {
        day.status == .planned
            && WorkoutStopwatchSlot.owns(storedDayID: storedState?.dayId, forDayID: dayID)
    }

    /// The live ride shows only on the hosting route.
    private func isLive(_ day: TrainingDay) -> Bool { hostsSession && isUnderWay(day) }

    /// The ride screen: the live ride, or the ride ready to start (issue #485). One branch for
    /// both keeps the screen — and its hold on the devices — across the start.
    private func showsRide(_ day: TrainingDay) -> Bool {
        isLive(day) || (isReady && hostsSession && allowsStart && day.status == .planned)
    }

    var body: some View {
        Group {
            if let day, showsRide(day), day.isFreeRide {
                FreeRideSessionView(
                    day: day, isReady: !isLive(day), readySettings: $readyFreeRide, onStart: attemptStart
                ) { resumeOnCancel in
                    guard summary == nil, isUnderWay(day) else { return }
                    didSaveSummary = false
                    self.resumeOnCancel = resumeOnCancel
                    summary = SummaryRequest(isLive: true)
                }
            } else if let day, showsRide(day) {
                RideSessionView(day: day, isReady: !isLive(day), onStart: attemptStart) { resumeOnCancel in
                    // The plan running out while the summary is already open must not replace it,
                    // and a ride just discarded has nothing to sum up.
                    guard summary == nil, isUnderWay(day) else { return }
                    didSaveSummary = false
                    self.resumeOnCancel = resumeOnCancel
                    summary = SummaryRequest(isLive: true)
                }
            } else {
                ScrollView {
                    if let day {
                        content(day)
                            .padding(.horizontal, CapyTheme.screenMargin)
                            .padding(.bottom, CapyTheme.sectionGap)
                    } else {
                        CapyEmptyState.page("Ride not found", message: "It may have been deleted.")
                    }
                }
            }
        }
        .background(CapyTheme.background)
        // Issue #1043: the answer of "Save to Photos" from the menu, for a moment.
        .overlay(alignment: .bottom) {
            if let status = rideImage.status {
                Text(status)
                    .font(.capyLabel)
                    .foregroundStyle(CapyTheme.ink)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, CapyTheme.space16)
                    .padding(.vertical, CapyTheme.space12)
                    .background(Capsule().fill(CapyTheme.surfaceRaised))
                    .padding(.horizontal, CapyTheme.screenMargin)
                    .padding(.bottom, CapyTheme.space16)
                    .transition(.opacity)
                    .task(id: status) {
                        AccessibilityNotification.Announcement(status).post()
                        try? await Task.sleep(for: .seconds(3))
                        guard !Task.isCancelled else { return }
                        withAnimation { rideImage.status = nil }
                    }
            }
        }
        .animation(CapyTheme.Motion.tap, value: rideImage.status)
        // Issue #464/#485: a ride from the Ride tab, or one opened elsewhere with "Start ride", opens on the
        // ride screen, ready to start.
        .task(id: dayID) {
            let asked = router.readyRideDayID == dayID
            if asked { router.readyRideDayID = nil }
            if hostsSession, allowsStart, let day, day.status == .planned, day.startedAt == nil,
               !isUnderWay(day), day.rideOrigin != nil || asked {
                isReady = true
            }
        }
        #if DEBUG
        // Simulator smoke (with -openRideDay): press "Start ride" on arrival.
        .task {
            if CommandLine.arguments.contains("-startRide"), hostsSession, allowsStart,
               let day, day.status == .planned, !isUnderWay(day) {
                attemptStart()
            }
        }
        #endif
        // Issue #1099: the page's own large title shows first; the bar's title only once it has
        // scrolled away. The ride screen has no large title and keeps the bar's.
        .capyCollapsingTitle(
            day?.rideTitle ?? String(localized: "Ride"), collapses: day.map { !showsRide($0) } ?? false
        )
        .navigationBarTitleDisplayMode(.inline)
        // Like the strength session (issues #389, #707): no tab bar on a ride's day, so neither
        // the pinned Pause / Skip row nor "Start ride" has the plan showing through below it.
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            if let day, !showsRide(day) {
                ToolbarItem(placement: .topBarTrailing) { statusMenu(day) }
            }
        }
        // Issue #451: a ridden day goes to Strava as a FIT file, like a strength session.
        .trainingStravaExportToolbar(day: day)
        .sheet(item: $ridePick) { request in
            RidePickerSheet(request: request)
        }
        .sheet(item: $summary, onDismiss: summaryDismissed) { request in
            if let day {
                RideSummarySheet(
                    duration: request.isLive
                        ? liveElapsed
                        : day.rideResult?.durationSeconds ?? TimeInterval(day.plannedRideSeconds),
                    previous: day.rideResult,
                    measured: request.isLive
                        ? measuredTotals()
                        : day.rideResult.flatMap(RideMetrics.Totals.init(recorded:)),
                    skipped: request.isLive ? skippedSegments(day) : [],
                    isLogged: !request.isLive
                ) { entry in
                    didSaveSummary = true
                    finish(day, isLive: request.isLive, entry: entry)
                }
            }
        }
        .modifier(RideSaveFailureAlert(isPresented: $showSaveFailure, onRetry: retrySave) { failedSave = nil })
        .modifier(RideTakeOverFailureAlert(isPresented: $showsTakeOverFailure))
        // Same take-over prompt as the strength session, and an `.alert` for the same reason
        // (issue #344): a named Cancel beside the destructive Start.
        .alert(
            "Start this session anyway?",
            isPresented: $showTakeoverConfirmation
        ) {
            Button(String(localized: "Start — end the other session's timer"), role: .destructive) {
                start()
            }
            Button(String(localized: "Cancel"), role: .cancel) {
                // A Ride-tab ride that never started has nothing to come back to.
                if day?.rideOrigin != nil {
                    dismiss()
                    RideTabCleanup.removeLater(dayID: dayID, context: modelContext)
                }
            }
        } message: {
            RideTakeOver.message(holder: days.first { $0.id == storedState?.dayId }, stopwatch: storedState)
        }
    }

    // MARK: - Status menu

    /// What the ride does to the stopwatch slot, the ride state and the recording lives in the
    /// package (`SessionCoordinator`, issue #676), where the session walk plays it.
    private var flow: SessionCoordinator {
        SessionCoordinator(
            slots: BoundSessionSlots(workout: $workoutStateRaw, ride: $rideStateRaw),
            recordings: sensors, context: modelContext
        )
    }

    /// Skips the ride. One that was under way lets go of the stopwatch, its timeline and its
    /// recording: nothing of a skipped ride may keep the next session from starting.
    private func skipRide(_ day: TrainingDay) {
        flow.skipRide(day)
    }

    // MARK: - Ride lifecycle

    /// What the devices measured on the live ride (issue #449), or nil without a recording.
    private func measuredTotals() -> RideMetrics.Totals? {
        let samples = sensors.recording(for: dayID)
        guard samples.hasValues else { return nil }
        return RideMetrics.totals(samples.prefix(Int(liveElapsed.rounded(.up))))
    }

    private var liveElapsed: TimeInterval {
        guard let storedState, storedState.dayId == dayID else { return 0 }
        return storedState.elapsed(at: Date())
    }

    /// Start goes through the stopwatch slot's claim (issue #305): a minimized other session is
    /// only replaced after an explicit take-over.
    private func attemptStart() {
        guard let day else { return }
        let started = flow.startRide(
            day, freeRide: startSettings(day), profile: profiles.ownProfile?.powerProfile, now: Date()
        )
        guard started else {
            showTakeoverConfirmation = true
            return
        }
        didStart()
    }

    /// The confirmed take-over: a fresh stopwatch for this day. A ride that held the stopwatch
    /// is saved as ridden (issue #1058), as the prompt said; a strength day keeps its time.
    private func start() {
        guard let day else { return }
        let outcome = flow.takeOverAndStartRide(
            day, freeRide: startSettings(day), profile: profiles.ownProfile?.powerProfile, now: Date()
        )
        switch outcome {
        case .saveFailed:
            // Issue #1058: the other ride couldn't be saved, so it keeps the stopwatch and this one
            // stays ready to start; nothing is lost, and the rider is told (issue #1112).
            // After the take-over alert's own dismissal (an alert over a closing one gets lost).
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                showsTakeOverFailure = true
            }
            return
        case .savedRide:
            // The other ride was saved as ridden, like its own Finish.
            trainingBackup?.sessionEnded()
        case .displaced:
            break
        }
        didStart()
    }

    /// Issue #464: a free ride starts with its trainer settings beside the stopwatch — the ones
    /// chosen on the ready screen (#485), else the start values. Nil on a planned ride.
    private func startSettings(_ day: TrainingDay) -> FreeRide.Settings? {
        guard day.isFreeRide else { return nil }
        return readyFreeRide ?? FreeRide.start(profile: currentPowerProfile, lastErgWatts: lastFreeRideErgWatts)
    }

    /// The ride runs: the ready screen becomes the live one.
    private func didStart() {
        isReady = false
        readyFreeRide = nil
    }

    /// Start, with the day's form beside it until the ride starts (issue #999), under the chart.
    /// One row while it fits; otherwise (large text) the form above a full-width Start.
    private func bottomActions(_ day: TrainingDay) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: CapyTheme.rowGap) {
                formButton(day)
                startButton(day)
            }
            VStack(alignment: .leading, spacing: CapyTheme.space8) {
                formButton(day)
                startButton(day)
            }
        }
        .sheet(isPresented: $showsForm) {
            DailyFormSheet(
                scaling: Binding(
                    get: { day.rideScaling?.scaling ?? DailyScaling() },
                    set: { RideDayActions.setForm($0, on: day, context: modelContext) }
                ),
                profile: day.rideTemplate == nil ? nil : currentPowerProfile,
                template: day.rideTemplate
            )
        }
    }

    @ViewBuilder
    private func formButton(_ day: TrainingDay) -> some View {
        if offersForm(day) {
            DailyFormButton(scaling: day.rideScaling?.scaling ?? DailyScaling()) { showsForm = true }
        }
    }

    /// "Start ride" on the hosting route opens the ride screen, ready to start (issue #485);
    /// elsewhere the same "Start ride" opens (or returns to) that route, ready too (issue #1032).
    /// Issue #1112: on a reopened ride it asks first, at the button, since the new ride replaces
    /// the saved one once it is saved.
    @ViewBuilder
    private func startButton(_ day: TrainingDay) -> some View {
        let underWay = !hostsSession && isUnderWay(day)
        PrimaryTintButton(
            title: underWay ? "Back to ride" : "Start ride", systemImage: "play.fill", expands: true
        ) {
            if !underWay, RideDayActions.ridesAgain(day) {
                confirmsRideAgain = true
            } else {
                openStart(underWay: underWay)
            }
        }
        .confirmationDialog("Ride it again?", isPresented: $confirmsRideAgain, titleVisibility: .visible) {
            Button(String(localized: "Ride again"), role: .destructive) {
                openStart(underWay: false)
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text("Saving the new ride replaces the one saved before.")
        }
    }

    private func openStart(underWay: Bool) {
        if hostsSession {
            isReady = true
        } else {
            if !underWay { router.readyRideDayID = dayID }
            router.openWorkout(dayID: dayID)
        }
    }

    /// A summary cancelled after ending mid-ride lets the ride run on. A save that failed asks
    /// to try again once the sheet is gone (an alert over a closing sheet can get lost).
    private func summaryDismissed() {
        defer {
            didSaveSummary = false
            resumeOnCancel = false
        }
        if failedSave != nil {
            showSaveFailure = true
            return
        }
        guard !didSaveSummary, resumeOnCancel else { return }
        flow.resumeRideAfterCancelledEnd(dayID: dayID, now: Date())
    }

    private func finish(_ day: TrainingDay, isLive: Bool, entry: RideDayActions.Entry) {
        let saved = flow.finishRide(day, isLive: isLive, entry: entry, profile: currentPowerProfile, now: Date())
        // Review R-2: nothing is dropped until the day holds the ride — the stopwatch, the ride
        // state and the recording's file all stay, and the rider is asked to try again.
        guard saved else {
            failedSave = FailedSave(isLive: isLive, entry: entry)
            return
        }
        failedSave = nil
        // Issue #1092: the overview that replaces the live ride comes up once, card by card.
        justFinished = true
        // Issue #958: the saved ride is felt like a finished session.
        CapyHaptics.play(.sessionFinished)
        trainingBackup?.sessionEnded()
        // Issue #473: the route stays and shows the ride's overview; its "Done" pops it.
    }

    @ViewBuilder
    private func content(_ day: TrainingDay) -> some View {
        // Planned: the targets with today's form; ridden: what the ride ran against.
        let segments = day.previewRideSegments(profile: currentPowerProfile)
        // Issue #1099: a ride that can still move shows its date only in the picker.
        let movable = day.status == .planned && !isUnderWay(day) && allowsStart
        VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
            // Issue #1032: the head every day page shares.
            DayPageHeader(
                date: day.date, kind: String(localized: "Ride"), week: day.cycle?.name,
                title: day.rideTitle,
                chips: chips(day, segments: segments),
                accessoryShowsDate: movable
            ) {
                // Issue #788: a planned ride moves to any day from here, before the block's
                // start too (which starts the block, after a question).
                if movable {
                    PlanSessionDatePicker(day: day)
                }
            }

            if day.status == .completed, day.rideResult != nil {
                // Issue #473: the ridden day shows its overview instead of the plan; since #628 the
                // same activity page as an imported ride.
                planNote(day)
                RiddenRidePage(day: day, image: $rideImage, playsEntrance: justFinished)
            } else {
                formSection(day)
                let offersStart = allowsStart && day.status == .planned && day.hasRidePlan
                // Issue #1094: at the accessibility sizes the plan is a long list of segments, so
                // form and Start come before it instead of after the whole list.
                if offersStart, dynamicTypeSize.isAccessibilitySize {
                    bottomActions(day)
                }
                plan(segments)
                // Issue #999: form and Start right under the chart, in the page, not pinned.
                if offersStart, !dynamicTypeSize.isAccessibilitySize {
                    bottomActions(day)
                }
                planNote(day)
            }

        }
    }

    /// Duration, segments, the heart-rate hold and, once resolved, Done or Skipped.
    private func chips(_ day: TrainingDay, segments: [RideSegment]) -> [String] {
        var chips = [RideFormat.minutes(segments.totalSeconds), CountText.segments(segments.count)]
        if let hold = RideHoldText.chip(segments) { chips.append(hold) }
        if day.status != .planned {
            chips.append(day.status == .completed ? String(localized: "Done") : String(localized: "Skipped"))
        }
        return chips
    }

    /// The plan's note (Claude's, #446).
    @ViewBuilder
    private func planNote(_ day: TrainingDay) -> some View {
        if !day.note.isEmpty {
            CapyCard {
                VStack(alignment: .leading, spacing: CapyTheme.space8) {
                    Text("Note")
                        .font(.capyCardTitle)
                        .foregroundStyle(CapyTheme.ink)
                    Text(day.note)
                        .font(.capyRowTitle)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
        }
    }

    /// The planned segments: the profile chart to read them from (issue #989, in place of the
    /// segment table), or, at the accessibility sizes, the segments as a list (#698).
    @ViewBuilder
    private func plan(_ segments: [RideSegment]) -> some View {
        if !segments.isEmpty {
            CapyCard {
                VStack(alignment: .leading, spacing: CapyTheme.space12) {
                    if dynamicTypeSize.isAccessibilitySize {
                        RideProfileStrip(segments: segments, height: 58, profile: currentPowerProfile)
                        RideSegmentList(segments: segments, profile: currentPowerProfile)
                    } else {
                        RideDayProfileChart(segments: segments, profile: currentPowerProfile, barHeight: 140)
                    }
                    // Issue #936: what the heart-rate hold does, under the chart it marks.
                    if segments.contains(where: \.holdsHeartRate) { RideHoldFootnote() }
                }
            }
        } else {
            CapyCard {
                Text("This ride has no segments.")
                    .font(.capyRowTitle)
                    .foregroundStyle(CapyTheme.muted)
            }
        }
    }
}

// MARK: - Skipped segments (issue #828)

extension RideDayScreen {
    /// Issue #828: the segments skipped on the live ride so far, named, for the summary.
    fileprivate func skippedSegments(_ day: TrainingDay) -> [SkippedSegment] {
        guard !day.isFreeRide else { return [] }
        let segments = day.effectiveRideSegments
        return RideSkipGuard.skipped(
            planned: segments.map(\.seconds),
            skips: ActiveRideState.skips(in: rideStateRaw, forDayID: dayID),
            at: liveElapsed
        ).map { skip in
            let name = segments.indices.contains(skip.index) ? segments[skip.index].name : ""
            return SkippedSegment(
                name: name.isEmpty ? String(localized: "Segment \(skip.index + 1)") : name, skip: skip
            )
        }
    }
}

// MARK: - Day's form (issue #462)

extension RideDayScreen {
    /// Issue #463: a ride written in watts can join the athlete's own library, relative to the
    /// profile it was (or would be) ridden with. One template per day; saving again updates it.
    @ViewBuilder
    fileprivate func saveTemplateButton(_ day: TrainingDay) -> some View {
        let profile = day.rideScaling?.profile ?? currentPowerProfile
        let owner = profiles.ownProfile
        if day.rideTemplateId == nil, let owner,
           let template = RideTemplate.custom(
               id: "custom-\(day.id.uuidString.lowercased())",
               name: day.rideTitle,
               // Issue #1112 (review N4): the plan as written, without the day's form, the
               // heart-rate brake's steps or the form changes taken during the ride.
               from: day.rideSegments, profile: profile
           ) {
            let isSaved = owner.customRideTemplates.contains { $0.id == template.id }
            Button {
                owner.saveCustomRideTemplate(template)
                modelContext.saveChanges()
            } label: {
                Label(
                    isSaved ? "Update in library" : "Save to library",
                    systemImage: isSaved ? "checkmark.circle" : "square.and.arrow.down"
                )
            }
        }
    }

    /// The day's form can be chosen until the ride starts, and only when it has watts to scale.
    private func offersForm(_ day: TrainingDay) -> Bool {
        guard allowsStart, day.status == .planned, !isUnderWay(day), day.startedAt == nil else { return false }
        if let template = day.rideTemplate { return template.segments.contains { $0.power != nil } }
        return day.rideSegments.contains { $0.power != nil || $0.ergWatts != nil }
    }

    var currentPowerProfile: PowerProfile? { profiles.ownProfile?.powerProfile }

    /// Before the ride: what the day's form can't fix (the form itself is the button beside
    /// Start, #999; Claude's rides are written in watts, so only "All values" applies to them, a
    /// library day (#463) adjusts each value). Afterwards: a chip with the form the ride ran at, if any.
    @ViewBuilder
    fileprivate func formSection(_ day: TrainingDay) -> some View {
        if offersForm(day) {
            if let template = day.rideTemplate {
                let resolution = template.resolve(profile: currentPowerProfile)
                if currentPowerProfile?.isComplete != true, !resolution.unresolved.isEmpty {
                    PowerProfileLink(RideHoldText.needsPowerProfile, systemImage: "info.circle")
                }
                // Issue #936: a hold segment that will ride without the hold (no LTHR or FTP) is
                // named before the start, as in the library.
                if !resolution.unheld.isEmpty {
                    PowerProfileLink(RideHoldText.needsThreshold, systemImage: "heart")
                }
            }
        } else if let scaling = day.rideScaling?.scaling, scaling.overallPercent != 0 {
            HStack(spacing: CapyTheme.space8) {
                CapyChip(label: String(localized: "Form \(PercentFormat.signed(scaling.overallPercent))"))
            }
        }
    }
}

/// Where a pushed workout route lands (issue #446): the ride screen for a cycling day, the strength
/// session otherwise. Every tab's `.workout` destination goes through here so a cycling day can
/// never open the strength card stack.
struct SessionDestination: View {
    let dayID: UUID
    let readOnly: Bool

    @Query private var days: [TrainingDay]

    var body: some View {
        if days.first(where: { $0.id == dayID })?.isCycling == true {
            RideDayScreen(dayID: dayID, hostsSession: !readOnly, allowsStart: !readOnly)
        } else {
            TrainingSessionScreen(dayID: dayID, readOnly: readOnly)
        }
    }
}

/// Where a plan-day route lands (issue #446): cycling days are read-only plans, so they show the
/// ride screen instead of the exercise editor.
struct PlanDayDestination: View {
    let dayID: UUID

    @Query private var days: [TrainingDay]

    var body: some View {
        if days.first(where: { $0.id == dayID })?.isCycling == true {
            RideDayScreen(dayID: dayID)
        } else {
            PlanDayScreen(dayID: dayID)
        }
    }
}

// MARK: - Status menu (issue #569)

extension RideDayScreen {
    /// Everything here but Delete is reversible, so only Delete asks first (issue #569), and
    /// Skip on a ride that is under way.
    private func statusMenu(_ day: TrainingDay) -> some View {
        Menu {
            if day.status == .planned, !day.isFreeRide {
                // Issue #1112: a ride under way is ended on its screen, where the summary keeps its
                // recording; "Log ride" would throw it away.
                if flow.offersLogRide(day) {
                    Button {
                        didSaveSummary = false
                        resumeOnCancel = false
                        summary = SummaryRequest(isLive: false)
                    } label: {
                        Label("Log ride", systemImage: "square.and.pencil")
                    }
                }
                Button {
                    // Skipping a ride that is under way (paused, on another route) throws away
                    // what was ridden, so that asks first.
                    if isUnderWay(day) {
                        confirmsSkip = true
                    } else {
                        skipRide(day)
                    }
                } label: {
                    Label("Skip ride", systemImage: "forward.end")
                }
                if RideBlockPlanner.isEditable(day) {
                    Button {
                        ridePick = .swap(dayID: day.id)
                    } label: {
                        Label("Swap ride", systemImage: "arrow.left.arrow.right")
                    }
                }
            } else {
                imageButtons(day)
                Button {
                    RideDayActions.reopen(day, context: modelContext)
                } label: {
                    Label("Reopen ride", systemImage: "arrow.uturn.backward")
                }
            }
            saveTemplateButton(day)
            Divider()
            Button("Delete ride", systemImage: "trash", role: .destructive) {
                dayToDelete = day
            }
        } label: {
            Label("Ride status", systemImage: "ellipsis")
        }
        // Issue #1098: the questions hang on the menu that asked them.
        .confirmationDialog("Skip this ride?", isPresented: $confirmsSkip, titleVisibility: .visible) {
            Button(String(localized: "Skip"), role: .destructive) { skipRide(day) }
            Button(String(localized: "Keep it"), role: .cancel) {}
        } message: {
            Text("What you've ridden so far is thrown away.")
        }
        .sessionDeleteConfirmation($dayToDelete)
    }
}

extension RideDayScreen {
    /// Issue #1043: the share image of a recorded ride, which used to sit as buttons under the
    /// ridden page.
    @ViewBuilder
    private func imageButtons(_ day: TrainingDay) -> some View {
        if day.status == .completed, day.rideResult != nil, rideImage.isAvailable {
            Button {
                rideImage.request = .share
            } label: {
                Label("As image", systemImage: "photo")
            }
            Button {
                rideImage.request = .saveToPhotos
            } label: {
                Label("Save to Photos", systemImage: "square.and.arrow.down")
            }
            Divider()
        }
    }
}

// MARK: - Save failure (review R-2)

extension RideDayScreen {
    struct FailedSave {
        let isLive: Bool
        let entry: RideDayActions.Entry
    }

    /// Review R-2: the failed summary once more; a second failure asks again.
    private func retrySave() {
        guard let failure = failedSave, let day else { return }
        finish(day, isLive: failure.isLive, entry: failure.entry)
        guard failedSave != nil else { return }
        // Re-present after the alert's own dismissal has gone through.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            showSaveFailure = true
        }
    }
}

/// Review R-2: a ride that couldn't be saved stays under way; nothing is lost by "Later".
private struct RideSaveFailureAlert: ViewModifier {
    @Binding var isPresented: Bool
    let onRetry: () -> Void
    let onLater: () -> Void

    func body(content: Content) -> some View {
        content.alert("Couldn't save the ride", isPresented: $isPresented) {
            Button(String(localized: "Try again"), action: onRetry)
            Button(String(localized: "Later"), role: .cancel, action: onLater)
        } message: {
            Text(String(localized: """
                The ride and its recording are kept. Try again, or free some storage on the \
                iPhone and end the ride once more.
                """))
        }
    }
}

/// The hairline between two rows of a table inside a card (issue #957): `separator`, 0.5 pt.
struct RideTableSeparator: View {
    var body: some View {
        Rectangle()
            .fill(CapyTheme.separator)
            .frame(height: CapyTheme.hairlineWidth)
            .accessibilityHidden(true)
    }
}
