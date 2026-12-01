import Foundation

/// One parsed notification from a ride device (issue #449).
nonisolated public enum SensorReading: Equatable, Sendable {
    case heartRate(HeartRateMeasurement)
    case power(CyclingPowerMeasurement)
    case bike(IndoorBikeData)
}

/// Turns the devices' notifications into the ride's live values (issue #449): each reading
/// counts for the source of the role its device is paired as; the pedals' crank data becomes a
/// cadence per device; a strap without skin contact reads as no heart rate; a dropped device
/// forgets its values. `current` then picks per metric as `RideLiveReadings` does.
nonisolated public struct RideSensorFusion: Equatable, Sendable {
    public private(set) var readings = RideLiveReadings()
    private var cadence: [UUID: CrankCadenceCalculator] = [:]
    /// The trainer's newest speed in km/h and when it came (issue #479); only the trainer has one.
    private var speed: Speed?
    /// The pedals' newest left share in percent and when it came (issue #495).
    private var balance: Balance?

    private struct Speed: Equatable, Sendable {
        let kmh: Double
        let time: TimeInterval
    }

    private struct Balance: Equatable, Sendable {
        let left: Double
        let time: TimeInterval
    }

    public init() {}

    public mutating func ingest(
        _ reading: SensorReading, from device: UUID, role: PairedSensors.Role, at now: TimeInterval
    ) {
        let source = role.source
        switch reading {
        case .heartRate(let measurement):
            // Review R-13: 0 bpm is a strap that has no reading yet, not a heart rate.
            guard measurement.hasContact, measurement.beatsPerMinute > 0 else { return }
            readings.record(Double(measurement.beatsPerMinute), metric: .heartRate, source: source, at: now)
        case .power(let measurement):
            ingestPower(measurement, from: device, source: source, at: now)
        case .bike(let data):
            if let watts = data.watts {
                readings.record(Double(watts), metric: .power, source: source, at: now)
            }
            if let rpm = data.cadence {
                readings.record(rpm, metric: .cadence, source: source, at: now)
            }
            if let bpm = data.heartRate, bpm > 0 {
                readings.record(Double(bpm), metric: .heartRate, source: .trainer, at: now)
            }
            if role == .trainer, let kmh = data.speedKmh, kmh.isFinite, kmh >= 0 {
                speed = Speed(kmh: kmh, time: now)
            }
        }
    }

    private mutating func ingestPower(
        _ measurement: CyclingPowerMeasurement, from device: UUID, source: RideSensorSource, at now: TimeInterval
    ) {
        readings.record(Double(measurement.watts), metric: .power, source: source, at: now)
        // Issue #495: only power-meter pedals measure each leg; a trainer's value would be a guess.
        if source == .pedals, let left = measurement.balanceLeft, left.isFinite, (0...100).contains(left) {
            balance = Balance(left: left, time: now)
        }
        if let crank = measurement.crank {
            var calculator = cadence[device] ?? CrankCadenceCalculator()
            if let rpm = calculator.update(crank, at: now) {
                readings.record(rpm, metric: .cadence, source: source, at: now)
            }
            cadence[device] = calculator
        }
    }

    /// A device disconnected: its values stop counting at once instead of after `staleAfter`.
    public mutating func drop(_ device: UUID, role: PairedSensors.Role) {
        readings.clear(role.source)
        cadence[device] = nil
        if role == .trainer { speed = nil }
        if role.source == .pedals { balance = nil }
    }

    /// The trainer's speed in km/h at `now`, or nil when none is fresh (`staleAfter`).
    public func speedKmh(at now: TimeInterval) -> Double? {
        guard let speed, now - speed.time <= RideLiveReadings.staleAfter, speed.time <= now + 1 else { return nil }
        return speed.kmh
    }

    /// The pedals' left share in percent at `now` (issue #495), or nil when none is fresh or the
    /// power shown comes from another device than the pedals.
    public func balanceLeft(at now: TimeInterval) -> Double? {
        guard let balance, now - balance.time <= RideLiveReadings.staleAfter, balance.time <= now + 1,
              readings.current(.power, at: now)?.source == .pedals else { return nil }
        return balance.left
    }

    public func current(_ metric: TargetCorridor.Metric, at now: TimeInterval) -> RideLiveReadings.Value? {
        readings.current(metric, at: now)
    }

    /// The mean of what `current` shows over the last few seconds (issues #481, #836), for the
    /// ride screen.
    public func average(_ metric: TargetCorridor.Metric, at now: TimeInterval) -> RideLiveReadings.Value? {
        readings.average(metric, at: now)
    }
}
