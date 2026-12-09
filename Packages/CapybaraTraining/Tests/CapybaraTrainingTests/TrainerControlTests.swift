import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// ERG control (issue #450): the control point bytes, the target per moment of the ride with
/// the rider's ERG | Free switch, the power match against the pedals, the controller's command
/// sequence, and `modeUsed` from the recording into the result and the export.
@Suite("TrainerControl")
@MainActor
struct TrainerControlTests {

    // MARK: - Control point

    @Test("Commands: op codes and little-endian parameters")
    func sr_565a9e08_ak_rn5k_commandBytes() {
        #expect(TrainerCommand.requestControl.bytes == Data([0x00]))
        #expect(TrainerCommand.reset.bytes == Data([0x01]))
        #expect(TrainerCommand.startOrResume.bytes == Data([0x07]))
        #expect(TrainerCommand.targetPower(260).bytes == Data([0x05, 0x04, 0x01]))
        #expect(TrainerCommand.targetPower(-5).bytes == Data([0x05, 0x00, 0x00]))
        #expect(TrainerCommand.flatRoad.bytes == Data([0x11, 0x00, 0x00, 0x00, 0x00, 40, 51]))
    }

    @Test("Responses: only indications of the form 0x80, op code, result")
    func sr_565a9e08_ak_rn5k_responses() {
        #expect(TrainerControlResponse.parse(Data([0x80, 0x05, 0x01]))
            == .init(requestOpCode: 0x05, result: .success))
        #expect(TrainerControlResponse.parse(Data([0x80, 0x00, 0x05]))?.result == .controlNotPermitted)
        #expect(TrainerControlResponse.parse(Data([0x80, 0x00, 0x09])) == nil)
        #expect(TrainerControlResponse.parse(Data([0x05, 0x00, 0x01])) == nil)
        #expect(TrainerControlResponse.parse(Data([0x80, 0x00])) == nil)
    }

    // MARK: - Target

    private static let plan = [
        RideSegment(name: "Warm-up", seconds: 60, mode: .free, power: .init(140, 160)),
        RideSegment(name: "Threshold", seconds: 120, mode: .erg, power: .init(250, 270)),
        RideSegment(name: "Sprint", seconds: 20, mode: .free),
        RideSegment(name: "Hold", seconds: 60, mode: .erg, power: .init(200, 220), ergWatts: 205)
    ]

    private static func target(
        _ elapsed: TimeInterval, skips: [TimeInterval] = [], override: RideErgPlan.Override? = nil,
        running: Bool = true
    ) -> Int? {
        RideErgPlan.target(segments: plan, skips: skips, override: override, elapsed: elapsed, isRunning: running)
    }

    @Test("Target: the planned mode per segment, explicit ERG watts first, nothing when paused or done")
    func sr_565a9e08_ak_cxmh_plannedTarget() {
        #expect(Self.target(30) == nil)
        #expect(Self.target(60) == 260)
        #expect(Self.target(190) == nil)
        #expect(Self.target(210) == 205)
        #expect(Self.target(400) == nil)
        #expect(Self.target(90, running: false) == nil)
        // A skip moves the next segment's target forward.
        #expect(Self.target(30, skips: [20]) == 260)
    }

    @Test("Override: holds for its segment only; ERG needs a power target")
    func sr_565a9e08_ak_cxmh_override() {
        let free = RideErgPlan.Override(segment: 1, mode: .free)
        #expect(Self.target(90, override: free) == nil)
        #expect(Self.target(210, override: free) == 205)
        // ERG in a planned free segment uses the middle of its power range.
        #expect(Self.target(30, override: .init(segment: 0, mode: .erg)) == 150)
        // A free segment without a power range can't ride ERG.
        #expect(Self.target(190, override: .init(segment: 2, mode: .erg)) == nil)
        #expect(RideErgPlan.mode(of: Self.plan, index: 2, override: .init(segment: 2, mode: .erg)) == .erg)
        #expect(RideErgPlan.mode(of: Self.plan, index: 9, override: nil) == .free)
    }

    @Test("The ride state keeps the switch and reads older states without it")
    func sr_565a9e08_ak_cxmh_storedOverride() {
        let day = UUID()
        let raw = ActiveRideState(dayId: day, skips: [5], modeOverride: .init(segment: 1, mode: .free)).encoded()
        #expect(ActiveRideState.modeOverride(in: raw, forDayID: day) == .init(segment: 1, mode: .free))
        #expect(ActiveRideState.modeOverride(in: raw, forDayID: UUID()) == nil)
        let older = "{\"dayId\":\"\(day.uuidString)\",\"skips\":[12]}"
        #expect(ActiveRideState.decode(older)?.skips == [12])
        #expect(ActiveRideState.modeOverride(in: older, forDayID: day) == nil)
    }

    // MARK: - Power match

    @Test("Power match: waits for the trainer to settle, then nudges until the pedals hit the target")
    func sr_e412b197_ak_ggwk_powerMatch() {
        var match = PowerMatch()
        var command = 200
        for second in 0..<15 {
            command = match.command(target: 200, pedals: Double(command + 6), at: TimeInterval(second))
            #expect(command == 200)
        }
        for second in 15..<120 {
            command = match.command(target: 200, pedals: Double(command + 6), at: TimeInterval(second))
        }
        #expect((194...198).contains(command))
        #expect(abs(Double(command + 6) - 200) <= PowerMatch.deadBand)
        // Without pedals the target goes out with the correction so far, which isn't lost.
        let offset = match.offset
        #expect(match.command(target: 200, pedals: nil, at: 120) == Int((200 + offset).rounded()))
    }

    @Test("Power match: within the dead band nothing moves; the correction is capped")
    func sr_e412b197_ak_ggwk_powerMatchLimits() {
        var steady = PowerMatch()
        for second in 0..<60 { _ = steady.command(target: 200, pedals: 203, at: TimeInterval(second)) }
        #expect(steady.offset == 0)

        var stuck = PowerMatch()
        var command = 0
        for second in 0..<1_000 { command = stuck.command(target: 200, pedals: 120, at: TimeInterval(second)) }
        #expect(command == 230)
        #expect(stuck.offset == 30)
    }

    @Test("Power match: no pedalling freezes the correction and waits to settle again (R-1)")
    func sr_e412b197_ak_x696_powerMatchStall() {
        var match = PowerMatch()
        // Pedals right on target: nothing to correct.
        for second in 0..<30 { _ = match.command(target: 300, pedals: 300, at: TimeInterval(second)) }
        #expect(match.offset == 0)
        // 12 s without pedalling: the target goes out unchanged.
        for second in 30..<42 {
            #expect(match.command(target: 300, pedals: 0, at: TimeInterval(second)) == 300)
        }
        // Barely pedalling (below half the target) counts the same.
        #expect(match.command(target: 300, pedals: 140, at: 42) == 300)
        #expect(match.offset == 0)
        // Back on the pedals, ramping up: the settle time runs again before any correction.
        for second in 43..<(42 + Int(PowerMatch.settle)) {
            #expect(match.command(target: 300, pedals: 250, at: TimeInterval(second)) == 300)
        }
        #expect(match.offset == 0)
    }

    // MARK: - Controller

    private static func success(_ command: TrainerCommand) -> TrainerControlResponse {
        .init(requestOpCode: command.opCode, result: .success)
    }

    /// Answers every command with success until nothing more is due; returns what was written.
    private static func run(_ controller: inout TrainerController, at now: TimeInterval) -> [TrainerCommand] {
        var written: [TrainerCommand] = []
        while let command = controller.next(at: now) {
            written.append(command)
            controller.received(success(command), at: now)
        }
        return written
    }

    @Test("Controller: control, start, target; a new target is written once")
    func sr_565a9e08_ak_cggv_controllerSequence() {
        var controller = TrainerController()
        controller.update(target: 260, pedals: nil, at: 0)
        #expect(controller.next(at: 0) == .requestControl)
        #expect(controller.status == .requesting)
        // One command in flight: nothing else until the answer.
        #expect(controller.next(at: 1) == nil)
        controller.received(Self.success(.requestControl), at: 1)
        #expect(Self.run(&controller, at: 1) == [.startOrResume, .targetPower(260)])
        #expect(controller.status == .erg)
        #expect(controller.isErg)
        controller.update(target: 260, pedals: nil, at: 2)
        #expect(Self.run(&controller, at: 2).isEmpty)
        controller.update(target: 205, pedals: nil, at: 3)
        #expect(Self.run(&controller, at: 3) == [.targetPower(205)])
    }

    @Test("Controller: free riding never takes control; pause or free after ERG sets flat road")
    func sr_565a9e08_ak_cggv_controllerFree() {
        var controller = TrainerController()
        controller.update(target: nil, pedals: nil, at: 0)
        #expect(controller.next(at: 0) == nil)
        #expect(controller.status == .off)

        controller.update(target: 200, pedals: nil, at: 1)
        _ = Self.run(&controller, at: 1)
        controller.update(target: nil, pedals: nil, at: 2)
        #expect(Self.run(&controller, at: 2) == [.flatRoad])
        #expect(controller.status == .off)
        #expect(!controller.isErg)
        #expect(Self.run(&controller, at: 3).isEmpty)
        controller.update(target: 200, pedals: nil, at: 4)
        #expect(Self.run(&controller, at: 4) == [.targetPower(200)])
    }

    @Test("Controller: another app holds control — retried after a wait, ERG once it lets go")
    func sr_4975afc9_ak_gk0t_controllerRefused() {
        var controller = TrainerController()
        controller.update(target: 200, pedals: nil, at: 0)
        #expect(controller.next(at: 0) == .requestControl)
        controller.received(.init(requestOpCode: 0x00, result: .controlNotPermitted), at: 0)
        #expect(controller.status == .refused)
        #expect(controller.next(at: 5) == nil)
        #expect(controller.next(at: TrainerController.retryAfter) == .requestControl)
        #expect(controller.status == .refused)
        controller.received(Self.success(.requestControl), at: 10)
        #expect(Self.run(&controller, at: 10) == [.startOrResume, .targetPower(200)])
        #expect(controller.status == .erg)
    }

    @Test("Controller: lost control is asked for again; an unanswered command is written again")
    func sr_4975afc9_ak_x89d_controllerRecovers() {
        var controller = TrainerController()
        controller.update(target: 200, pedals: nil, at: 0)
        _ = Self.run(&controller, at: 0)
        controller.update(target: 210, pedals: nil, at: 1)
        #expect(controller.next(at: 1) == .targetPower(210))
        controller.received(.init(requestOpCode: 0x05, result: .controlNotPermitted), at: 1)
        #expect(Self.run(&controller, at: 1) == [.requestControl, .startOrResume, .targetPower(210)])

        controller.update(target: 220, pedals: nil, at: 2)
        #expect(controller.next(at: 2) == .targetPower(220))
        #expect(controller.next(at: 4) == nil)
        #expect(controller.next(at: 2 + TrainerController.responseTimeout) == .targetPower(220))
        // A late answer to another command is ignored.
        controller.received(Self.success(.flatRoad), at: 5)
        #expect(controller.status == .erg)
    }

    @Test("Controller: no flat road → free hands control back; a disconnect starts over; release resets")
    func sr_565a9e08_ak_cggv_controllerFallbacks() {
        var controller = TrainerController()
        controller.update(target: 200, pedals: nil, at: 0)
        _ = Self.run(&controller, at: 0)
        controller.update(target: nil, pedals: nil, at: 1)
        #expect(controller.next(at: 1) == .flatRoad)
        controller.received(.init(requestOpCode: 0x11, result: .notSupported), at: 1)
        #expect(Self.run(&controller, at: 1) == [.reset])
        #expect(controller.status == .off)
        #expect(Self.run(&controller, at: 2).isEmpty)

        controller.update(target: 200, pedals: nil, at: 3)
        _ = Self.run(&controller, at: 3)
        controller.trainerDisconnected()
        #expect(controller.status == .off)
        #expect(Self.run(&controller, at: 4) == [.requestControl, .startOrResume, .targetPower(200)])
        #expect(controller.release() == .reset)
        #expect(controller.release() == nil)
        #expect(controller.next(at: 5) == nil)
    }

    @Test("Controller: a trainer without power targets is left alone")
    func sr_565a9e08_ak_cggv_controllerUnsupported() {
        var controller = TrainerController()
        controller.update(target: 200, pedals: nil, at: 0)
        #expect(controller.next(at: 0) == .requestControl)
        controller.received(.init(requestOpCode: 0x00, result: .notSupported), at: 0)
        #expect(controller.status == .unsupported)
        #expect(controller.next(at: 60) == nil)
    }

    @Test("Controller: control that arrives after ERG is no longer wanted goes straight back")
    func sr_4975afc9_ak_gk0t_controllerLateControl() {
        var controller = TrainerController()
        controller.update(target: 200, pedals: nil, at: 0)
        #expect(controller.next(at: 0) == .requestControl)
        #expect(controller.isErg)
        controller.update(target: nil, pedals: nil, at: 1)
        #expect(!controller.isErg)
        controller.received(Self.success(.requestControl), at: 1)
        #expect(Self.run(&controller, at: 1) == [.reset])
        #expect(controller.status == .off)
    }

    @Test("Controller: an unsupported target hands control back; a failed one is retried after a moment")
    func sr_565a9e08_ak_qqtk_controllerRejectedTarget() {
        var controller = TrainerController()
        controller.update(target: 200, pedals: nil, at: 0)
        _ = Self.run(&controller, at: 0)
        controller.update(target: 210, pedals: nil, at: 1)
        #expect(controller.next(at: 1) == .targetPower(210))
        controller.received(.init(requestOpCode: 0x05, result: .failed), at: 1)
        #expect(controller.next(at: 2) == nil)
        #expect(controller.next(at: 1 + TrainerController.responseTimeout) == .targetPower(210))
        controller.received(.init(requestOpCode: 0x05, result: .notSupported), at: 4)
        #expect(controller.status == .unsupported)
        #expect(!controller.isErg)
        #expect(Self.run(&controller, at: 4) == [.reset])
        controller.update(target: 220, pedals: nil, at: 5)
        #expect(Self.run(&controller, at: 5).isEmpty)
        #expect(controller.status == .unsupported)
    }

    @Test("Controller: an invalid target holds back only that value; ERG goes on with the next (R-6)")
    func sr_565a9e08_ak_qqtk_controllerInvalidTarget() {
        var controller = TrainerController()
        controller.update(target: 200, pedals: nil, at: 0)
        _ = Self.run(&controller, at: 0)
        controller.update(target: 40, pedals: nil, at: 1)
        #expect(controller.next(at: 1) == .targetPower(40))
        controller.received(.init(requestOpCode: 0x05, result: .invalidParameter), at: 1)
        #expect(controller.status == .erg)
        #expect(controller.isErg)
        // Not hammered with the same value, not even after the refresh time.
        #expect(controller.next(at: 2) == nil)
        controller.update(target: 40, pedals: nil, at: 40)
        #expect(controller.next(at: 40) == nil)
        controller.update(target: 220, pedals: nil, at: 41)
        #expect(Self.run(&controller, at: 41) == [.targetPower(220)])
        #expect(controller.status == .erg)
    }

    @Test("Controller: targets stay inside the trainer's supported power range (R-6)")
    func sr_565a9e08_ak_qqtk_controllerPowerRange() {
        #expect(SupportedPowerRange.parse(Data([0x00, 0x00, 0xD0, 0x07, 0x01, 0x00])) == 0...2_000)
        #expect(SupportedPowerRange.parse(Data([0x32, 0x00, 0x32, 0x00, 0x01, 0x00])) == nil)
        #expect(SupportedPowerRange.parse(Data([0x00, 0x00])) == nil)
        var controller = TrainerController()
        controller.setPowerRange(50...1_500)
        controller.update(target: 30, pedals: nil, at: 0)
        #expect(Self.run(&controller, at: 0) == [.requestControl, .startOrResume, .targetPower(50)])
        controller.update(target: 2_000, pedals: nil, at: 1)
        #expect(Self.run(&controller, at: 1) == [.targetPower(1_500)])
        // After a disconnect the range is read again; until then targets go out unclamped.
        controller.trainerDisconnected()
        controller.update(target: 2_000, pedals: nil, at: 2)
        #expect(Self.run(&controller, at: 2) == [.requestControl, .startOrResume, .targetPower(2_000)])
    }

    @Test("Controller: a reset or lost control from the trainer's status asks for control again (R-5)")
    func sr_4975afc9_ak_x89d_controllerMachineStatus() {
        #expect(FitnessMachineStatus.parse(Data([0x01])) == .reset)
        #expect(FitnessMachineStatus.parse(Data([0xFF])) == .controlPermissionLost)
        #expect(FitnessMachineStatus.parse(Data([0x08, 0xC8, 0x00])) == .other)
        #expect(FitnessMachineStatus.parse(Data()) == nil)
        var controller = TrainerController()
        controller.update(target: 200, pedals: nil, at: 0)
        _ = Self.run(&controller, at: 0)
        controller.machineStatus(.other)
        #expect(Self.run(&controller, at: 1).isEmpty)
        controller.machineStatus(.controlPermissionLost)
        #expect(controller.status == .off)
        #expect(Self.run(&controller, at: 2) == [.requestControl, .startOrResume, .targetPower(200)])
        controller.machineStatus(.reset)
        #expect(Self.run(&controller, at: 3) == [.requestControl, .startOrResume, .targetPower(200)])
        // Free riding doesn't take control back.
        controller.update(target: nil, pedals: nil, at: 4)
        _ = Self.run(&controller, at: 4)
        controller.machineStatus(.reset)
        #expect(Self.run(&controller, at: 5).isEmpty)
    }

    @Test("Controller: a held ERG target is written again after the refresh time (R-5)")
    func sr_4975afc9_ak_x89d_controllerRefresh() {
        var controller = TrainerController()
        controller.update(target: 200, pedals: nil, at: 0)
        _ = Self.run(&controller, at: 0)
        controller.update(target: 200, pedals: nil, at: 29)
        #expect(controller.next(at: 29) == nil)
        controller.update(target: 200, pedals: nil, at: TrainerController.refreshAfter)
        #expect(controller.next(at: TrainerController.refreshAfter) == .targetPower(200))
        // A trainer that lost control silently says so now, and control is asked for again.
        controller.received(.init(requestOpCode: 0x05, result: .controlNotPermitted), at: 30)
        #expect(controller.next(at: 30) == .requestControl)
    }

    @Test("Controller: the refusal hint clears in a free segment; the retry still waits")
    func sr_4975afc9_ak_gk0t_controllerRefusedThenFree() {
        var controller = TrainerController()
        controller.update(target: 200, pedals: nil, at: 0)
        _ = controller.next(at: 0)
        controller.received(.init(requestOpCode: 0x00, result: .controlNotPermitted), at: 0)
        #expect(controller.status == .refused)
        controller.update(target: nil, pedals: nil, at: 1)
        #expect(controller.status == .off)
        controller.update(target: 200, pedals: nil, at: 2)
        #expect(controller.next(at: 2) == nil)
        #expect(controller.next(at: 10) == .requestControl)
    }

    @Test("Controller: a trainer that grants control but refuses its target waits like a refusal (B6)")
    func sr_4975afc9_ak_s2rz_refusedAfterGrant() {
        let refused = TrainerControlResponse(requestOpCode: 0x05, result: .controlNotPermitted)
        var controller = TrainerController()
        controller.update(target: 200, pedals: nil, at: 0)
        #expect(Self.grantAndStart(&controller, at: 0) == .targetPower(200))
        controller.received(refused, at: 0)
        // The first refusal may be a silent loss of control (R-5): asked again at once.
        #expect(controller.status != .refused)
        #expect(Self.grantAndStart(&controller, at: 0) == .targetPower(200))
        controller.received(refused, at: 0)
        // Refused again right after the grant: the wait and the hint of a refused request.
        #expect(controller.status == .refused)
        #expect(!controller.isErg)
        #expect(controller.next(at: 5) == nil)
        #expect(Self.grantAndStart(&controller, at: TrainerController.retryAfter) == .targetPower(200))
        #expect(controller.status == .refused)
        controller.received(refused, at: 10)
        #expect(controller.next(at: 15) == nil)
        // Once the trainer takes the target, ERG is back and the hint goes.
        #expect(Self.grantAndStart(&controller, at: 20) == .targetPower(200))
        controller.received(Self.success(.targetPower(200)), at: 20)
        #expect(controller.status == .erg)
        #expect(controller.isErg)
    }

    @Test("Controller: a silent trainer is asked less often and says so; an answer clears it (B6)")
    func sr_4975afc9_ak_s2rz_silentTrainer() {
        var controller = TrainerController()
        controller.update(target: 200, pedals: nil, at: 0)
        var written: [TimeInterval] = []
        for second in 0...60 {
            let now = TimeInterval(second)
            if controller.next(at: now) != nil { written.append(now) }
            if second == 8 { #expect(controller.status == .requesting) }
            if second == 9 {
                #expect(controller.status == .noAnswer)
                #expect(!controller.isErg)
            }
        }
        // Three tries 3 s apart, then one every 3 + 10 s.
        #expect(written == [0, 3, 6, 19, 32, 45, 58])
        #expect(controller.status == .noAnswer)
        controller.received(Self.success(.requestControl), at: 60)
        #expect(controller.status == .off)
        #expect(Self.run(&controller, at: 60) == [.startOrResume, .targetPower(200)])
        #expect(controller.status == .erg)
    }

    /// Grants control and answers the start; returns the command written after them.
    private static func grantAndStart(_ controller: inout TrainerController, at now: TimeInterval) -> TrainerCommand? {
        guard controller.next(at: now) == .requestControl else { return nil }
        controller.received(success(.requestControl), at: now)
        guard controller.next(at: now) == .startOrResume else { return nil }
        controller.received(success(.startOrResume), at: now)
        return controller.next(at: now)
    }

    @Test("Controller: ERG after a free stretch waits for the trainer to settle before correcting")
    func sr_e412b197_ak_ggwk_controllerRestartsPowerMatch() {
        var controller = TrainerController()
        var written: [TrainerCommand] = []
        // 60 s of ERG with the pedals 10 W high: the correction builds up.
        for second in 0..<60 {
            controller.update(target: 200, pedals: 210, at: TimeInterval(second))
            written += Self.run(&controller, at: TimeInterval(second))
        }
        let corrected = written.last
        #expect(corrected != .targetPower(200))
        controller.update(target: nil, pedals: 150, at: 60)
        written = Self.run(&controller, at: 60)
        #expect(written == [.flatRoad])
        // Back in ERG with the pedals still ramping up: the correction holds for the settle time.
        for second in 61..<(61 + Int(PowerMatch.settle)) {
            controller.update(target: 200, pedals: 120, at: TimeInterval(second))
            written += Self.run(&controller, at: TimeInterval(second))
        }
        #expect(written.last == corrected)
        // A second look within the same second doesn't count the pedals twice.
        var twice = controller
        twice.update(target: 200, pedals: 120, at: 75.5, sample: false)
        #expect(Self.run(&twice, at: 75.5).isEmpty)
    }

    // MARK: - modeUsed

    private static func recording(erg: [Bool?]) -> RideSamples {
        var samples = RideSamples()
        for (second, flag) in erg.enumerated() {
            samples.record(
                second: second, power: RideLiveReadings.Value(value: 200, source: .pedals), cadence: nil, heartRate: nil, erg: flag
            )
        }
        return samples
    }

    @Test("The ERG flag per second: recorded, encoded, and missing from older recordings")
    func sr_3074cc48_ak_zy0n_ergFlag() throws {
        let samples = Self.recording(erg: [true, false, nil])
        #expect(samples.erg == [true, false, nil])
        #expect(try #require(RideSamples(data: samples.encoded())) == samples)
        #expect(samples.prefix(1).erg == [true])

        // Version 1: two seconds, no source counts, power 200 then a gap, no cadence or heart rate.
        var v1 = Data([1, 2, 0, 0, 0])
        v1.append(Data(repeating: 0, count: 16))
        v1.append(Data([0xC8, 0x00, 0xFF, 0xFF]))
        v1.append(Data(repeating: 0xFF, count: 8))
        let older = try #require(RideSamples(data: v1))
        #expect(older.power == [200, nil])
        #expect(older.erg == [nil, nil])

        var recorder = RideRecorder(dayID: UUID())
        recorder.advance(to: 1.5, erg: true) { $0 == .power ? RideLiveReadings.Value(value: 200, source: .pedals) : nil }
        #expect(recorder.samples.erg == [true, true])
    }

    @Test("modeUsed per segment: ERG, free or mixed, into the result and the export")
    func sr_565a9e08_ak_v1k6_modeUsed() throws {
        let planned = [
            RideSegment(name: "A", seconds: 4, mode: .erg, power: .init(190, 210)),
            RideSegment(name: "B", seconds: 4, mode: .erg, power: .init(190, 210)),
            RideSegment(name: "C", seconds: 4, mode: .free)
        ]
        let samples = Self.recording(erg: [true, true, true, nil, true, false, true, true, false, false, false, false])
        let spans = RideMetrics.spans(planned: planned.map(\.seconds), skips: [], endedAt: 12)
        let figures = RideMetrics.segments(samples, spans: spans, planned: planned)
        #expect(figures.map(\.modeUsed) == [.erg, .mixed, .free])
        #expect(RideMetrics.segments(Self.recording(erg: [nil, nil]), spans: spans, planned: planned)[0].modeUsed == nil)

        var result = RideResult(
            source: .manual, startedAt: Date(timeIntervalSince1970: 0), finishedAt: Date(timeIntervalSince1970: 12),
            durationSeconds: 12,
            segments: RideTimeline.segmentResults(planned: planned.map(\.seconds), skips: [], endedAt: 12)
        )
        result.applyMeasurements(samples, spans: spans, planned: planned)
        #expect(result.segments.map(\.modeUsed) == [.erg, .mixed, .free])

        let decoded = try JSONDecoder().decode(RideResult.self, from: JSONEncoder().encode(result))
        #expect(decoded == result)
        let unknown = #"{"index":0,"seconds":4,"skipped":false,"modeUsed":"sim"}"#
        let segment = try JSONDecoder().decode(RideResult.Segment.self, from: Data(unknown.utf8))
        #expect(segment.modeUsed == nil)

        let container = try TestSchema.makeContainer()
        let day = TrainingDay()
        container.mainContext.insert(day)
        day.sessionType = .cycling
        day.rideSegments = planned
        day.rideResult = result
        day.status = .completed // only a completed day exports its result
        let exported = try #require(InterchangeRidePlan.plan(of: day)?.result)
        #expect(exported.segments.map(\.modeUsed) == [.erg, .mixed, .free])
    }
}
