import Foundation
@testable import CapybaraTraining

/// A whole ride in simulated time (issue #663): a `VirtualRider` on `VirtualSensors`, read and
/// steered by the app's real pieces — `RideSensorFusion`, `RideRecorder`, `RideErgPlan`,
/// `TrainerController` with its `PowerMatch`, `RidePlanEnd` and the stopwatch state.
///
/// What ties those together in the app is `SensorHub`, which lives in the app shell and can't be
/// built here. `handle`, `recordTick` and `steerTrainer` below mirror the hub's methods of the
/// same names step by step; when the hub's order changes, change it here too. Left out: the
/// hub's UserDefaults (skips, the ERG | Free switch, free rides) and the pick-up after an app
/// kill.
///
/// Time moves in quarter seconds. One row per second (`seconds`) says what was planned and what
/// the trainer and the rider really did, for the checks at the end.
@MainActor
final class RideSimulation {
    enum Action {
        case fault(VirtualSensors.Fault)
        /// The rider taps Pause / Resume.
        case pause
        case resume
    }

    struct Second {
        /// Seconds since the ride's start on the wall clock (pauses included).
        var time: Int
        /// The ERG target the plan wants now; nil in free segments, paused and after the plan.
        var target: Int?
        /// Whether the trainer holds an ERG target, and which.
        var trainerHoldsErg: Bool
        var commanded: Int
        /// What the rider's legs really push.
        var riderWatts: Double
        var pedalling: Bool
        var status: TrainerController.Status
        /// A fault is under way or just over: ERG may be away for a while.
        var excused: Bool
    }

    static let step: TimeInterval = 0.25
    /// The devices are connected this long before the ride starts.
    static let lead: TimeInterval = 3
    /// How long after a fault ERG may take to come back: the retry wait after a refusal
    /// (`TrainerController.retryAfter`), the refresh of a held target (`refreshAfter`), a margin.
    static let excuse: TimeInterval = 45
    static let dayID = UUID()
    private static let ids: [VirtualSensors.Device: UUID] = [.trainer: UUID(), .pedals: UUID(), .strap: UUID()]

    let segments: [RideSegment]
    let rider: VirtualRider
    private(set) var sensors: VirtualSensors
    /// With the screen locked only the devices' notifications tick the hub.
    var screenLocked = false

    private(set) var seconds: [Second] = []
    private(set) var written: [TrainerCommand] = []
    private(set) var fusion = RideSensorFusion()
    private(set) var recorder = RideRecorder(dayID: RideSimulation.dayID)
    private(set) var controller = TrainerController()
    private(set) var clock: ActiveWorkoutState?

    private var actions: [(at: TimeInterval, action: Action)] = []
    private var links: Set<VirtualSensors.Device> = []
    private var excusedUntil: TimeInterval = 0
    private var steeredSecond: Int?
    private var steeredRunning: Bool?
    private var lastNotificationTick: TimeInterval?
    private var steps = 0
    private let epoch = Date(timeIntervalSinceReferenceDate: 800_000_000)

    /// Connects `devices`, waits `lead` seconds and starts the ride's stopwatch.
    /// `exactPedals` takes the pedals' offset and noise away.
    init(
        segments: [RideSegment], rider: VirtualRider,
        devices: Set<VirtualSensors.Device> = Set(VirtualSensors.Device.allCases),
        seed: UInt64 = 1, model: VirtualTrainer.Model = VirtualTrainer.Model(), exactPedals: Bool = false
    ) {
        self.segments = segments
        self.rider = rider
        sensors = VirtualSensors(seed: seed, model: model)
        if exactPedals {
            // Pedals that read exactly what the legs push, so a recording can be compared with
            // the ride it replays.
            sensors.pedalRatio = 1
            sensors.pedalNoise = 0
        }
        sensors.connect(devices)
        for _ in 0..<Int(Self.lead / Self.step) { stepOnce() }
        clock = ActiveWorkoutState.running(dayId: Self.dayID, startedAt: wall)
    }

    /// The hub's monotonic `now`.
    private var now: TimeInterval { sensors.time }
    var wall: Date { epoch.addingTimeInterval(sensors.time) }
    /// When the ride's stopwatch started.
    var startedAt: Date { epoch.addingTimeInterval(Self.lead) }
    /// Seconds since the ride's start.
    var rideTime: TimeInterval { sensors.time - Self.lead }

    /// The stopwatch's elapsed time now.
    var elapsed: TimeInterval { clock?.elapsed(at: wall) ?? 0 }

    /// Plans `action` for `at` seconds after the ride's start.
    func schedule(_ action: Action, at: TimeInterval) {
        actions.append((at, action))
        actions.sort { $0.at < $1.at }
    }

    func run(for duration: TimeInterval) {
        for _ in 0..<Int((duration / Self.step).rounded()) { stepOnce() }
    }

    /// The ride screen goes away: the hub hands the trainer back and lets the devices go.
    func finish() {
        if let command = controller.release(), links.contains(.trainer) {
            written.append(command)
            sensors.write(command)
        }
        _ = sensors.step(0.5, effort: rider.effort(at: rideTime))
    }

    // MARK: - One quarter second

    private func stepOnce() {
        while let next = actions.first, next.at <= rideTime {
            actions.removeFirst()
            perform(next.action)
        }
        let effort = rider.effort(at: rideTime)
        for event in sensors.step(Self.step, effort: effort) { handle(event) }
        steps += 1
        guard steps.isMultiple(of: 4) else { return }
        if !screenLocked { recordTick() }
        log(effort)
    }

    private func perform(_ action: Action) {
        switch action {
        case .fault(let fault):
            excusedUntil = max(excusedUntil, now + Self.length(of: fault) + Self.excuse)
            for event in sensors.inject(fault) { handle(event) }
        case .pause:
            clock = clock?.paused(at: wall, byHand: true)
            recordTick()
        case .resume:
            clock = clock?.resumed(at: wall)
            recordTick()
        }
    }

    private static func length(of fault: VirtualSensors.Fault) -> TimeInterval {
        switch fault {
        case .dropout(_, let seconds), .linkLoss(_, let seconds):
            return seconds
        case .powerCut(let seconds), .silentControlPoint(let seconds):
            return seconds
        case .takeOver(let seconds, _):
            return seconds
        case .reject, .ignore, .pedalScale:
            return 0
        }
    }

    // MARK: - SensorHub's part

    /// `SensorHub.handle(_:)` with `handleReading` and `deviceDisconnected`.
    private func handle(_ event: VirtualSensors.Event) {
        switch event {
        case .connected(let device):
            links.insert(device)
        case .disconnected(let device):
            links.remove(device)
            if let id = Self.ids[device] { fusion.drop(id, role: Self.role(of: device)) }
            if device == .trainer { controller.trainerDisconnected() }
        case let .reading(device, reading):
            guard let id = Self.ids[device] else { return }
            fusion.ingest(reading, from: id, role: Self.role(of: device), at: now)
            if let last = lastNotificationTick, now - last < 0.25, now >= last { return }
            lastNotificationTick = now
            recordTick()
        case .controlResponse(let response):
            if response.result != .success { excusedUntil = max(excusedUntil, now + Self.excuse) }
            controller.received(response, at: now)
            writeTrainerCommand()
        case .machineStatus(let change):
            controller.machineStatus(change)
            writeTrainerCommand()
        case .powerRange(let range):
            controller.setPowerRange(range)
        }
    }

    private static func role(of device: VirtualSensors.Device) -> PairedSensors.Role {
        switch device {
        case .trainer: .trainer
        case .pedals: .powerMeter
        case .strap: .heartRate
        }
    }

    /// `SensorHub.recordTick()`: the plan's end, the trainer, then the recording.
    private func recordTick() {
        guard let clock else { return }
        let wall = self.wall
        let planEnd = RidePlanEnd.paused(clock, planned: segments.map(\.seconds), skips: [], at: wall)
        let elapsed = (planEnd ?? clock).elapsed(at: wall)
        steerTrainer(elapsed: elapsed, isRunning: clock.isRunning && planEnd == nil)
        guard clock.isRunning else { return }
        let instant = now
        // A copy for the closure; the recorder is advanced in place, so its arrays aren't copied.
        let fusion = self.fusion
        recorder.advance(
            to: elapsed, erg: links.contains(.trainer) ? controller.isErg : nil,
            speedKmh: fusion.speedKmh(at: instant), balanceLeft: fusion.balanceLeft(at: instant)
        ) {
            fusion.current($0, at: instant)
        }
        if let planEnd { self.clock = planEnd }
    }

    /// `SensorHub.steerTrainer(elapsed:isRunning:force:)`.
    private func steerTrainer(elapsed: TimeInterval, isRunning: Bool) {
        guard links.contains(.trainer) else { return }
        let second = Int(elapsed.rounded(.down))
        let isNewSecond = second != steeredSecond
        if isNewSecond || isRunning != steeredRunning {
            steeredSecond = second
            steeredRunning = isRunning
            let target = RideErgPlan.target(
                segments: segments, skips: [], override: nil, elapsed: elapsed, isRunning: isRunning
            )
            let instant = now
            let pedals = fusion.current(.power, at: instant).flatMap { $0.source == .pedals ? $0.value : nil }
            controller.update(target: target, pedals: pedals, at: instant, sample: isNewSecond)
        }
        writeTrainerCommand()
    }

    private func writeTrainerCommand() {
        guard let command = controller.next(at: now) else { return }
        written.append(command)
        sensors.write(command)
    }

    // MARK: - The log

    private func log(_ effort: VirtualRider.Effort) {
        guard let clock else { return }
        let target = RideErgPlan.target(
            segments: segments, skips: [], override: nil,
            elapsed: clock.elapsed(at: wall), isRunning: clock.isRunning
        )
        seconds.append(Second(
            time: seconds.count, target: target, trainerHoldsErg: sensors.trainer.mode == .erg,
            commanded: sensors.trainer.commandedWatts, riderWatts: sensors.trainer.riderWatts,
            pedalling: effort.cadence > 0, status: controller.status, excused: now < excusedUntil
        ))
    }
}

// MARK: - Saving

extension RideSimulation {
    /// The result the app stores when the rider saves the ride now, as
    /// `SessionCoordinator.finishRide` builds it: the timeline, the pauses and the recording up
    /// to the ride's end.
    func savedRide() -> (result: RideResult, recording: RideSamples) {
        let now = wall
        let endedAt = elapsed
        let recording = recorder.samples.prefix(Int(endedAt.rounded(.up)))
        let result = RideDayActions.result(
            planned: segments,
            origin: .live(
                skips: [], endedAt: endedAt, startedAt: startedAt, samples: recording,
                pauses: RideResult.Pause.ridden(clock?.pauses ?? [], endedAt: endedAt, now: now)
            ),
            entry: .init(durationSeconds: endedAt), now: now
        )
        return (result, recording)
    }
}

// MARK: - Checks

extension RideSimulation {
    /// The seconds in which an ERG target had been wanted for more than `grace` seconds, no
    /// fault excused it, and the trainer still held no target within the power match's 15 % of
    /// it. Empty on a healthy ride.
    func unheldSeconds(grace: Int = 6) -> [Second] {
        var wantedRun = 0
        var sameTargetRun = 0
        var previous: Int?
        var result: [Second] = []
        for second in seconds {
            guard let target = second.target else {
                wantedRun = 0
                sameTargetRun = 0
                previous = nil
                continue
            }
            wantedRun += 1
            sameTargetRun = target == previous ? sameTargetRun + 1 : 1
            previous = target
            guard !second.excused, wantedRun > grace else { continue }
            let far = abs(Double(second.commanded - target)) > PowerMatch.maxShare * Double(target) + 1.5
            if !second.trainerHoldsErg || (sameTargetRun > grace && far) { result.append(second) }
        }
        return result
    }

    /// The seconds in which the rider had to push more than `share` above a target that had
    /// stood for at least `after` seconds — the trainer asking for too much.
    func overTargetSeconds(share: Double = 0.05, after: Int = 10) -> [Second] {
        var sameTargetRun = 0
        var previous: Int?
        var result: [Second] = []
        for second in seconds {
            guard let target = second.target else {
                sameTargetRun = 0
                previous = nil
                continue
            }
            sameTargetRun = target == previous ? sameTargetRun + 1 : 1
            previous = target
            if sameTargetRun > after, second.riderWatts > Double(target) * (1 + share) { result.append(second) }
        }
        return result
    }

    /// The rider's mean power over `range` (seconds since the start).
    func meanRiderWatts(_ range: Range<Int>) -> Double {
        let rows = seconds[range.clamped(to: 0..<seconds.count)]
        guard !rows.isEmpty else { return 0 }
        return rows.reduce(0) { $0 + $1.riderWatts } / Double(rows.count)
    }

    /// The rider's highest power over `range`.
    func maxRiderWatts(_ range: Range<Int>) -> Double {
        seconds[range.clamped(to: 0..<seconds.count)].map(\.riderWatts).max() ?? 0
    }
}
