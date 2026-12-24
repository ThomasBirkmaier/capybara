import Foundation
import Observation
import os
import CapybaraTraining

/// What a sensor backend reports (issue #449). Values arrive already parsed; the hub decides
/// which role they belong to.
enum SensorEvent {
    case availability(SensorHub.Availability)
    case discovered(SensorHub.Discovered)
    case connected(UUID)
    case disconnected(UUID)
    /// Issue #896: a paired device the phone doesn't know didn't turn up in the scan's time.
    case notFound(UUID)
    /// Issue #896: a wanted device the phone has no record of (a new iPhone, reset network
    /// settings). Only such a device may be recognised under a new identifier (code review N-B).
    case unknownToPhone(UUID)
    case reading(UUID, SensorReading)
    /// The trainer's answer to a control point command (issue #450).
    case controlResponse(UUID, TrainerControlResponse)
    /// The trainer was reset or another app took control (review R-5).
    case machineStatus(UUID, FitnessMachineStatus)
    /// The trainer's supported power range (review R-6).
    case powerRange(UUID, ClosedRange<Int>)
    /// The trainer's resistance level range (Fable review B5).
    case resistanceRange(UUID, ResistanceLevelRange)
    /// A device's Battery Level in percent (issue #928).
    case battery(UUID, Int)
}

/// The device layer behind the hub: CoreBluetooth on a phone, a simulated set of devices in the
/// simulator and in previews (`SimulatedSensorBackend`).
@MainActor
protocol SensorBackend: AnyObject {
    var onEvent: ((SensorEvent) -> Void)? { get set }
    /// Looks for trainers, power meters and heart-rate straps until `stopScan`.
    func startScan()
    func stopScan()
    /// Connects to `ids` and keeps reconnecting to them until `disconnectAll`.
    func connect(_ ids: [UUID])
    func disconnectAll()
    /// Writes `command` to the control point of trainer `id`; dropped when it isn't ready —
    /// the controller writes again after its timeout.
    func write(_ command: TrainerCommand, to id: UUID)
    /// Issue #928: reads the battery of the connected devices among `ids` again.
    func readBattery(_ ids: [UUID])
    /// Issue #928: connects to each of `ids` only to read its battery, then lets it go (the
    /// second pedal, the shifting, and paired devices while no ride holds them).
    func visitBattery(_ ids: [UUID])
}

/// The ride's sensors (issue #449): the paired devices, their connection state, the devices a
/// scan finds, the newest value per metric (`RideSensorFusion`) and the running ride's 1 Hz
/// recording (`RideRecorder`). The ride screen holds the devices while it is up and reads the
/// values once a second; Settings › Devices pairs and forgets devices.
///
/// The recording advances on every device notification as well as on the screen's tick, so it
/// keeps going with the screen locked (`bluetooth-central`), and is saved to its file
/// (`RideRecordingStore`) every 30 recorded seconds and when the screen or the app goes away.
///
/// Issue #450: the hub also steers the trainer (`TrainerController`): on every recorded second
/// it works out the ERG target from the ride's segments, skips and ERG | Free switch
/// (`RideErgPlan`, read from `ActiveRideState` so it holds with the screen locked), corrects it
/// against the pedals (`PowerMatch`) and writes the control point; a pause or a free segment
/// sets flat-road resistance, and the end of the ride hands control back. A free ride (#464)
/// steers from `ActiveRideState.freeRide`: its ERG watts, or in Free mode its resistance level.
///
/// The backend (and with it the Bluetooth permission prompt) is created only on first use — a
/// scan in Settings or a ride with paired devices — never at launch.
///
/// Issue #480: notifications advance the recording at most `notificationTickInterval` apart —
/// three devices notify several times a second, and a burst delivered after the app was away
/// must not keep the main thread from drawing. The ride screens call `didBecomeActive` on the
/// way back to the foreground; the hub logs (category `ride`) how long the first screen tick
/// took to follow and every tick slower than `slowTick`, to find the stall of the first real ride.
@Observable @MainActor final class SensorHub {
    /// Recorded seconds between two saves of the recording file (review R-8: 10 instead of 30,
    /// so an app kill costs at most that much).
    static let saveEvery = 10
    /// The one hub of the app: the launch picks a running ride up with it before any screen
    /// exists (review R-8), and the screens use the same one.
    static let shared = SensorHub()
    /// The shortest gap between two notification-driven ticks (issue #480).
    static let notificationTickInterval: TimeInterval = 0.25
    /// A tick slower than this is logged.
    static let slowTick: TimeInterval = 0.05
    static let log = Logger(subsystem: "com.thomasbirkmaier.capybara-ios", category: "ride")
    /// Review L4: a search in Settings › Devices ends on its own after this long.
    static let scanTimeout: Duration = .seconds(60)
    /// Review L8: how long the devices stay connected after the last holder let go, so a screen
    /// handing them to the next (Ride tab → ride) doesn't drop them in between.
    static let releaseGrace: Duration = .milliseconds(800)

    private(set) var availability: Availability = .unknown
    private(set) var paired: PairedSensors
    /// Only while a ride or the Ride tab holds the devices; empty otherwise.
    private(set) var links: [PairedSensors.Role: LinkState] = [:]
    private(set) var discovered: [Discovered] = []
    private(set) var isScanning = false
    /// Whether the trainer holds the ERG target, and why not — for the ride screen's hint.
    private(set) var trainerStatus: TrainerController.Status = .off
    /// The trainer refused a resistance level: Free mode rides on flat road (Fable review B5).
    private(set) var trainerRefusesResistance = false
    /// Issue #928: every device's last battery read (`SensorHub+Battery`).
    let batteries: DeviceBatteryStore

    // Read on the ride screen's 1 Hz tick, so updates don't need to invalidate views.
    @ObservationIgnored private var fusion = RideSensorFusion()
    /// Paired devices the backend reported the phone doesn't know (code review N-B).
    @ObservationIgnored private var unknownToPhone: Set<UUID> = []
    @ObservationIgnored private var recorder: RideRecorder?
    /// The ride's stopwatch, kept in step by the ride screen so a notification that arrives with
    /// the screen locked can still be placed on the ride's time.
    @ObservationIgnored private var clock: ActiveWorkoutState?
    /// The recorded seconds at the last save attempt — a failing save waits for the next mark too.
    @ObservationIgnored private var savedCount = 0
    /// The held ride's plan, for the ERG targets.
    @ObservationIgnored private var segments: [RideSegment] = []
    @ObservationIgnored private var trainer = TrainerController()
    /// The ride second and run state the trainer was last steered for — once a second is enough.
    @ObservationIgnored private var steeredSecond: Int?
    @ObservationIgnored private var steeredRunning: Bool?
    /// The ride state's JSON as last read, and what it decoded to (review R-12).
    @ObservationIgnored private var cachedRideRaw = ""
    @ObservationIgnored private var cachedRide: ActiveRideState?
    /// Wall and continuous time of the last tick, to notice a jump of the wall clock (review
    /// R-14). The continuous clock keeps counting while the device sleeps, unlike `now`.
    @ObservationIgnored private var lastTickClock: (wall: Date, continuous: ContinuousClock.Instant)?
    @ObservationIgnored private var backend: SensorBackend?
    @ObservationIgnored private let makeBackend: @MainActor () -> SensorBackend
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let recordings: RideRecordingStore
    /// What the hub writes to the stopwatch slot and the ride state (`RideRecordingFlow`), over
    /// the user defaults the screens observe.
    @ObservationIgnored private let flow: RideRecordingFlow
    /// How many ride screens hold the devices (a pushed ride and its host can overlap briefly).
    @ObservationIgnored private var rideHolds = 0
    /// How many screens keep the devices connected without a ride (the Ride tab, issue #485).
    @ObservationIgnored private var linkHolds = 0
    /// Review R-8: while set, one of `rideHolds` is the launch's own, for a ride picked up without
    /// its screen (`RidePickUp`); the first ride screen takes it over.
    @ObservationIgnored private var pickUp: RidePickUp.Phase?
    /// Everyone who wants the devices connected.
    var holds: Int { rideHolds + linkHolds }
    /// A ride screen (or a ride picked up at launch) holds the devices. The Ride tab's link hold
    /// doesn't count: a rebuild of the tabs only takes that one again (issue #954's scheme lock).
    var isHeldByRide: Bool { rideHolds > 0 }
    /// When a notification last advanced the recording (monotonic seconds).
    @ObservationIgnored private var lastNotificationTick: TimeInterval?
    /// Set by `didBecomeActive`, cleared by the next screen tick, which logs the gap.
    @ObservationIgnored private var activatedAt: TimeInterval?
    /// Notifications handled since `activatedAt`.
    @ObservationIgnored private var notificationsSinceActivation = 0
    /// Review L4: tells a search's timeout whether it is still the search it was started for.
    @ObservationIgnored private var scanRun = 0
    /// Issue #897: when a ride idling in the background lets its devices go.
    @ObservationIgnored private var rest = RideDeviceRest()
    /// Issue #897: the devices went while a ride screen still holds them; the front brings them back.
    @ObservationIgnored private(set) var isResting = false
    /// Issue #962: the ride's Live Activity, shown while a ride screen holds the devices.
    @ObservationIgnored private let rideActivity = RideLiveActivityController()
    /// Issue #1058: the notification that calls the rider back once the app stops recording a ride.
    @ObservationIgnored let callBack = RideWatchdogNotice()

    init(
        defaults: UserDefaults = .standard,
        recordings: RideRecordingStore = .standard(),
        makeBackend: (@MainActor () -> SensorBackend)? = nil
    ) {
        self.defaults = defaults
        self.recordings = recordings
        flow = RideRecordingFlow(slots: StoredSessionSlots(defaults: defaults))
        self.makeBackend = makeBackend ?? SensorHub.defaultBackend
        paired = PairedSensors.decode(defaults.string(forKey: PairedSensors.storageKey) ?? "")
        batteries = DeviceBatteryStore(defaults: defaults)
        #if DEBUG
        // Design shots (issue #1078): a ride the tour starts finds the simulated devices paired,
        // for this launch only (nothing is written), so its screen shows live values.
        if CommandLine.arguments.contains("-pairSimulatedSensors"), paired.isEmpty {
            paired = SimulatedSensorBackend.pairedForTour
        }
        #endif
    }

    private static func defaultBackend() -> SensorBackend {
        #if targetEnvironment(simulator)
        return SimulatedSensorBackend()
        #else
        #if DEBUG
        if CommandLine.arguments.contains("-simulateSensors") { return SimulatedSensorBackend() }
        #endif
        return BluetoothSensorBackend()
        #endif
    }

    func ensureBackend() -> SensorBackend {
        if let backend { return backend }
        let created = makeBackend()
        created.onEvent = { [weak self] event in self?.handle(event) }
        backend = created
        return created
    }

    /// Monotonic seconds for the freshness of values.
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    // MARK: - Ride

    /// The value the ride shows for `metric`, or nil without a fresh one.
    func value(_ metric: TargetCorridor.Metric) -> RideLiveReadings.Value? {
        fusion.current(metric, at: now)
    }

    /// The last three seconds' mean of `value` (issue #481) — what the ride screen shows.
    func average(_ metric: TargetCorridor.Metric) -> RideLiveReadings.Value? {
        fusion.average(metric, at: now)
    }

    /// Connects the paired devices and continues (or starts) the recording of `dayID`'s ride,
    /// steering the trainer through `segments`. Balanced by `release(dayID:)`.
    func hold(dayID: UUID, clock: ActiveWorkoutState?, segments: [RideSegment]) {
        // A ride screen takes the launch's hold over (review R-8); the devices stay connected.
        let takesOver = pickUp != nil
        if takesOver {
            // Another ride's screen takes the devices from a picked-up ride: nothing records
            // that ride any more, so its stopwatch pauses, as when its own screen is left.
            if let ridden = recorder?.dayID, ridden != dayID {
                flow.pausePickedUp(dayID: ridden, now: Date())
            }
            pickUp = nil
            rideHolds -= 1
        }
        rideHolds += 1
        self.clock = clock
        self.segments = segments
        if recorder?.dayID != dayID {
            releaseTrainer()
            saveRecording()
            var resumed = recordings.load(dayID: dayID) ?? RideSamples()
            // After an app kill the stopwatch restarts from its last crash anchor; seconds the
            // file holds beyond it would otherwise sit ahead of the ride's time.
            if let clock, clock.dayId == dayID {
                resumed = resumed.prefix(Int(clock.elapsed(at: Date()).rounded(.up)))
            }
            recorder = RideRecorder(dayID: dayID, resuming: resumed)
            savedCount = resumed.count
            // Issue #1112 (review F5): a clock change since another ride's last tick isn't a jump
            // of this ride's stopwatch.
            lastTickClock = nil
        }
        if isResting {
            wake()
        } else if !takesOver {
            connectIfFirst()
        }
    }

    /// The last ride screen going away saves the recording and hands the trainer back; the
    /// devices go too unless the Ride tab still holds them.
    func release(dayID: UUID) {
        guard rideHolds > 0 else { return }
        rideHolds -= 1
        guard rideHolds == 0 else { return }
        // Issue #962: the ride's Live Activity goes with the last ride screen.
        rideActivity.end()
        // Review R-9: whatever ride the recorder holds is saved before it goes — with holders of
        // two days overlapping, the last one to leave may not be the recorder's own.
        saveRecording()
        let handedBack = releaseTrainer()
        recorder = nil
        clock = nil
        segments = []
        lastTickClock = nil
        callBack.cancel()
        guard linkHolds == 0 else { return }
        disconnect(afterTrainerReset: handedBack)
    }

    /// Keeps the paired devices connected without a ride (issue #485): the Ride tab shows them
    /// green before the start. Nothing is recorded and the trainer isn't steered. Balanced by
    /// `releaseLinks()`.
    func holdLinks() {
        linkHolds += 1
        if isResting { wake() } else { connectIfFirst() }
    }

    func releaseLinks() {
        guard linkHolds > 0 else { return }
        linkHolds -= 1
        guard holds == 0 else { return }
        disconnect(afterTrainerReset: false)
    }

    /// The ride's plan changed — a library ride's segments are only resolved at the start.
    func updatePlan(_ segments: [RideSegment]) {
        self.segments = segments
    }

    /// The first holder connects the paired devices; later ones find them connected already.
    private func connectIfFirst() {
        guard holds == 1, !paired.isEmpty else { return }
        for role in paired.devices.keys { links[role] = .connecting }
        ensureBackend().connect(paired.devices.values.map(\.id))
        pollBatteries()
    }

    /// Lets the devices go once nobody holds them. Review L8: always after a short grace, which
    /// also gives a trainer reset the moment it needs to arrive; a new holder in between keeps them.
    private func disconnect(afterTrainerReset handedBack: Bool) {
        isResting = false
        links = [:]
        fusion = RideSensorFusion()
        Task { [weak self] in
            try? await Task.sleep(for: Self.releaseGrace)
            guard let self, self.holds == 0 else { return }
            self.backend?.disconnectAll()
        }
    }

    /// Keeps the recording on the ride's time; the ride screen calls it on every stopwatch change.
    func updateClock(_ state: ActiveWorkoutState?) {
        clock = state
        recordTick()
    }

    /// The ride screen came back to the foreground (issue #480): catches the recording up at
    /// once and starts the measurement of the next screen tick.
    func didBecomeActive() {
        activatedAt = now
        notificationsSinceActivation = 0
        Self.log.notice("Ride screen active again")
        rest.becameActive()
        if isResting { wake() }
        recordTick()
    }

    /// Issue #897: the ride screen went to the background. A ride that doesn't run lets its
    /// devices go after `RideDeviceRest.grace`; the check also runs once that time is up, for
    /// devices that stay silent and so bring no tick.
    func didEnterBackground() {
        rest.enteredBackground(at: now)
        saveRecording()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(RideDeviceRest.grace + 1))
            self?.recordTick()
        }
    }

    /// Issue #897: the devices go while the ride screen stays; the recording is in its file and
    /// the trainer handed back first.
    private func restDevices() {
        isResting = true
        Self.log.notice("Ride idle in the background; letting the devices go")
        saveRecording()
        let handedBack = releaseTrainer()
        links = links.mapValues { _ in .connecting }
        fusion = RideSensorFusion()
        Task { [weak self] in
            if handedBack { try? await Task.sleep(for: Self.releaseGrace) }
            guard let self, self.isResting else { return }
            self.backend?.disconnectAll()
        }
    }

    /// Issue #897: back in the front (or a new holder): the resting devices connect again.
    private func wake() {
        isResting = false
        guard holds > 0, !paired.isEmpty else { return }
        Self.log.notice("Connecting the ride's devices again")
        for role in paired.devices.keys { links[role] = .connecting }
        ensureBackend().connect(paired.devices.values.map(\.id))
        pollBatteries()
    }

    /// The ride screen's once-a-second tick: records like any tick and, after a return to the
    /// foreground, logs how long it took to come.
    func screenTick() {
        if let activatedAt {
            let delay = now - activatedAt
            self.activatedAt = nil
            let notifications = notificationsSinceActivation
            Self.log.notice(
                "First ride tick after \(delay, format: .fixed(precision: 2)) s, \(notifications) notifications"
            )
        }
        recordTick()
    }

    /// Records up to the ride's current second and steers the trainer — from the screen's tick
    /// and from notifications.
    func recordTick() {
        let began = now
        defer {
            let duration = now - began
            if duration > Self.slowTick {
                Self.log.notice("Slow ride tick: \(duration * 1_000, format: .fixed(precision: 0)) ms")
            }
        }
        followPickedUpRide()
        pollBatteries()
        // Issue #1058: a pick-up still waiting for the rider keeps what the ended app left pending.
        if pickUp.map({ $0 == .riding }) ?? true {
            callBack.refresh(clock: clock, dayID: recorder?.dayID, links: links)
        }
        if !isResting, rideHolds > 0, pickUp == nil,
           rest.devicesRest(isRunning: clock?.isRunning == true, at: now) {
            restDevices()
        }
        // Issue #1112 (review F5): a tick without a ride to follow forgets the last one, so a clock
        // change before the next start isn't taken for a jump of its stopwatch.
        guard var recorder, var clock, clock.dayId == recorder.dayID else {
            lastTickClock = nil
            return
        }
        let wall = Date()
        if let corrected = correctClockJump(clock, at: wall) { clock = corrected }
        // Review R-7: the plan's end pauses the ride here too, so a locked screen ends it alike.
        let planEnd = RidePlanEnd.paused(
            clock, planned: segments.map(\.seconds), skips: rideState(for: recorder.dayID)?.skips ?? [], at: wall
        )
        let elapsed = (planEnd ?? clock).elapsed(at: wall)
        steerTrainer(elapsed: elapsed, isRunning: clock.isRunning && planEnd == nil, force: false)
        // Issue #962: the held, still open ride on the Lock Screen; the controller sends only what
        // `RideActivityContent.shouldSend` lets through.
        if rideHolds > 0, let ride = rideState(for: recorder.dayID) {
            rideActivity.show(segments: segments, ride: ride, clock: planEnd ?? clock,
                              powerWatts: average(.power)?.value, dayID: recorder.dayID, now: wall)
        }
        guard clock.isRunning else { return }
        defer { if let planEnd { pauseAtPlanEnd(planEnd, from: clock) } }
        let instant = now
        // Without a connected trainer nothing says how a segment would have run.
        let erg = connectedTrainerID == nil ? nil : trainer.isErg
        recorder.advance(
            to: elapsed, erg: erg, speedKmh: fusion.speedKmh(at: instant),
            balanceLeft: fusion.balanceLeft(at: instant)
        ) {
            fusion.current($0, at: instant)
        }
        self.recorder = recorder
        if recorder.samples.count - savedCount >= Self.saveEvery { saveRecording() }
    }

    /// Writes the running recording to its file (skipped without values), and moves the ride's
    /// crash anchor along: with the screen locked only the hub sees the ride running, and an app
    /// kill must not restart the stopwatch behind what the file holds. The anchor moves also
    /// without values, for a ride without devices (Fable review B4).
    func saveRecording() {
        guard let recorder else { return }
        savedCount = recorder.samples.count
        if recorder.samples.hasValues { recordings.save(recorder.samples, dayID: recorder.dayID) }
        // The same heartbeat the ride screen writes every 10 s.
        flow.markSeenRunning(dayID: recorder.dayID, clock: clock, now: Date())
    }

    /// The recording of `dayID`'s ride so far — the running one, else what its file holds.
    func recording(for dayID: UUID) -> RideSamples {
        if let recorder, recorder.dayID == dayID { return recorder.samples }
        return recordings.load(dayID: dayID) ?? RideSamples()
    }

    // MARK: - Trainer

    /// Applies a change of the ride's ERG | Free switch or skips right away instead of on the
    /// next second.
    func steerNow() {
        guard let recorder, let clock, clock.dayId == recorder.dayID else { return }
        steerTrainer(elapsed: clock.elapsed(at: Date()), isRunning: clock.isRunning, force: true)
    }

    private var connectedTrainerID: UUID? {
        guard links[.trainer] == .connected else { return nil }
        return paired[.trainer]?.id
    }

    private func steerTrainer(elapsed: TimeInterval, isRunning: Bool, force: Bool) {
        guard let recorder, let trainerID = connectedTrainerID else { return }
        let second = Int(elapsed.rounded(.down))
        let isNewSecond = second != steeredSecond
        if force || isNewSecond || isRunning != steeredRunning {
            steeredSecond = second
            steeredRunning = isRunning
            let ride = rideState(for: recorder.dayID)
            // Issue #464: a free ride steers from its own settings, not from segments.
            let freeRide = ride?.freeRide
            let target = freeRide.map { isRunning ? $0.ergTarget : nil } ?? RideErgPlan.target(
                segments: segments,
                skips: ride?.skips ?? [],
                override: ride?.modeOverride,
                elapsed: elapsed, isRunning: isRunning
            )
            let resistance = isRunning ? freeRide?.resistanceTarget : nil
            let instant = now
            let pedals = fusion.current(.power, at: instant).flatMap { $0.source == .pedals ? $0.value : nil }
            trainer.update(
                target: target, resistance: resistance, pedals: pedals, at: instant, sample: isNewSecond
            )
        }
        writeTrainerCommand(to: trainerID)
    }

    /// The stored ride state of `dayID` (review R-12): decoded only when the stored JSON changed,
    /// not on every steering second.
    private func rideState(for dayID: UUID) -> ActiveRideState? {
        let raw = defaults.string(forKey: ActiveRideState.storageKey) ?? ""
        if raw != cachedRideRaw {
            cachedRideRaw = raw
            cachedRide = ActiveRideState.decode(raw)
        }
        guard let cachedRide, cachedRide.dayId == dayID else { return nil }
        return cachedRide
    }

    private func writeTrainerCommand(to id: UUID) {
        if let command = trainer.next(at: now) { backend?.write(command, to: id) }
        publishTrainerStatus()
    }

    /// Hands control back (best effort — the trainer also lets go when the connection ends);
    /// true when a reset went out.
    @discardableResult
    private func releaseTrainer() -> Bool {
        let command = trainer.release()
        steeredSecond = nil
        steeredRunning = nil
        publishTrainerStatus()
        guard let command, let id = paired[.trainer]?.id, let backend else { return false }
        backend.write(command, to: id)
        return true
    }

    private func publishTrainerStatus() {
        if trainerStatus != trainer.status { trainerStatus = trainer.status }
        if trainerRefusesResistance != trainer.refusesResistance {
            trainerRefusesResistance = trainer.refusesResistance
        }
    }

    /// A fresh start: whatever an earlier attempt recorded is dropped.
    func startFreshRecording(dayID: UUID) {
        clearRecording(dayID: dayID)
    }

    /// The ride was saved onto its day, or thrown away: its file goes. The clock is dropped too,
    /// so a notification arriving before the screen catches up can't record the ride again;
    /// the next stopwatch change (`updateClock`) brings it back.
    func clearRecording(dayID: UUID) {
        recordings.delete(dayID: dayID)
        // Issue #962: a saved or thrown-away ride takes its Live Activity with it.
        rideActivity.end(dayID: dayID)
        if recorder?.dayID == dayID {
            recorder = RideRecorder(dayID: dayID)
            savedCount = 0
            clock = nil
            releaseTrainer()
            callBack.cancel()
        }
    }

    // MARK: - Events

    private func handle(_ event: SensorEvent) {
        switch event {
        case .availability(let availability):
            availabilityChanged(availability)
        case .discovered(let device):
            upsertDiscovered(device)
            recognize(device)
        case .connected(let id):
            if let role = paired.role(of: id), holds > 0 { links[role] = .connected }
        case .disconnected(let id):
            deviceDisconnected(id)
        case .notFound(let id):
            deviceNotFound(id)
        case .unknownToPhone(let id):
            unknownToPhone.insert(id)
        case let .reading(id, reading):
            handleReading(reading, from: id)
        case .controlResponse, .machineStatus, .powerRange, .resistanceRange:
            handleTrainerEvent(event)
        case let .battery(id, level):
            recordBattery(level, from: id)
        }
    }

    /// Fuses a reading at once and lets it advance the recording at most every
    /// `notificationTickInterval` (issue #480).
    private func handleReading(_ reading: SensorReading, from id: UUID) {
        guard let role = paired.role(of: id), holds > 0 else { return }
        let instant = now
        fusion.ingest(reading, from: id, role: role, at: instant)
        if activatedAt != nil { notificationsSinceActivation += 1 }
        // The values are fused at once; the recording only needs to catch up a few times a
        // second, and the screen's tick covers the rest.
        if let last = lastNotificationTick, instant - last < Self.notificationTickInterval, instant >= last {
            return
        }
        lastNotificationTick = instant
        recordTick()
    }

    /// Issue #896: the ride says to pair the device again.
    private func deviceNotFound(_ id: UUID) {
        guard let role = paired.role(of: id), holds > 0, links[role] != .connected else { return }
        links[role] = .notFound
    }

    /// A dropped device stops counting at once; a dropped trainer forgets its commands.
    private func deviceDisconnected(_ id: UUID) {
        guard let role = paired.role(of: id) else { return }
        if holds > 0 { links[role] = .connecting }
        fusion.drop(id, role: role)
        guard role == .trainer else { return }
        trainer.trainerDisconnected()
        publishTrainerStatus()
    }

    /// A device seen again during a scan replaces its earlier entry (name or kinds may change).
    private func upsertDiscovered(_ device: Discovered) {
        if let index = discovered.firstIndex(where: { $0.id == device.id }) {
            discovered[index] = device
        } else {
            discovered.append(device)
        }
    }
}

// MARK: - The trainer's events

extension SensorHub {
    /// The trainer's answers, status changes and power and resistance ranges (issue #450, review
    /// R-5/R-6, Fable review B5).
    private func handleTrainerEvent(_ event: SensorEvent) {
        switch event {
        case let .controlResponse(id, response):
            guard paired.role(of: id) == .trainer, rideHolds > 0 else { return }
            trainer.received(response, at: now)
            writeTrainerCommand(to: id)
        case let .machineStatus(id, change):
            guard paired.role(of: id) == .trainer, rideHolds > 0 else { return }
            trainer.machineStatus(change)
            writeTrainerCommand(to: id)
        case let .powerRange(id, range):
            guard paired.role(of: id) == .trainer else { return }
            trainer.setPowerRange(range)
        case let .resistanceRange(id, range):
            guard paired.role(of: id) == .trainer else { return }
            trainer.setResistanceRange(range)
        default:
            break
        }
    }
}

// MARK: - Settings: searching, pairing and forgetting devices

extension SensorHub {
    func startScan() {
        discovered = []
        isScanning = true
        ensureBackend().startScan()
        // Review L4: the search doesn't run on for ever.
        scanRun &+= 1
        let run = scanRun
        Task { [weak self] in
            try? await Task.sleep(for: Self.scanTimeout)
            guard let self, self.scanRun == run else { return }
            self.stopScan()
        }
    }

    fileprivate func availabilityChanged(_ availability: Availability) {
        self.availability = availability
        // Without Bluetooth a scan can't run; don't leave it looking busy.
        if availability != .ready, availability != .unknown { stopScan() }
        // Issue #928: the batteries asked for before Bluetooth was ready are read now.
        if availability == .ready { pollBatteries() }
    }

    func stopScan() {
        guard isScanning else { return }
        isScanning = false
        backend?.stopScan()
    }

    func pair(_ device: Discovered, as role: PairedSensors.Role) {
        paired.pair(PairedSensors.Device(id: device.id, name: device.name), as: role)
        if role == .powerMeter { pairPedalPartnerIfOne() }
        save()
        connectChanged()
        DeviceBatteryAlerts.askOnce()
    }

    func forget(_ role: PairedSensors.Role) {
        paired.forget(role)
        links[role] = nil
        save()
        connectChanged()
    }

    /// Issue #928: the Di2, read for its battery only; read once at once.
    func pairShifting(_ device: Discovered) {
        paired.pairShifting(PairedSensors.Device(id: device.id, name: device.name))
        save()
        connectChanged()
        visitBatteryNow(device.id)
        DeviceBatteryAlerts.askOnce()
    }

    func forgetShifting() {
        paired.forgetShifting()
        save()
    }

    /// Issue #928: the right pedal of the paired power meter, read for its battery only.
    func pairPedalPartner(_ device: Discovered) {
        paired.pairPedalPartner(PairedSensors.Device(id: device.id, name: device.name))
        save()
        visitBatteryNow(device.id)
    }

    /// Pairs the second pedal when the search found exactly one that fits.
    private func pairPedalPartnerIfOne() {
        let found = discovered.map {
            PedalPartnerCandidate(id: $0.id, name: $0.name, offersBattery: $0.offersBattery)
        }
        guard let partner = paired.pedalPartner(among: found),
              let device = discovered.first(where: { $0.id == partner.id }) else { return }
        pairPedalPartner(device)
    }

    /// Review L3: pairing or forgetting takes effect at once while the devices are held, not only
    /// at the next connect; the backend lets a device that is no longer wanted go.
    private func connectChanged() {
        guard holds > 0 else { return }
        links = links.filter { paired[$0.key] != nil }
        for role in paired.devices.keys where links[role] == nil || links[role] == .notFound {
            links[role] = .connecting
        }
        ensureBackend().connect(paired.devices.values.map(\.id))
    }

    /// Issue #896: a paired device the phone knows under another identifier now (a new iPhone,
    /// reset network settings) is recognised by its name and service, and paired under the new one.
    /// Code review N-B: only a paired device the phone has no record of; one that is merely
    /// switched off keeps its pairing, even when another device of the same name turns up.
    private func recognize(_ device: Discovered) {
        // Issue #928: the right pedal turns up in the same search as the left one.
        if isScanning, paired.pedalPartner == nil, device.offersBattery { pairPedalPartnerIfOne() }
        guard holds > 0 else { return }
        let notConnected = Set(links.filter { link in
            link.value != .connected && paired.devices[link.key].map { unknownToPhone.contains($0.id) } == true
        }.map(\.key))
        guard let role = paired.recognized(
            id: device.id, name: device.isNamed ? device.name : nil, offering: device.roles, notConnected: notConnected
        ) else { return }
        Self.log.notice("Paired device found under a new identifier; pairing moved to it")
        paired.pair(PairedSensors.Device(id: device.id, name: device.name), as: role)
        save()
        links[role] = .connecting
        connectChanged()
    }

    func save() {
        defaults.set(paired.encoded(), forKey: PairedSensors.storageKey)
    }
}

// MARK: - Picking a ride up after the app was ended (review R-8), plan end (R-7), clock (R-14)

extension SensorHub {
    /// Review R-8: picks up a ride that was running when iOS ended the app, before any screen
    /// exists — also at a launch in the background by Bluetooth state restoration, where the
    /// central manager's restore identifier hands back the connections iOS kept. The stopwatch
    /// stops at the ride's last sign of life and runs on once the rider pedals (`RidePickUp`).
    func resumeRideAtLaunch(dayID: UUID, segments: [RideSegment]) {
        guard rideHolds == 0, let picked = flow.pickUpAtLaunch(dayID: dayID, now: Date()) else { return }
        hold(dayID: dayID, clock: picked.clock, segments: segments)
        pickUp = picked.phase
        Self.log.notice("Ride picked up at launch; waiting for the rider")
        // Without any device speaking no tick comes, so the wait also ends on its own.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(RidePickUp.wait + 1))
            self?.followPickedUpRide()
        }
    }

    /// The ride that was picked up at launch and runs again, if any — the launch's healing must
    /// leave its running stopwatch alone.
    var ridingPickedUpDayID: UUID? {
        pickUp == .riding ? recorder?.dayID : nil
    }

    /// The pedals or the trainer measure pedalling right now (a strap alone doesn't count).
    private var isPedalling: Bool {
        let instant = now
        return (fusion.current(.power, at: instant)?.value ?? 0) > 0
            || (fusion.current(.cadence, at: instant)?.value ?? 0) > 0
    }

    /// One step of the pick-up: wait, resume on pedalling, follow the running stopwatch, or let
    /// the devices go.
    private func followPickedUpRide() {
        guard let phase = pickUp, let dayID = recorder?.dayID else { return }
        switch flow.followPickedUp(dayID: dayID, phase: phase, isPedalling: isPedalling, now: Date()) {
        case .wait:
            return
        case .resume(let resumed):
            clock = resumed
            pickUp = .riding
            Self.log.notice("Picked-up ride resumed: the rider pedals")
        case .follow(let running):
            clock = running
            pickUp = .riding
        case .end:
            pickUp = nil
            Self.log.notice("Picked-up ride not ridden on; letting the devices go")
            release(dayID: dayID)
            // Issue #1058: iOS brought the app back without the rider; they hear of it now. Issue
            // #1112 (review F2): only when the rider never came back; a ride followed to its
            // plan's end (or saved elsewhere) was recorded in full.
            if case .waiting = phase { callBack.postIfInBackground() }
        }
    }

    /// Review R-7: stores the pause at the plan's end, unless the stopwatch changed meanwhile.
    private func pauseAtPlanEnd(_ paused: ActiveWorkoutState, from running: ActiveWorkoutState) {
        guard flow.store(paused, replacing: running) else { return }
        Self.log.notice("Plan ended; ride paused at its end")
        clock = paused
        saveRecording()
    }

    /// Review R-14: the stopwatch moved by a jump of the wall clock since the last tick, stored
    /// so the screens show it too; nil without a jump.
    private func correctClockJump(_ state: ActiveWorkoutState, at wall: Date) -> ActiveWorkoutState? {
        let continuous = ContinuousClock.now
        defer { lastTickClock = (wall, continuous) }
        guard let last = lastTickClock else { return nil }
        let passed = last.continuous.duration(to: continuous).components
        let monotonicDelta = Double(passed.seconds) + Double(passed.attoseconds) / 1e18
        guard let corrected = StopwatchClockJump.corrected(
                state, wallDelta: wall.timeIntervalSince(last.wall), monotonicDelta: monotonicDelta
              ),
              flow.store(corrected, replacing: state)
        else { return nil }
        Self.log.notice("Wall clock jumped; stopwatch anchor moved")
        clock = corrected
        return corrected
    }
}

/// The hub keeps the ride recordings the session flows start over and drop (issue #676).
extension SensorHub: RideRecordings {}
