import Foundation

/// A repeatable random source (SplitMix64), so a simulated ride with noise and faults runs the
/// same way every time.
nonisolated public struct SeededGenerator: RandomNumberGenerator, Equatable, Sendable {
    private var state: UInt64

    public init(seed: UInt64) {
        state = seed
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

/// The three ride devices as one simulated set (issue #663): the virtual trainer, power-meter
/// pedals on its cranks and a chest strap. Each sends one notification a second, encoded as the
/// real device's bytes and read back with the real parsers, so the app sees what it would see
/// over Bluetooth. Commands are answered after a short delay, like an indication.
///
/// The pedals measure the rider's true power a little above the trainer's (`pedalRatio`, the
/// drivetrain in between) with some noise — the difference the power match exists for.
///
/// `inject` plays what goes wrong on a real ride: notifications that stop, a dropped link, a
/// power cut, another app taking the trainer, rejected or unanswered commands, one dead pedal.
///
/// Time only moves in `step`; nothing here waits or reads a clock.
nonisolated public struct VirtualSensors: Equatable, Sendable {
    nonisolated public enum Device: String, CaseIterable, Hashable, Sendable {
        case trainer
        case pedals
        case strap
    }

    /// What the app's device layer would report.
    nonisolated public enum Event: Equatable, Sendable {
        case connected(Device)
        case disconnected(Device)
        case reading(Device, SensorReading)
        case controlResponse(TrainerControlResponse)
        case machineStatus(FitnessMachineStatus)
        case powerRange(ClosedRange<Int>)
    }

    nonisolated public enum Fault: Equatable, Sendable {
        /// The device stays connected but sends nothing for `seconds`.
        case dropout(Device, seconds: TimeInterval)
        /// The link drops and comes back after `seconds`.
        case linkLoss(Device, seconds: TimeInterval)
        /// The trainer loses power: its link drops, and it comes back having forgotten everything.
        case powerCut(seconds: TimeInterval)
        /// Another app takes control of the trainer for `seconds`; `announced` sends the
        /// "control permission lost" status, as the standard asks — not every trainer does.
        case takeOver(seconds: TimeInterval, announced: Bool)
        /// The next `times` commands with `opCode` (nil = any) get `result`.
        case reject(opCode: UInt8?, result: TrainerControlResponse.Result, times: Int)
        /// The control point answers nothing for `seconds`.
        case silentControlPoint(seconds: TimeInterval)
        /// Commands with `opCode` are never answered from now on.
        case ignore(opCode: UInt8)
        /// The pedals read this share of the true power from now on (1 = healthy; about 0.5
        /// when one pedal of a pair dies).
        case pedalScale(Double)
    }

    private struct Queued: Equatable, Sendable {
        var due: TimeInterval
        var event: Event
    }

    public var trainer: VirtualTrainer
    /// The pedals read the trainer's power times this.
    public var pedalRatio = 1.025
    /// Standard deviation of the pedals' reading, as a share of the power.
    public var pedalNoise = 0.015
    /// Seconds between a command and its indication.
    public var responseDelay: TimeInterval = 0.2
    /// Seconds a requested connection takes.
    public var connectDelay: TimeInterval = 1
    /// Seconds since this set was created.
    public private(set) var time: TimeInterval = 0

    private var random: SeededGenerator
    private var wanted: Set<Device> = []
    private var linked: Set<Device> = []
    /// When a pending connection completes.
    private var linkAt: [Device: TimeInterval] = [:]
    private var mutedUntil: [Device: TimeInterval] = [:]
    private var nextNotification: [Device: TimeInterval] = [:]
    /// Indications and status notifications on their way.
    private var queue: [Queued] = []
    private var pedalScale = 1.0
    private var crankTurns = 0.0
    private var crankRevolutions: UInt16 = 0
    private var crankEventTime: UInt16 = 0
    private var heartRate = 80.0

    public init(seed: UInt64 = 1, model: VirtualTrainer.Model = VirtualTrainer.Model()) {
        trainer = VirtualTrainer(model: model)
        random = SeededGenerator(seed: seed)
    }

    public func isLinked(_ device: Device) -> Bool {
        linked.contains(device)
    }

    // MARK: - The device layer's calls

    /// Asks for connections to `devices`; each reports `connected` once `connectDelay` has passed.
    /// Devices asked for earlier stay connected; only `disconnectAll` lets them go.
    public mutating func connect(_ devices: Set<Device>) {
        wanted.formUnion(devices)
        for device in Device.allCases where devices.contains(device) && !linked.contains(device) {
            linkAt[device] = linkAt[device] ?? time + connectDelay
        }
    }

    /// Ends every connection; the events report the devices that were connected.
    public mutating func disconnectAll() -> [Event] {
        let dropped = Device.allCases.filter { linked.contains($0) }
        wanted = []
        linked = []
        linkAt = [:]
        queue = []
        trainer.dropConnection()
        return dropped.map { Event.disconnected($0) }
    }

    /// Writes `command` to the trainer's control point; its indication arrives from a later
    /// `step`. Dropped without a link, like a write to a peripheral that is gone.
    public mutating func write(_ command: TrainerCommand) {
        guard linked.contains(.trainer), let result = trainer.write(command, at: time) else { return }
        let response = TrainerControlResponse(requestOpCode: command.opCode, result: result)
        queue.append(Queued(due: time + responseDelay, event: .controlResponse(response)))
        guard result == .success else { return }
        // The trainer's status follows what the control point did (FTMS 4.17).
        switch command {
        case .reset:
            queue.append(Queued(due: time + responseDelay, event: .machineStatus(.reset)))
        case .targetPower, .targetResistance, .flatRoad, .startOrResume:
            queue.append(Queued(due: time + responseDelay, event: .machineStatus(.other)))
        case .requestControl:
            break
        }
    }

    // MARK: - Faults

    /// Makes `fault` happen now; the events are what the device layer notices at once.
    public mutating func inject(_ fault: Fault) -> [Event] {
        switch fault {
        case let .dropout(device, seconds):
            mutedUntil[device] = time + seconds
        case let .linkLoss(device, seconds):
            return dropLink(device, for: seconds)
        case .powerCut(let seconds):
            trainer.powerCycle()
            return dropLink(.trainer, for: seconds)
        case let .takeOver(seconds, announced):
            trainer.takeOver(until: time + seconds)
            if announced, linked.contains(.trainer) {
                queue.append(Queued(due: time, event: .machineStatus(.controlPermissionLost)))
            }
        case let .reject(opCode, result, times):
            trainer.reject(opCode: opCode, with: result, times: times)
        case .silentControlPoint(let seconds):
            trainer.silenceControlPoint(until: time + seconds)
        case .ignore(let opCode):
            trainer.ignore(opCode: opCode)
        case .pedalScale(let scale):
            pedalScale = max(0, scale)
        }
        return []
    }

    private mutating func dropLink(_ device: Device, for seconds: TimeInterval) -> [Event] {
        guard linked.contains(device) else { return [] }
        linked.remove(device)
        linkAt[device] = time + seconds
        if device == .trainer {
            trainer.dropConnection()
            queue = []
        }
        return [.disconnected(device)]
    }

    // MARK: - Time

    /// Moves everything `seconds` on with the rider giving `effort`; the events are what the
    /// devices sent meanwhile, in order.
    public mutating func step(_ seconds: TimeInterval, effort: VirtualRider.Effort) -> [Event] {
        guard seconds > 0 else { return [] }
        time += seconds
        var events = completeConnections()
        trainer.step(seconds, cadence: effort.cadence, legWatts: effort.watts)
        turnCrank(seconds, cadence: effort.cadence)
        let goal = effort.heartRate.map(Double.init) ?? min(190, 95 + 0.28 * trainer.riderWatts)
        heartRate += (goal - heartRate) * min(1, seconds / (effort.heartRate == nil ? 30 : 1))

        let due = queue.filter { $0.due <= time }
        queue.removeAll { $0.due <= time }
        if linked.contains(.trainer) { events += due.map(\.event) }

        for device in Device.allCases where linked.contains(device) {
            guard var next = nextNotification[device], time >= next else { continue }
            while next <= time { next += 1 }
            nextNotification[device] = next
            guard time >= mutedUntil[device, default: 0] else { continue }
            if let reading = reading(of: device, cadence: effort.cadence) {
                events.append(.reading(device, reading))
            }
        }
        return events
    }

    private mutating func completeConnections() -> [Event] {
        var events: [Event] = []
        for device in Device.allCases where wanted.contains(device) && !linked.contains(device) {
            guard let readyAt = linkAt[device], time >= readyAt else { continue }
            linkAt[device] = nil
            linked.insert(device)
            nextNotification[device] = time + Self.phase(of: device)
            events.append(.connected(device))
            if device == .trainer { events.append(.powerRange(trainer.model.powerRange)) }
        }
        return events
    }

    /// The devices don't notify in the same instant.
    private static func phase(of device: Device) -> TimeInterval {
        switch device {
        case .trainer: 0.25
        case .pedals: 0.5
        case .strap: 0.75
        }
    }

    /// Counts crank revolutions and stamps the last one's time in 1/1024 s, as the pedals do.
    private mutating func turnCrank(_ seconds: TimeInterval, cadence: Double) {
        guard cadence > 0 else { return }
        let perSecond = cadence / 60
        crankTurns += perSecond * seconds
        let whole = crankTurns.rounded(.down)
        guard whole >= 1 else { return }
        crankTurns -= whole
        crankRevolutions &+= UInt16(truncatingIfNeeded: Int(whole))
        let eventAt = time - crankTurns / perSecond
        crankEventTime = UInt16(truncatingIfNeeded: Int((eventAt * 1_024).rounded()))
    }

    // MARK: - Notifications

    private mutating func reading(of device: Device, cadence: Double) -> SensorReading? {
        switch device {
        case .trainer:
            // Indoor Bike Data, flags 0x0044: speed (0.01 km/h), cadence (0.5 rpm), power.
            var bytes: [UInt8] = [0x44, 0x00]
            bytes += Self.littleEndian(UInt16(clamping: Int((trainer.speedKmh * 100).rounded())))
            bytes += Self.littleEndian(UInt16(clamping: Int((max(0, cadence) * 2).rounded())))
            bytes += Self.littleEndian(UInt16(clamping: Int(trainer.reportedWatts.rounded())))
            return IndoorBikeData.parse(Data(bytes)).map { SensorReading.bike($0) }
        case .pedals:
            let noise = 1 + pedalNoise * gaussian()
            let watts = max(0, trainer.riderWatts * pedalRatio * pedalScale * noise)
            // Cycling Power Measurement, flags 0x0023: balance (left is the reference) and crank
            // data; the balance is 50 % in 0.5 % steps.
            var bytes: [UInt8] = [0x23, 0x00]
            bytes += Self.littleEndian(UInt16(clamping: Int(watts.rounded())))
            bytes.append(100)
            bytes += Self.littleEndian(crankRevolutions) + Self.littleEndian(crankEventTime)
            return CyclingPowerMeasurement.parse(Data(bytes)).map { SensorReading.power($0) }
        case .strap:
            let bpm = UInt8(clamping: Int(heartRate.rounded()))
            return HeartRateMeasurement.parse(Data([0x00, bpm])).map { SensorReading.heartRate($0) }
        }
    }

    private static func littleEndian(_ value: UInt16) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8(value >> 8)]
    }

    /// A standard normal value (Box–Muller).
    private mutating func gaussian() -> Double {
        let first = Double.random(in: Double.leastNonzeroMagnitude...1, using: &random)
        let second = Double.random(in: 0..<1, using: &random)
        return (-2 * log(first)).squareRoot() * cos(2 * Double.pi * second)
    }
}
