import Foundation

/// A smart trainer that behaves like one (issue #663), for the simulator and for tests that ride
/// whole rides in simulated time. It models what a KICKR does and the old stand-in didn't:
///
/// - The control point of the Fitness Machine Service: control has to be requested, only one
///   app holds it, a target outside the supported power range is an invalid parameter, and a
///   command without control is not permitted.
/// - The brake in ERG: the held power follows a new target with a lag instead of at once.
/// - The flywheel: it spins up with the cadence and coasts down when the rider stops. A slow
///   flywheel limits what the brake can hold (`ceilingPerKmh`), a fast one what it can let go
///   (`floorPerKmhSquared`) — the two reasons a real trainer misses an ERG target.
/// - What goes wrong: another app taking control, a power cut, a control point that rejects
///   commands or stays silent.
///
/// The numbers are plausible for a Wahoo KICKR, not measured on one. Time is whatever the caller
/// steps it with, so a two-hour ride runs in milliseconds and always the same way.
nonisolated public struct VirtualTrainer: Equatable, Sendable {
    /// The trainer's physical behaviour.
    nonisolated public struct Model: Equatable, Sendable {
        /// Supported Power Range (0x2AD8); targets outside it are rejected.
        public var powerRange: ClosedRange<Int> = 0...1_800
        /// Seconds the held power needs to follow a new ERG target (first-order lag).
        public var ergLag: TimeInterval = 2
        /// Seconds the flywheel needs to follow the cadence up.
        public var spinUp: TimeInterval = 1.5
        /// Seconds the unbraked flywheel coasts; the brake shortens it.
        public var coastDown: TimeInterval = 8
        /// Watts the brake can hold per km/h of flywheel speed.
        public var ceilingPerKmh = 30.0
        /// Watts the brake can't go below, per (km/h)² of flywheel speed.
        public var floorPerKmhSquared = 0.1
        /// Flywheel speed per pedal revolution (the gear the rider is in).
        public var kmhPerRpm = 0.28
        /// Seconds of smoothing on the power the trainer reports.
        public var reportLag: TimeInterval = 1

        public init() {}
    }

    nonisolated public enum Mode: Equatable, Sendable {
        /// After a reset or without a command: no target.
        case idle
        case erg
        case resistance(Int)
        case flatRoad
    }

    private struct Rejection: Equatable, Sendable {
        var opCode: UInt8?
        var result: TrainerControlResponse.Result
        var remaining: Int
    }

    public var model: Model
    public private(set) var mode: Mode = .idle
    /// Whether the app under test holds control.
    public private(set) var hasControl = false
    public private(set) var isStarted = false
    /// The ERG target last accepted.
    public private(set) var commandedWatts = 0
    /// The power the brake aims for right now (the target, lagged).
    public private(set) var setpoint = 0.0
    public private(set) var speedKmh = 0.0
    /// The power the rider's legs deliver right now — the truth pedals would measure.
    public private(set) var riderWatts = 0.0
    /// The power the trainer reports (smoothed).
    public private(set) var reportedWatts = 0.0
    private var brakeWatts = 0.0
    /// Another app holds control until this moment.
    private var takenOverUntil: TimeInterval = 0
    /// The control point answers nothing until this moment.
    private var silentUntil: TimeInterval = 0
    private var rejections: [Rejection] = []
    /// Commands the trainer never answers (a trainer without the optional "start", say).
    private var ignoredOpCodes: Set<UInt8> = []

    public init(model: Model = Model()) {
        self.model = model
    }

    // MARK: - Control point

    /// Writes `command` to the control point at `now`; the result code of its indication, or nil
    /// when the trainer doesn't answer.
    public mutating func write(
        _ command: TrainerCommand, at now: TimeInterval
    ) -> TrainerControlResponse.Result? {
        guard now >= silentUntil, !ignoredOpCodes.contains(command.opCode) else { return nil }
        if let rejected = takeRejection(of: command) { return rejected }
        if command == .requestControl {
            guard now >= takenOverUntil else { return .controlNotPermitted }
            hasControl = true
            return .success
        }
        return execute(command)
    }

    /// The result a pending rejection gives `command`, used up by it.
    private mutating func takeRejection(of command: TrainerCommand) -> TrainerControlResponse.Result? {
        guard let index = rejections.firstIndex(where: { $0.opCode == nil || $0.opCode == command.opCode })
        else { return nil }
        let result = rejections[index].result
        rejections[index].remaining -= 1
        if rejections[index].remaining <= 0 { rejections.remove(at: index) }
        return result
    }

    /// A command that needs control.
    private mutating func execute(_ command: TrainerCommand) -> TrainerControlResponse.Result {
        guard hasControl else { return .controlNotPermitted }
        switch command {
        case .requestControl:
            break
        case .reset:
            hasControl = false
            isStarted = false
            mode = .idle
        case .startOrResume:
            isStarted = true
        case .targetPower(let watts):
            guard model.powerRange.contains(watts) else { return .invalidParameter }
            commandedWatts = watts
            mode = .erg
        case .targetResistance(let percent):
            mode = .resistance(percent)
        case .flatRoad:
            mode = .flatRoad
        }
        return .success
    }

    // MARK: - Faults

    /// Another app takes control until `until`: this app's target is gone and its requests are
    /// refused until then.
    public mutating func takeOver(until: TimeInterval) {
        dropConnection()
        takenOverUntil = until
    }

    /// The connection ended: control ends with it and the trainer returns to its idle state.
    public mutating func dropConnection() {
        hasControl = false
        isStarted = false
        mode = .idle
    }

    /// The trainer lost power and restarted: everything is forgotten and the flywheel stands.
    public mutating func powerCycle() {
        dropConnection()
        commandedWatts = 0
        setpoint = 0
        speedKmh = 0
        brakeWatts = 0
        riderWatts = 0
        reportedWatts = 0
    }

    /// The control point answers nothing until `until`.
    public mutating func silenceControlPoint(until: TimeInterval) {
        silentUntil = until
    }

    /// Commands with `opCode` are never answered from now on.
    public mutating func ignore(opCode: UInt8) {
        ignoredOpCodes.insert(opCode)
    }

    /// The next `times` commands with `opCode` (nil = any) are answered with `result`.
    public mutating func reject(opCode: UInt8?, with result: TrainerControlResponse.Result, times: Int) {
        guard times > 0 else { return }
        rejections.append(Rejection(opCode: opCode, result: result, remaining: times))
    }

    // MARK: - Physics

    /// Moves the trainer `seconds` on while the rider turns the pedals at `cadence` rpm (0 = not
    /// pedalling) and, outside ERG, pushes `legWatts`. In ERG the brake decides the power.
    public mutating func step(_ seconds: TimeInterval, cadence: Double, legWatts: Double) {
        guard seconds > 0 else { return }
        let pedalling = cadence > 0
        if mode == .erg {
            setpoint += (Double(commandedWatts) - setpoint) * min(1, seconds / model.ergLag)
        } else {
            setpoint = 0
        }
        if pedalling {
            let goal = cadence * model.kmhPerRpm
            // The freewheel lets the flywheel overrun a falling cadence for a moment.
            let lag = goal > speedKmh ? model.spinUp : model.spinUp * 2
            speedKmh += (goal - speedKmh) * min(1, seconds / lag)
        } else {
            let lag = model.coastDown / (1 + brakeWatts / 100)
            speedKmh -= speedKmh * min(1, seconds / lag)
        }
        if mode == .erg {
            let ceiling = model.ceilingPerKmh * speedKmh
            let floor = min(ceiling, model.floorPerKmhSquared * speedKmh * speedKmh)
            brakeWatts = min(ceiling, max(floor, setpoint))
        } else {
            brakeWatts = pedalling ? max(0, legWatts) : 0
        }
        riderWatts = pedalling ? brakeWatts : 0
        reportedWatts += (riderWatts - reportedWatts) * min(1, seconds / model.reportLag)
    }
}

/// What the rider on the virtual trainer does (issue #663): a steady effort, the seconds of a
/// recorded ride, and stretches without pedalling on top of either.
nonisolated public struct VirtualRider: Equatable, Sendable {
    /// One moment of riding.
    nonisolated public struct Effort: Equatable, Sendable {
        /// rpm; 0 = not pedalling.
        public var cadence: Double
        /// What the legs push while riding free. In ERG the trainer sets the power.
        public var watts: Double
        /// The heart rate to send, or nil to let the strap work one out from the power.
        public var heartRate: Int?

        public init(cadence: Double, watts: Double, heartRate: Int? = nil) {
            self.cadence = cadence
            self.watts = watts
            self.heartRate = heartRate
        }
    }

    /// The cadence assumed where a recorded ride has power but no cadence.
    public static let assumedCadence = 85.0

    private var cadence: Double
    private var watts: Double
    /// Free riding swings this many watts around `watts`, slowly.
    private var wave: Double
    /// A recorded ride per second; it replaces the steady effort, and beyond its end the rider
    /// has stopped.
    private var recordedWatts: [Int?]?
    private var recordedCadence: [Int?] = []
    private var recordedHeartRate: [Int?] = []
    private var pauses: [Range<TimeInterval>] = []

    private init(cadence: Double, watts: Double, wave: Double) {
        self.cadence = cadence
        self.watts = watts
        self.wave = wave
    }

    public static func steady(cadence: Double = 90, watts: Double = 200, wave: Double = 0) -> VirtualRider {
        VirtualRider(cadence: cadence, watts: watts, wave: wave)
    }

    /// The rider of a recorded ride: its power, cadence and heart rate second by second. A second
    /// without power or with cadence 0 isn't pedalled (coasting, a stop, a gap in the file).
    /// Nil for a ride without any power.
    public static func replaying(_ series: ActivitySeries) -> VirtualRider? {
        guard series.power.contains(where: { ($0 ?? 0) > 0 }) else { return nil }
        var rider = VirtualRider(cadence: 0, watts: 0, wave: 0)
        rider.recordedWatts = series.power
        rider.recordedCadence = series.cadence
        rider.recordedHeartRate = series.heartRate
        return rider
    }

    /// The same rider, not pedalling during `pauses` (seconds since the start).
    public func pausing(_ pauses: [Range<TimeInterval>]) -> VirtualRider {
        var copy = self
        copy.pauses += pauses
        return copy
    }

    public func effort(at time: TimeInterval) -> Effort {
        guard time >= 0, !pauses.contains(where: { $0.contains(time) }) else {
            return Effort(cadence: 0, watts: 0, heartRate: heartRate(at: time))
        }
        guard let recordedWatts else {
            return Effort(cadence: cadence, watts: max(0, watts + wave * sin(time / 20)))
        }
        let second = Int(time)
        guard recordedWatts.indices.contains(second), let power = recordedWatts[second], power > 0 else {
            return Effort(cadence: 0, watts: 0, heartRate: heartRate(at: time))
        }
        let recorded = recordedCadence.indices.contains(second) ? recordedCadence[second] : nil
        let rpm = recorded.map(Double.init) ?? Self.assumedCadence
        return Effort(cadence: rpm, watts: rpm > 0 ? Double(power) : 0, heartRate: heartRate(at: time))
    }

    private func heartRate(at time: TimeInterval) -> Int? {
        let second = Int(max(0, time))
        guard recordedHeartRate.indices.contains(second) else { return nil }
        return recordedHeartRate[second]
    }
}
