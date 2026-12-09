import Foundation

/// Commands to the trainer's Fitness Machine Control Point (0x2AD9, issue #450) and its
/// indications. A client first requests control, then starts, then sets a target; only one app
/// at a time holds control.
nonisolated public enum TrainerCommand: Equatable, Sendable {
    case requestControl
    /// Gives control back and returns the trainer to its idle state.
    case reset
    /// ERG: the trainer holds `watts` whatever the cadence.
    case targetPower(Int)
    case startOrResume
    /// Free riding: flat-road resistance instead of a power target.
    case flatRoad
    /// Issue #464: the free ride's Free mode, the trainer's resistance level in its own unit of
    /// 0.1 (Fable review B5: `ResistanceLevelRange` turns the rider's percent into it).
    case targetResistance(Int)

    public var opCode: UInt8 {
        switch self {
        case .requestControl: 0x00
        case .reset: 0x01
        case .targetResistance: 0x04
        case .targetPower: 0x05
        case .startOrResume: 0x07
        case .flatRoad: 0x11
        }
    }

    /// The bytes written to the control point, little-endian.
    public var bytes: Data {
        switch self {
        case .requestControl, .reset, .startOrResume:
            return Data([opCode])
        case .targetPower(let watts):
            let value = UInt16(bitPattern: Int16(clamping: max(0, watts)))
            return Data([opCode, UInt8(value & 0xFF), UInt8(value >> 8)])
        case .targetResistance(let level):
            // FTMS "Set Target Resistance Level": sint16 in steps of 0.1, as the test suite and
            // most trainers read it.
            let value = UInt16(bitPattern: Int16(clamping: level))
            return Data([opCode, UInt8(value & 0xFF), UInt8(value >> 8)])
        case .flatRoad:
            // Wind 0 m/s, grade 0 %, rolling resistance 0.004, wind resistance 0.51 kg/m.
            return Data([opCode, 0x00, 0x00, 0x00, 0x00, 40, 51])
        }
    }
}

/// An indication from the control point: `[0x80, request op code, result code]`.
nonisolated public struct TrainerControlResponse: Equatable, Sendable {
    nonisolated public enum Result: UInt8, Equatable, Sendable {
        case success = 0x01
        case notSupported = 0x02
        case invalidParameter = 0x03
        case failed = 0x04
        /// Another client holds control, or control wasn't requested first.
        case controlNotPermitted = 0x05
    }

    public var requestOpCode: UInt8
    public var result: Result

    public init(requestOpCode: UInt8, result: Result) {
        self.requestOpCode = requestOpCode
        self.result = result
    }

    public static func parse(_ data: Data) -> TrainerControlResponse? {
        let bytes = [UInt8](data)
        guard bytes.count >= 3, bytes[0] == 0x80, let result = Result(rawValue: bytes[2]) else { return nil }
        return TrainerControlResponse(requestOpCode: bytes[1], result: result)
    }
}

/// The trainer's Supported Resistance Level Range (0x2AD6, Fable review B5): its lowest and
/// highest level and the increment, all in its unit of 0.1. FTMS sets no scale for a level, so
/// the rider's percent is laid onto the range the trainer reports; without one, 0–100 % go out
/// as 0.0–100.0, which the KICKR takes.
nonisolated public struct ResistanceLevelRange: Equatable, Sendable {
    public var lower: Int
    public var upper: Int
    public var increment: Int

    /// What goes out while the trainer's range is unknown.
    public static let assumed = ResistanceLevelRange(lower: 0, upper: 1_000, increment: 10)

    public init(lower: Int, upper: Int, increment: Int) {
        self.lower = lower
        self.upper = upper
        self.increment = max(1, increment)
    }

    /// The level for `percent` of the range (clamped to 0–100), on the trainer's increment.
    public func level(forPercent percent: Int) -> Int {
        let share = Double(min(100, max(0, percent))) / 100
        let steps = (share * Double(upper - lower) / Double(increment)).rounded()
        return min(upper, lower + Int(steps) * increment)
    }

    /// Reads the characteristic: minimum and maximum as sint16, the increment as uint16. A range
    /// whose minimum isn't below its maximum is dropped.
    public static func parse(_ data: Data) -> ResistanceLevelRange? {
        var reader = BLEByteReader(data)
        guard let minimum = reader.int16(), let maximum = reader.int16() else { return nil }
        let lower = Int(minimum)
        let upper = Int(maximum)
        guard lower < upper else { return nil }
        let increment = reader.uint16().map(Int.init) ?? 1
        return ResistanceLevelRange(lower: lower, upper: upper, increment: increment)
    }
}

/// What the trainer should do at a moment of the ride (issue #450): the planned mode of the
/// running segment unless the rider switched it for this segment, ERG only with a target and
/// only while the ride runs.
nonisolated public enum RideErgPlan {
    /// The rider's ERG | Free switch, valid until the segment it was set in ends.
    nonisolated public struct Override: Codable, Equatable, Sendable {
        public var segment: Int
        public var mode: RideSegment.Mode

        public init(segment: Int, mode: RideSegment.Mode) {
            self.segment = segment
            self.mode = mode
        }
    }

    /// The mode segment `index` rides in.
    public static func mode(of segments: [RideSegment], index: Int, override: Override?) -> RideSegment.Mode {
        guard segments.indices.contains(index) else { return .free }
        if let override, override.segment == index { return override.mode }
        return segments[index].mode
    }

    /// The ERG target at `elapsed`, or nil for free riding (free segment, no target, paused, done).
    public static func target(
        segments: [RideSegment], skips: [TimeInterval], override: Override?,
        elapsed: TimeInterval, isRunning: Bool
    ) -> Int? {
        guard isRunning else { return nil }
        let position = RideTimeline.position(planned: segments.map(\.seconds), skips: skips, at: elapsed)
        guard !position.isFinished,
              mode(of: segments, index: position.index, override: override) == .erg
        else { return nil }
        return segments[position.index].ergTarget
    }
}

/// Power match (issue #450): the pedals measure the power that counts, the trainer measures a
/// little differently, so the ERG target sent to the trainer is nudged until the pedals show the
/// planned watts. A slow integrator on the difference target − pedals (10-second mean), with a
/// dead band, a step limit and a cap on the total correction. After a target change it waits for
/// the trainer to settle before correcting again.
///
/// Review R-1: pedals far below the target (a pause in pedalling, a collapsing cadence) can't
/// follow any correction, so the integrator freezes there and drops its window; once the rider
/// pedals again it waits for the settle time as after a new target, instead of having wound the
/// trainer up to the cap.
nonisolated public struct PowerMatch: Equatable, Sendable {
    /// Differences within this many watts are left alone.
    public static let deadBand = 4.0
    /// Correction per update, as a share of the difference.
    public static let gain = 0.1
    public static let maxStep = 3.0
    /// The total correction never exceeds this share of the target.
    public static let maxShare = 0.15
    /// Seconds to wait after a target change (ERG ramps for a few seconds).
    public static let settle: TimeInterval = 15
    public static let window = 10
    /// Pedals below this share of the target count as not pedalling: no correction then.
    public static let stallShare = 0.5

    public private(set) var offset = 0.0
    /// The target the correction was last worked out for.
    public private(set) var lastTarget: Int?
    private var settleUntil: TimeInterval = 0
    private var pedals: [Double] = []

    public init() {}

    /// ERG starts again (after free riding, a pause or a reconnect): the trainer ramps up from
    /// another resistance, so the next command waits for it to settle as after a new target. The
    /// correction so far is kept.
    public mutating func restart() {
        lastTarget = nil
    }

    /// The watts to command for `target` without taking a new pedal reading — for a second
    /// look within the same second.
    public func current(target: Int) -> Int {
        Self.clamped(target, offset: offset)
    }

    /// The watts to command for `target` at `now`; `pedals` is the pedals' current power, nil
    /// without them (then the target goes out unchanged).
    public mutating func command(target: Int, pedals reading: Double?, at now: TimeInterval) -> Int {
        if target != lastTarget {
            lastTarget = target
            settleUntil = now + Self.settle
            pedals = []
        }
        guard let reading else {
            pedals = []
            return Self.clamped(target, offset: offset)
        }
        if target > 0, reading < Double(target) * Self.stallShare {
            pedals = []
            settleUntil = max(settleUntil, now + Self.settle)
            return Self.clamped(target, offset: offset)
        }
        pedals.append(reading)
        if pedals.count > Self.window { pedals.removeFirst(pedals.count - Self.window) }
        if now >= settleUntil, pedals.count == Self.window, target > 0 {
            let mean = pedals.reduce(0, +) / Double(pedals.count)
            let error = Double(target) - mean
            if abs(error) > Self.deadBand {
                let step = min(Self.maxStep, max(-Self.maxStep, error * Self.gain))
                let cap = Double(target) * Self.maxShare
                offset = min(cap, max(-cap, offset + step))
            }
        }
        return Self.clamped(target, offset: offset)
    }

    private static func clamped(_ target: Int, offset: Double) -> Int {
        let cap = Double(target) * maxShare
        return max(0, Int((Double(target) + min(cap, max(-cap, offset))).rounded()))
    }
}

/// Steers the trainer through its control point (issue #450), one command in flight at a time:
/// request control, start, then the ERG target (`PowerMatch`-corrected) or flat-road resistance.
/// The ride feeds it what it wants once a second (`update`) and every indication (`received`);
/// `next` then says what to write. It takes control only once a segment wants ERG — a ride
/// without ERG leaves the trainer alone — and keeps it until `release`.
///
/// A trainer another app controls answers "control not permitted"; the ride then runs without
/// ERG and the request is repeated every `retryAfter` seconds. A command without an answer, or
/// one that failed, is written again after `responseTimeout`. A trainer that doesn't support
/// power targets gets control handed back and is left alone for the rest of the connection.
///
/// Review R-5: the trainer's status (`machineStatus`) says when it was reset or another app took
/// control, and control is asked for again at once; on top of that the held ERG target is written
/// again every `refreshAfter` seconds, so a silent loss shows up within that time. Review R-6: a
/// single target the trainer calls invalid only holds that value back (the next target goes out
/// again), and targets are kept inside the trainer's supported power range once it is known.
///
/// Issue #663 (found on the virtual trainer): the power match only corrects while the trainer
/// holds a power target it confirmed. Without that — control lost to another app, the trainer
/// restarted, ERG not confirmed yet — the rider pedals freely, so pedals below the target say
/// nothing about the trainer; correcting on them wound the target up to its cap, and the rider
/// got that on top once ERG was back. And a trainer that never answers "start" still gets its
/// target: the start is optional, so its timeout moves on like any answer.
///
/// Fable review B6 (trainers other than the KICKR): a trainer that grants control but then
/// refuses the command it was granted for, twice in a row, is treated like one another app
/// holds: the next request waits `retryAfter` and the hint shows. One that leaves
/// `silentAfter` commands in a row unanswered is asked only every `retryAfter` seconds and
/// says so (`noAnswer`); its seconds count as free. B5: a resistance level a trainer refused is
/// tried again after a new connection.
nonisolated public struct TrainerController: Equatable, Sendable {
    nonisolated public enum Status: Equatable, Sendable {
        /// Not holding the trainer in ERG: free riding, paused, or ERG not wanted.
        case off
        /// Asking the trainer for control.
        case requesting
        /// The trainer holds a power target.
        case erg
        /// Another app controls the trainer (while ERG is wanted).
        case refused
        /// The trainer doesn't take power targets.
        case unsupported
        /// Fable review B6: the control point left several commands in a row unanswered.
        case noAnswer
    }

    public static let responseTimeout: TimeInterval = 3
    public static let retryAfter: TimeInterval = 10
    /// The held ERG target is written again after this long without a change (review R-5).
    public static let refreshAfter: TimeInterval = 30
    /// Unanswered commands in a row after which the trainer counts as silent (Fable review B6).
    public static let silentAfter = 3
    /// Commands refused right after control was granted, in a row, after which the trainer
    /// counts as held by another app (Fable review B6).
    public static let refusedAfter = 2

    private struct Pending: Equatable, Sendable {
        var command: TrainerCommand
        var sentAt: TimeInterval
    }

    public private(set) var status: Status = .off
    private var hasControl = false
    private var started = false
    private var pending: Pending?
    /// The resistance command the trainer last confirmed, and when.
    private var applied: TrainerCommand?
    private var appliedAt: TimeInterval = 0
    /// A power target the trainer called invalid; not written again until the target changes.
    private var rejected: TrainerCommand?
    /// The trainer's supported power range (0x2AD8), once read.
    private var powerRange: ClosedRange<Int>?
    /// The resistance command the ride wants now; nil while ERG is off.
    private var wanted: TrainerCommand?
    /// Nothing is written before this moment — after a refusal or a failed command.
    private var quietUntil: TimeInterval = 0
    /// The trainer rejected flat-road resistance; free riding then hands control back instead.
    private var flatRoadUnsupported = false
    /// Issue #464: the resistance a free ride wants in Free mode; nil = flat road.
    private var wantedResistance: Int?
    /// The trainer rejected a resistance level; Free mode then rides flat road until the next
    /// connection.
    private var resistanceUnsupported = false
    /// The trainer's resistance level range (0x2AD6), once read (Fable review B5).
    private var resistanceRange: ResistanceLevelRange?
    /// Commands in a row that ran out of time without an answer (Fable review B6).
    private var unanswered = 0
    /// Commands in a row refused as "control not permitted" although control was granted.
    private var refusedWithControl = 0
    private var match = PowerMatch()
    /// Whether the last ERG update found the trainer holding a confirmed power target (#663).
    private var wasHoldingTarget = false

    public init() {}

    /// Whether the ride holds (or is about to hold) the trainer in ERG — recorded per second for
    /// `modeUsed`. It counts from the moment ERG is wanted rather than from the trainer's answer,
    /// so a segment boundary doesn't mark a second of the wrong mode (the answer comes after the
    /// segment's first recorded second); a refusal, a silent trainer (Fable review B6) or one
    /// without power targets counts as free.
    public var isErg: Bool {
        wanted != nil && status != .refused && status != .unsupported && status != .noAnswer
    }

    /// Fable review B5: the trainer refused a resistance level, so Free mode rides on flat road
    /// until it connects again.
    public var refusesResistance: Bool { resistanceUnsupported }

    /// What the ride wants at `now`: `target` watts in ERG, nil for free riding (or a pause);
    /// `pedals` is the pedals' power for the power match, nil without them. Once a second with
    /// `sample`; a second call within the same second (a tap on the switch) passes `sample: false`
    /// so the power match doesn't count the second twice.
    /// `resistance` (issue #464) is a free ride's resistance in percent while not in ERG.
    public mutating func update(
        target: Int?, resistance: Int? = nil, pedals: Double?, at now: TimeInterval, sample: Bool = true
    ) {
        guard let target else {
            wanted = nil
            wasHoldingTarget = false
            wantedResistance = resistanceUnsupported ? nil : resistance
            if status == .refused, wantedResistance == nil { status = .off }
            return
        }
        wantedResistance = nil
        if wanted == nil { match.restart() }
        // Issue #663: only a trainer that holds a confirmed power target can be corrected by the
        // pedals; once it holds one (again), it first settles as after a new target.
        let holdsTarget = holdsPowerTarget
        if holdsTarget, !wasHoldingTarget { match.restart() }
        wasHoldingTarget = holdsTarget
        let watts = sample || match.lastTarget != target
            ? match.command(target: target, pedals: holdsTarget ? pedals : nil, at: now)
            : match.current(target: target)
        wanted = .targetPower(clampedToRange(watts))
    }

    /// The trainer's supported power range (review R-6): later targets stay inside it.
    public mutating func setPowerRange(_ range: ClosedRange<Int>?) {
        powerRange = range
        if case .targetPower(let watts) = wanted { wanted = .targetPower(clampedToRange(watts)) }
    }

    /// The trainer's resistance level range (Fable review B5): later levels are laid onto it.
    public mutating func setResistanceRange(_ range: ResistanceLevelRange?) {
        resistanceRange = range
    }

    /// The trainer confirmed a power target and nothing took it away since.
    private var holdsPowerTarget: Bool {
        if case .targetPower = applied { return true }
        return false
    }

    private func clampedToRange(_ watts: Int) -> Int {
        guard let powerRange else { return watts }
        return min(powerRange.upperBound, max(powerRange.lowerBound, watts))
    }

    /// The trainer's Fitness Machine Status (review R-5): after a reset or a lost control
    /// permission the trainer holds nothing for this app any more, so control is asked for again
    /// (when ERG or a resistance is still wanted) and the power match waits for it to settle.
    public mutating func machineStatus(_ change: FitnessMachineStatus) {
        switch change {
        case .reset, .controlPermissionLost:
            loseControl()
            quietUntil = 0
            unanswered = 0
            match.restart()
            if status != .unsupported { status = .off }
        case .other:
            break
        }
    }

    // swiftlint:disable cyclomatic_complexity
    /// The command to write now, or nil when nothing is due. The caller writes it right away.
    /// One ordered decision over the control state; the order is the protocol, so it stays whole.
    public mutating func next(at now: TimeInterval) -> TrainerCommand? {
        if let pending {
            guard now - pending.sentAt >= Self.responseTimeout else { return nil }
            // Issue #663: "start" is optional; a trainer that stays silent on it gets its target.
            if pending.command == .startOrResume {
                started = true
            } else {
                unanswered += 1
                // Fable review B6: a silent control point is asked less often, and says so.
                if unanswered >= Self.silentAfter {
                    quietUntil = max(quietUntil, now + Self.retryAfter)
                    if status != .unsupported { status = .noAnswer }
                }
            }
            self.pending = nil
        }
        guard now >= quietUntil else { return nil }
        let command: TrainerCommand?
        if status == .unsupported {
            command = hasControl ? .reset : nil
        } else if !hasControl {
            // Free riding never needs control; ERG and a resistance level ask for it.
            guard wanted != nil || wantedResistance != nil else {
                status = .off
                return nil
            }
            if status != .refused, status != .noAnswer { status = .requesting }
            command = .requestControl
        } else if wanted == nil, wantedResistance == nil, !started {
            // Control arrived after ERG was no longer wanted: give it straight back.
            command = .reset
        } else if !started {
            command = .startOrResume
        } else if let wanted {
            if wanted == rejected {
                command = nil
            } else if wanted == applied {
                // Review R-5: the held target goes out again now and then, so a trainer that
                // silently forgot it (or let another app take over) answers and is caught.
                command = now - appliedAt >= Self.refreshAfter ? wanted : nil
            } else {
                command = wanted
            }
        } else if let resistance = wantedResistance {
            let level = TrainerCommand.targetResistance(
                (resistanceRange ?? .assumed).level(forPercent: resistance)
            )
            command = level == applied ? nil : level
        } else if flatRoadUnsupported {
            command = .reset
        } else {
            command = applied == .flatRoad ? nil : .flatRoad
        }
        if let command { pending = Pending(command: command, sentAt: now) }
        return command
    }
    // swiftlint:enable cyclomatic_complexity

    // swiftlint:disable cyclomatic_complexity
    /// An indication from the control point. One case per (command, result) pair of the FTMS
    /// control point; the specific request-control cases must come before the generic ones, so
    /// the table stays one switch.
    public mutating func received(_ response: TrainerControlResponse, at now: TimeInterval) {
        guard let sent = pending?.command, sent.opCode == response.requestOpCode else { return }
        pending = nil
        unanswered = 0
        if status == .noAnswer { status = .off }
        switch (sent, response.result) {
        case (.requestControl, .success):
            hasControl = true
            // A refusal hint stays until a command is taken (Fable review B6), so it doesn't
            // blink with every retry of a trainer that grants control and refuses its target.
            if status != .unsupported, status != .refused { status = .off }
        case (.requestControl, .controlNotPermitted), (.requestControl, .failed):
            quietUntil = now + Self.retryAfter
            status = .refused
        case (.requestControl, _):
            status = .unsupported
        case (.startOrResume, _):
            // Optional for many trainers; any answer moves on.
            started = true
        case (_, .controlNotPermitted):
            controlRefused(sent, at: now)
        case (_, .failed):
            // A passing error: the same command goes out again after a moment.
            quietUntil = now + Self.responseTimeout
        case (.targetPower, .success):
            confirmed(sent, at: now)
            rejected = nil
            status = .erg
        case (.targetPower, .invalidParameter):
            // Review R-6: this one value is out of the trainer's range; the next target is
            // written again, and ERG stays on for the rest of the ride.
            rejected = sent
            // The trainer answered with control held, so no refusal stands (Fable review B6).
            if status == .requesting || status == .refused { status = .off }
        case (.targetPower, _):
            status = .unsupported
        case (.targetResistance, .success), (.flatRoad, .success):
            confirmed(sent, at: now)
            if status != .unsupported { status = .off }
        case (.targetResistance, _):
            // Free mode falls back to flat road.
            resistanceUnsupported = true
            wantedResistance = nil
        case (.flatRoad, _):
            flatRoadUnsupported = true
        case (.reset, _):
            loseControl()
            if status != .unsupported { status = .off }
        }
    }
    // swiftlint:enable cyclomatic_complexity

    /// The trainer took a resistance command (`sent`).
    private mutating func confirmed(_ sent: TrainerCommand, at now: TimeInterval) {
        applied = sent
        appliedAt = now
        refusedWithControl = 0
    }

    /// The trainer answered `sent` with "control not permitted": control was lost (the trainer
    /// restarted, another app took over), so it is asked for again, at once the first time.
    /// Refused again right after a grant, it waits like a refused request (Fable review B6).
    private mutating func controlRefused(_ sent: TrainerCommand, at now: TimeInterval) {
        loseControl()
        guard sent != .reset else {
            if status != .unsupported { status = .off }
            return
        }
        refusedWithControl += 1
        if refusedWithControl >= Self.refusedAfter {
            quietUntil = now + Self.retryAfter
            if status != .unsupported { status = .refused }
        }
    }

    /// The trainer disconnected: it forgets every command, so control is asked for again once
    /// it is back, and the power match waits for it to settle. The correction is kept.
    public mutating func trainerDisconnected() {
        loseControl()
        // Read again on the next connect; it may be another trainer by then, which may take
        // the levels or flat road this one refused (Fable review B5).
        powerRange = nil
        resistanceRange = nil
        resistanceUnsupported = false
        flatRoadUnsupported = false
        unanswered = 0
        refusedWithControl = 0
        quietUntil = 0
        status = .off
        match.restart()
    }

    /// The ride ended or left the screen: the command that hands control back, if held.
    public mutating func release() -> TrainerCommand? {
        let held = hasControl
        loseControl()
        quietUntil = 0
        // The next ride tries resistance levels again.
        resistanceUnsupported = false
        wanted = nil
        wantedResistance = nil
        unanswered = 0
        refusedWithControl = 0
        status = .off
        match.restart()
        return held ? .reset : nil
    }

    private mutating func loseControl() {
        hasControl = false
        started = false
        applied = nil
        rejected = nil
        pending = nil
        // Issue #663: control can be lost and back between two updates; the power match must
        // still see that the trainer starts over.
        wasHoldingTarget = false
    }
}
