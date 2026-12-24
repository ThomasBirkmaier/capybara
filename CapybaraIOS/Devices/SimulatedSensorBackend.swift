// Code review L49: only in debug builds and in the simulator, never in what the App Store gets.
#if DEBUG || targetEnvironment(simulator)
import Foundation
import CapybaraTraining

/// A trainer, pedals and strap for the simulator (no Bluetooth there), previews and the
/// `-simulateSensors` debug launch argument (issue #449). A scan finds the three devices at
/// once; connecting succeeds after a second, and each connected device then sends one
/// measurement per second, encoded and parsed like the real ones.
///
/// Issue #663: behind it is the package's virtual trainer (`VirtualSensors`), which behaves like
/// a KICKR instead of saying yes to everything: control has to be requested, ERG follows a new
/// target with a lag, the flywheel has to spin up after a pause in pedalling, and the pedals read
/// 2.5 % above the trainer, so the power match has something to correct. The rider pedals at
/// 90 rpm and, riding free, around 210 W.
///
/// Issue #928: a scan also finds the right pedal (battery only) and a Shimano Di2; the batteries
/// answer with fixed levels, the Di2's low enough to show the orange ring.
///
/// Two more launch arguments make a ride go wrong on purpose:
/// - `-simulatedPedalPauses`: the rider stops pedalling for 12 s every two minutes.
/// - `-simulatedTrainerFaults`: every five minutes, one after the other, the pedals go silent
///   for 20 s, another app takes the trainer for 30 s, and the trainer loses its link for 15 s.
final class SimulatedSensorBackend: SensorBackend {
    var onEvent: ((SensorEvent) -> Void)?

    static let trainerID = UUID(uuidString: "5A1E0000-0000-4000-8000-00000000C0E1") ?? UUID()
    static let pedalsID = UUID(uuidString: "5A1E0000-0000-4000-8000-00000000A551") ?? UUID()
    static let strapID = UUID(uuidString: "5A1E0000-0000-4000-8000-00000000BEA7") ?? UUID()
    static let rightPedalID = UUID(uuidString: "5A1E0000-0000-4000-8000-00000000A552") ?? UUID()
    static let shiftingID = UUID(uuidString: "5A1E0000-0000-4000-8000-0000000D1200") ?? UUID()
    /// The trainer, the left pedal and the strap paired, as Settings › Devices would pair them
    /// (DEBUG `-pairSimulatedSensors`, issue #1078).
    static var pairedForTour: PairedSensors {
        var paired = PairedSensors()
        paired.pair(.init(id: trainerID, name: "KICKR (simulated)"), as: .trainer)
        paired.pair(.init(id: pedalsID, name: "ASSIOMA SIM L"), as: .powerMeter)
        paired.pair(.init(id: strapID, name: "Polar H10 (simulated)"), as: .heartRate)
        return paired
    }

    /// The batteries' simulated levels.
    private static let batteryLevels = [pedalsID: 41, rightPedalID: 49, strapID: 100, shiftingID: 22]

    /// Simulated time moves in steps of this many seconds, on a timer of about the same length.
    private static let step: TimeInterval = 0.25
    /// How long the scripted pauses and faults go on.
    private static let scriptSeconds = 6 * 3_600

    private var sensors = VirtualSensors()
    private let rider: VirtualRider
    /// The faults still to come, by the simulated time they happen at.
    private var faults: [(time: TimeInterval, fault: VirtualSensors.Fault)]
    private var ticker: Task<Void, Never>?
    /// When the timer last fired, and the real time since then that isn't simulated yet — the
    /// timer fires a little late each time, and simulated time must not fall behind the ride's.
    private var lastTick: ContinuousClock.Instant?
    private var owed: TimeInterval = 0

    init() {
        let arguments = CommandLine.arguments
        var rider = VirtualRider.steady(cadence: 90, watts: 210, wave: 25)
        if arguments.contains("-simulatedPedalPauses") {
            let pauses = stride(from: 90, to: Self.scriptSeconds, by: 120).map {
                TimeInterval($0)..<TimeInterval($0 + 12)
            }
            rider = rider.pausing(pauses)
        }
        self.rider = rider
        faults = arguments.contains("-simulatedTrainerFaults") ? Self.faultScript() : []
        Task { @MainActor [weak self] in self?.onEvent?(.availability(.ready)) }
    }

    private static func faultScript() -> [(time: TimeInterval, fault: VirtualSensors.Fault)] {
        var script: [(time: TimeInterval, fault: VirtualSensors.Fault)] = []
        for start in stride(from: 60, to: scriptSeconds, by: 300) {
            let time = TimeInterval(start)
            script.append((time, .dropout(.pedals, seconds: 20)))
            script.append((time + 100, .takeOver(seconds: 30, announced: false)))
            script.append((time + 200, .linkLoss(.trainer, seconds: 15)))
        }
        return script
    }

    func startScan() {
        let devices: [SensorHub.Discovered] = [
            .init(id: Self.trainerID, name: "KICKR (simulated)", roles: [.trainer, .powerMeter], rssi: -50),
            .init(id: Self.pedalsID, name: "ASSIOMA SIM L", roles: [.powerMeter], rssi: -60, offersBattery: true),
            .init(id: Self.strapID, name: "Polar H10 (simulated)", roles: [.heartRate], rssi: -70, offersBattery: true),
            .init(id: Self.rightPedalID, name: "ASSIOMA SIM R", roles: [], rssi: -61, offersBattery: true),
            .init(id: Self.shiftingID, name: "Di2 (simulated)", roles: [], rssi: -65, isShimano: true)
        ]
        for device in devices { onEvent?(.discovered(device)) }
    }

    func stopScan() {}

    func connect(_ ids: [UUID]) {
        let devices = ids.compactMap { Self.device(with: $0) }
        // A device still connected from a screen that just went away reports no new connect, so
        // say so here, as the Bluetooth backend does.
        for device in devices where sensors.isLinked(device) {
            send(.connected(device))
            if device == .trainer { send(.powerRange(sensors.trainer.model.powerRange)) }
        }
        sensors.connect(Set(devices))
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.readBattery(ids)
        }
        guard ticker == nil else { return }
        ticker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                self.tick()
            }
        }
    }

    func disconnectAll() {
        ticker?.cancel()
        ticker = nil
        lastTick = nil
        owed = 0
        for event in sensors.disconnectAll() { send(event) }
    }

    func write(_ command: TrainerCommand, to id: UUID) {
        guard id == Self.trainerID else { return }
        sensors.write(command)
    }

    func readBattery(_ ids: [UUID]) {
        for id in ids {
            if let level = Self.batteryLevels[id] { onEvent?(.battery(id, level)) }
        }
    }

    func visitBattery(_ ids: [UUID]) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.readBattery(ids)
        }
    }

    /// Simulates the real time that passed since the last tick, in quarter seconds. After the
    /// app was suspended only two seconds are caught up; the rest wasn't ridden.
    private func tick() {
        let now = ContinuousClock.now
        if let lastTick {
            let passed = lastTick.duration(to: now).components
            owed = min(2, owed + Double(passed.seconds) + Double(passed.attoseconds) / 1e18)
        }
        lastTick = now
        while owed >= Self.step {
            owed -= Self.step
            advance()
        }
    }

    /// A quarter second of riding: the faults that are due, then what the devices send.
    private func advance() {
        while let next = faults.first, next.time <= sensors.time {
            faults.removeFirst()
            for event in sensors.inject(next.fault) { send(event) }
        }
        for event in sensors.step(Self.step, effort: rider.effort(at: sensors.time)) { send(event) }
    }

    private func send(_ event: VirtualSensors.Event) {
        switch event {
        case .connected(let device):
            onEvent?(.connected(Self.id(of: device)))
        case .disconnected(let device):
            onEvent?(.disconnected(Self.id(of: device)))
        case let .reading(device, reading):
            onEvent?(.reading(Self.id(of: device), reading))
        case .controlResponse(let response):
            onEvent?(.controlResponse(Self.trainerID, response))
        case .machineStatus(let change):
            onEvent?(.machineStatus(Self.trainerID, change))
        case .powerRange(let range):
            onEvent?(.powerRange(Self.trainerID, range))
        }
    }

    private static func id(of device: VirtualSensors.Device) -> UUID {
        switch device {
        case .trainer: trainerID
        case .pedals: pedalsID
        case .strap: strapID
        }
    }

    private static func device(with id: UUID) -> VirtualSensors.Device? {
        VirtualSensors.Device.allCases.first { Self.id(of: $0) == id }
    }
}
#endif
