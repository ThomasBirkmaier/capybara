import Foundation

/// Which device a live value came from (issue #449).
nonisolated public enum RideSensorSource: String, Codable, CaseIterable, Sendable {
    /// Power-meter pedals (Cycling Power Service): power and cadence.
    case pedals
    /// The smart trainer (Fitness Machine Service): power, an estimated cadence, sometimes heart rate.
    case trainer
    /// A chest strap (Heart Rate Service).
    case strap
}

/// The newest value per metric and device, and which one the ride shows (issue #449): the
/// pedals before the trainer for power and cadence, the strap before the trainer for heart rate.
/// A value older than `staleAfter` counts as missing, so a dropped device falls back to the next
/// source — or to "—" — within a few seconds. Times are any monotonic seconds.
///
/// Issue #481: it also keeps each source's readings of the last few seconds, so the ride screen
/// can show their mean instead of the jumpy newest value (`averageWindow(for:)`).
nonisolated public struct RideLiveReadings: Equatable, Sendable {
    public static let staleAfter: TimeInterval = 3
    /// The span `average` covers: five seconds for power, which jumps most under ERG (issue #836),
    /// three for cadence and heart rate (issue #481).
    public static func averageWindow(for metric: TargetCorridor.Metric) -> TimeInterval {
        metric == .power ? 5 : 3
    }

    /// The longest `averageWindow`, how long readings are kept.
    static let keptWindow: TimeInterval = 5

    nonisolated public struct Value: Equatable, Sendable {
        public var value: Double
        public var source: RideSensorSource

        public init(value: Double, source: RideSensorSource) {
            self.value = value
            self.source = source
        }
    }

    private struct Key: Hashable, Sendable {
        let metric: TargetCorridor.Metric
        let source: RideSensorSource
    }

    private struct Reading: Equatable, Sendable {
        let value: Double
        let time: TimeInterval
    }

    private var readings: [Key: Reading] = [:]
    /// Per source, the readings of the last `keptWindow` seconds, oldest first.
    private var recent: [Key: [Reading]] = [:]

    public init() {}

    /// The sources a metric is read from, most trusted first.
    public static func preference(for metric: TargetCorridor.Metric) -> [RideSensorSource] {
        switch metric {
        case .power, .cadence: [.pedals, .trainer]
        case .heartRate: [.strap, .trainer]
        }
    }

    /// The highest value a sensor may give for `metric`, the limits a file or plan is held to.
    static func ceiling(_ metric: TargetCorridor.Metric) -> Double {
        switch metric {
        case .power: Double(Plausible.maxWatts)
        case .heartRate: Double(Plausible.maxHeartRate)
        case .cadence: Double(Plausible.maxCadence)
        }
    }

    public mutating func record(
        _ value: Double, metric: TargetCorridor.Metric, source: RideSensorSource, at time: TimeInterval
    ) {
        // Code review B11: a value no rider or heart reaches (a glitch can send up to 32,767 W or
        // 65,535 bpm) is dropped, so it never becomes a best effort, a record or a corridor reading.
        guard value.isFinite, value >= 0, value <= Self.ceiling(metric) else { return }
        let key = Key(metric: metric, source: source)
        let reading = Reading(value: value, time: time)
        readings[key] = reading
        var window = recent[key, default: []]
        window.append(reading)
        window.removeAll { time - $0.time > Self.keptWindow || $0.time > time + 1 }
        recent[key] = window
    }

    /// Forgets every value of `source`, e.g. when the device disconnects.
    public mutating func clear(_ source: RideSensorSource) {
        readings = readings.filter { $0.key.source != source }
        recent = recent.filter { $0.key.source != source }
    }

    /// The value the ride shows for `metric` at `now`, or nil when no source is fresh.
    public func current(_ metric: TargetCorridor.Metric, at now: TimeInterval) -> Value? {
        for source in Self.preference(for: metric) {
            if let reading = readings[Key(metric: metric, source: source)],
               now - reading.time <= Self.staleAfter, reading.time <= now + 1 {
                return Value(value: reading.value, source: source)
            }
        }
        return nil
    }

    /// The mean of the shown source's readings within `averageWindow(for:)` before `now` (#481),
    /// or nil when `current` has none. Falls back to the newest value when only it is left.
    public func average(_ metric: TargetCorridor.Metric, at now: TimeInterval) -> Value? {
        guard let newest = current(metric, at: now) else { return nil }
        let values = (recent[Key(metric: metric, source: newest.source)] ?? [])
            .filter { now - $0.time <= Self.averageWindow(for: metric) && $0.time <= now + 1 }
            .map(\.value)
        guard !values.isEmpty else { return newest }
        return Value(value: values.reduce(0, +) / Double(values.count), source: newest.source)
    }
}
