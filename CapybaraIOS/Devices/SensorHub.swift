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
    case reading(UUID, SensorReading)
    /// The trainer's answer to a control point command (issue #450).
    case controlResponse(UUID, TrainerControlResponse)
    /// The trainer was reset or another app took control (review R-5).
    case machineStatus(UUID, FitnessMachineStatus)
    /// The trainer's supported power range (review R-6).
    case powerRange(UUID, ClosedRange<Int>)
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
    enum Availability: Equatable {
        case unknown
        case ready
        case poweredOff
        case unauthorized
        case unsupported
    }

    enum LinkState: Equatable {
        /// Waiting for the device to appear (also after a drop — CoreBluetooth retries on its own).
        case connecting
        case connected
    }

    struct Discovered: Identifiable, Equatable {
        let id: UUID
        var name: String
        /// The roles the device advertises a service for.
        var roles: Set<PairedSensors.Role>
        var rssi: Int
    }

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

    private(set) var availability: Availability = .unknown
    private(set) var paired: PairedSensors
    /// Only while a ride or the Ride tab holds the devices; empty otherwise.
    private(set) var links: [PairedSensors.Role: LinkState] = [:]
    private(set) var discovered: [Discovered] = []
    private(set) var isScanning = false
    /// Whether the trainer holds the ERG target, and why not — for the ride screen's hint.
    private(set) var trainerStatus: TrainerController.Status = .off

    // Read on the ride screen's 1 Hz tick, so updates don't need to invalidate views.
    @ObservationIgnored private var fusion = RideSensorFusion()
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
    private var holds: Int { rideHolds + linkHolds }
    /// When a notification last advanced the recording (monotonic seconds).
    @ObservationIgnored private var lastNotificationTick: TimeInterval?
    /// Set by `didBecomeActive`, cleared by the next screen tick, which logs the gap.
    @ObservationIgnored private var activatedAt: TimeInterval?
    /// Notifications handled since `activatedAt`.
    @ObservationIgnored private var notificationsSinceActivation = 0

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

    private func ensureBackend() -> SensorBackend {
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
        }
        if !takesOver { connectIfFirst() }
    }

    /// The last ride screen going away saves the recording and hands the trainer back; the
    /// devices go too unless the Ride tab still holds them.
    func release(dayID: UUID) {
        guard rideHolds > 0 else { return }
        rideHolds -= 1
        guard rideHolds == 0 else { return }
        // Review R-9: whatever ride the recorder holds is saved before it goes — with holders of
        // two days overlapping, the last one to leave may not be the recorder's own.
        saveRecording()
        let handedBack = releaseTrainer()
        recorder = nil
        clock = nil
        segments = []
        guard linkHolds == 0 else { return }
        disconnect(afterTrainerReset: handedBack)
    }

    /// Keeps the paired devices connected without a ride (issue #485): the Ride tab shows them
    /// green before the start. Nothing is recorded and the trainer isn't steered. Balanced by
    /// `releaseLinks()`.
    func holdLinks() {
        linkHolds += 1
        connectIfFirst()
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
    }

    /// Lets the devices go once nobody holds them.
    private func disconnect(afterTrainerReset handedBack: Bool) {
        links = [:]
        fusion = RideSensorFusion()
        guard handedBack else {
            backend?.disconnectAll()
            return
        }
        // Give the reset a moment to reach the trainer before the connection goes.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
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
        recordTick()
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
        guard var recorder, var clock, clock.dayId == recorder.dayID else { return }
        let wall = Date()
        if let corrected = correctClockJump(clock, at: wall) { clock = corrected }
        // Review R-7: the plan's end pauses the ride here too, so a locked screen ends it alike.
        let planEnd = RidePlanEnd.paused(
            clock, planned: segments.map(\.seconds), skips: rideState(for: recorder.dayID)?.skips ?? [], at: wall
        )
        let elapsed = (planEnd ?? clock).elapsed(at: wall)
        steerTrainer(elapsed: elapsed, isRunning: clock.isRunning && planEnd == nil, force: false)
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

    /// Writes the running recording to its file (no-op without values), and moves the ride's
    /// crash anchor along: with the screen locked only the hub sees the ride running, and an app
    /// kill must not restart the stopwatch behind what the file holds.
    func saveRecording() {
        guard let recorder, recorder.samples.hasValues else { return }
        savedCount = recorder.samples.count
        recordings.save(recorder.samples, dayID: recorder.dayID)
        // The same heartbeat the ride screen writes every 10 s.
        if let clock, clock.dayId == recorder.dayID, clock.isRunning {
            flow.markSeenRunning(dayID: recorder.dayID, now: Date())
        }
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
        if recorder?.dayID == dayID {
            recorder = RideRecorder(dayID: dayID)
            savedCount = 0
            clock = nil
            releaseTrainer()
        }
    }

    // MARK: - Settings

    func startScan() {
        discovered = []
        isScanning = true
        ensureBackend().startScan()
    }

    func stopScan() {
        guard isScanning else { return }
        isScanning = false
        backend?.stopScan()
    }

    func pair(_ device: Discovered, as role: PairedSensors.Role) {
        paired.pair(PairedSensors.Device(id: device.id, name: device.name), as: role)
        save()
    }

    func forget(_ role: PairedSensors.Role) {
        paired.forget(role)
        links[role] = nil
        save()
    }

    private func save() {
        defaults.set(paired.encoded(), forKey: PairedSensors.storageKey)
    }

    // MARK: - Events

    private func handle(_ event: SensorEvent) {
        switch event {
        case .availability(let availability):
            self.availability = availability
            // Without Bluetooth a scan can't run; don't leave it looking busy.
            if availability != .ready, availability != .unknown { stopScan() }
        case .discovered(let device):
            upsertDiscovered(device)
        case .connected(let id):
            if let role = paired.role(of: id), holds > 0 { links[role] = .connected }
        case .disconnected(let id):
            deviceDisconnected(id)
        case let .reading(id, reading):
            handleReading(reading, from: id)
        case .controlResponse, .machineStatus, .powerRange:
            handleTrainerEvent(event)
        }
    }

    /// The trainer's answers, status changes and power range (issue #450, review R-5/R-6).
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
        default:
            break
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
