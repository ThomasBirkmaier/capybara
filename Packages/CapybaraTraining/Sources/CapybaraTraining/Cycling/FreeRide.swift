import Foundation

/// A free ride (issue #464): one open segment with no fixed end. The rider sets the trainer
/// during the ride, either ERG watts or, in Free mode, the trainer's resistance in percent,
/// plus an optional target cadence. The settings live beside the stopwatch in
/// `ActiveRideState.freeRide`, so they survive minimizing and an app kill and the sensor hub can
/// steer the trainer from them with the screen locked.
///
/// Every change is logged with the ride time it happened at. When the ride is saved, the log
/// becomes the day's segments (`segments(…)`), so the result, the FIT file and the export show
/// what was ridden at which setting.
nonisolated public enum FreeRide {
    /// ERG target range and steps (mockup: 50–600 W, ± 5 W, long press 25 W).
    public static let ergRange = 50...600
    public static let ergStep = 5
    public static let ergLongStep = 25
    /// Without a profile or an earlier value.
    public static let fallbackErgWatts = 180
    /// Share of the FTP an ERG free ride starts at.
    public static let defaultShareOfFTP = 0.65
    /// Resistance in Free mode (mockup: 0–100 %, ± 5 %, 30 % to start).
    public static let resistanceRange = 0...100
    public static let resistanceStep = 5
    public static let defaultResistancePercent = 30
    /// Target cadence (mockup: 60–120 rpm, ± 5; below 60 it is off, "+" from off goes to 60).
    public static let cadenceRange = 60...120
    public static let cadenceStep = 5
    /// The corridor around a target cadence, ± this many rpm.
    public static let cadenceTolerance = 5.0
    /// Changes closer together than this are one change (several taps on ±).
    public static let mergeWindow: TimeInterval = 10

    /// The setting the trainer holds from a moment of the ride on.
    nonisolated public struct Setting: Codable, Equatable, Sendable {
        public var mode: RideSegment.Mode
        public var ergWatts: Int
        public var resistancePercent: Int

        public init(mode: RideSegment.Mode, ergWatts: Int, resistancePercent: Int) {
            self.mode = mode
            self.ergWatts = ergWatts
            self.resistancePercent = resistancePercent
        }
    }

    /// One logged change: the setting from `elapsed` (ride seconds) on.
    nonisolated public struct Change: Codable, Equatable, Sendable {
        public var elapsed: TimeInterval
        public var setting: Setting

        public init(elapsed: TimeInterval, setting: Setting) {
            self.elapsed = elapsed
            self.setting = setting
        }
    }

    /// The running free ride's settings.
    nonisolated public struct Settings: Codable, Equatable, Sendable {
        public var current: Setting
        /// Target cadence in rpm; nil = off.
        public var cadenceTarget: Int?
        /// Every change after the start, oldest first (the start setting is `start`).
        public var start: Setting
        public var changes: [Change]

        public init(start: Setting, cadenceTarget: Int? = nil) {
            current = start
            self.start = start
            self.cadenceTarget = cadenceTarget
            changes = []
        }

        /// The ERG target for the trainer, nil in Free mode.
        public var ergTarget: Int? { current.mode == .erg ? current.ergWatts : nil }
        /// The resistance for the trainer, nil in ERG mode.
        public var resistanceTarget: Int? { current.mode == .free ? current.resistancePercent : nil }

        /// The cadence corridor, nil while the target is off.
        public var cadenceCorridor: TargetCorridor.Range? {
            cadenceTarget.map {
                TargetCorridor.Range(Double($0) - FreeRide.cadenceTolerance, Double($0) + FreeRide.cadenceTolerance)
            }
        }

        /// Switches ERG | Free at `elapsed`.
        public mutating func setMode(_ mode: RideSegment.Mode, at elapsed: TimeInterval) {
            var setting = current
            setting.mode = mode
            apply(setting, at: elapsed)
        }

        /// One tap on ± for the mode in use: watts in ERG (`long` = 25 W), resistance in Free.
        public mutating func step(up increase: Bool, long: Bool = false, at elapsed: TimeInterval) {
            var setting = current
            let sign = increase ? 1 : -1
            switch setting.mode {
            case .erg:
                let step = long ? FreeRide.ergLongStep : FreeRide.ergStep
                setting.ergWatts = FreeRide.clamp(
                    FreeRide.snapped(setting.ergWatts, to: step, up: increase) ?? setting.ergWatts + sign * step,
                    to: FreeRide.ergRange
                )
            case .free:
                setting.resistancePercent = FreeRide.clamp(
                    setting.resistancePercent + sign * FreeRide.resistanceStep, to: FreeRide.resistanceRange
                )
            }
            apply(setting, at: elapsed)
        }

        /// One tap on the cadence ±: off below 60, "+" from off starts at 60. Not logged as a
        /// change, since the cadence target doesn't steer the trainer.
        public mutating func stepCadence(up increase: Bool) {
            guard let target = cadenceTarget else {
                if increase { cadenceTarget = FreeRide.cadenceRange.lowerBound }
                return
            }
            let next = target + (increase ? FreeRide.cadenceStep : -FreeRide.cadenceStep)
            cadenceTarget = next < FreeRide.cadenceRange.lowerBound
                ? nil : min(next, FreeRide.cadenceRange.upperBound)
        }

        private mutating func apply(_ setting: Setting, at elapsed: TimeInterval) {
            guard setting != current else { return }
            current = setting
            let time = max(0, elapsed)
            // Taps in quick succession are one change; one right at the start changes the start.
            if time < FreeRide.mergeWindow, changes.isEmpty {
                start = setting
            } else if let last = changes.last, time - last.elapsed < FreeRide.mergeWindow {
                changes[changes.count - 1].setting = setting
            } else {
                changes.append(Change(elapsed: time, setting: setting))
            }
            // A change back to the setting before it undoes it.
            if let last = changes.last {
                let before = changes.count >= 2 ? changes[changes.count - 2].setting : start
                if last.setting == before { changes.removeLast() }
            }
        }
    }

    /// The ERG watts a free ride starts with: the last value used, else 65 % of the FTP rounded
    /// to 5 W, else 180 W; always within `ergRange`.
    public static func defaultErgWatts(profile: PowerProfile?, last: Int?) -> Int {
        if let last, last > 0 { return clamp(last, to: ergRange) }
        if let ftp = profile?.watts(for: .threshold) {
            return clamp(PowerProfile.roundedToFive(Double(ftp) * defaultShareOfFTP), to: ergRange)
        }
        return fallbackErgWatts
    }

    /// The start settings of a new free ride: ERG at `defaultErgWatts`, resistance 30 %, no
    /// target cadence.
    public static func start(profile: PowerProfile?, lastErgWatts: Int?) -> Settings {
        Settings(start: Setting(
            mode: .erg, ergWatts: defaultErgWatts(profile: profile, last: lastErgWatts),
            resistancePercent: defaultResistancePercent
        ))
    }

    /// The share of the FTP `watts` is, in whole percent; nil without an FTP.
    public static func shareOfFTP(_ watts: Int, profile: PowerProfile?) -> Int? {
        guard let ftp = profile?.watts(for: .threshold), ftp > 0 else { return nil }
        return Int((Double(watts) / Double(ftp) * 100).rounded())
    }

    /// The ridden free ride as segments, one per setting, ending at `endedAt`: an ERG stretch
    /// holds its watts (`power` = `ergWatts` both ways), a Free stretch notes its resistance. The
    /// cadence corridor of the ride's end goes on every segment. Lengths are whole seconds and
    /// add up to at most `endedAt`, so the timeline finishes each of them.
    public static func segments(
        _ settings: Settings, endedAt: TimeInterval, name base: String = "Free ride"
    ) -> [RideSegment] {
        let end = max(0, endedAt)
        var stretches: [(start: TimeInterval, setting: Setting)] = [(0, settings.start)]
        for change in settings.changes where change.elapsed < end {
            stretches.append((change.elapsed, change.setting))
        }
        let boundaries = stretches.map { Int($0.start.rounded(.down)) } + [Int(end.rounded(.down))]
        let named = stretches.count > 1
        return stretches.enumerated().compactMap { index, stretch -> RideSegment? in
            let seconds = boundaries[index + 1] - boundaries[index]
            guard seconds > 0 || stretches.count == 1 else { return nil }
            let setting = stretch.setting
            let name = named ? "\(base) \(index + 1)" : base
            switch setting.mode {
            case .erg:
                let watts = Double(setting.ergWatts)
                return RideSegment(
                    name: name, seconds: max(0, seconds), mode: .erg,
                    power: TargetCorridor.Range(watts, watts), ergWatts: setting.ergWatts,
                    cadence: settings.cadenceCorridor
                )
            case .free:
                return RideSegment(
                    name: name, seconds: max(0, seconds), mode: .free, cadence: settings.cadenceCorridor,
                    note: "Resistance \(setting.resistancePercent) %"
                )
            }
        }
    }

    static func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(range.upperBound, max(range.lowerBound, value))
    }

    /// A long-press step from an off-grid value lands on the grid first (183 → 200, not 208).
    static func snapped(_ value: Int, to step: Int, up increase: Bool) -> Int? {
        guard step > 0, value % step != 0 else { return nil }
        let down = value / step * step
        return increase ? down + step : down
    }
}
