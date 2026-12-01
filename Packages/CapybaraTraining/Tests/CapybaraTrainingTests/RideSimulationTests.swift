import Testing
import Foundation
@testable import CapybaraTraining

/// Whole rides on the virtual trainer (issue #663) through the app's real ERG control and
/// recording. They replay what the live review could only mark "check on the device" — R-1 (a
/// pause in pedalling), R-5 (control lost), R-6 (a rejected target), R-7 (the plan's end with the
/// screen locked) — and what goes wrong on a real ride: dropouts, lost links, a power cut.
///
/// The watt limits follow from the model: the pedals read 2.5 % above the trainer, so a healthy
/// power match holds the rider a little *below* the target; anything clearly above it is the
/// trainer asking for too much.
@Suite("RideSimulation")
@MainActor
struct RideSimulationTests {

    nonisolated private static func erg(_ seconds: Int, _ watts: Int) -> RideSegment {
        RideSegment(name: "\(watts) W", seconds: seconds, mode: .erg, ergWatts: watts)
    }

    /// Easy, a long 300 W interval, easy.
    nonisolated private static let intervals = [erg(120, 150), erg(600, 300), erg(120, 150)]
    /// The rider may be asked for the target plus this, never more (see the suite's note).
    private static let ceiling = 303.0

    private static func ride(
        _ segments: [RideSegment] = intervals, rider: VirtualRider = .steady(),
        devices: Set<VirtualSensors.Device> = Set(VirtualSensors.Device.allCases),
        model: VirtualTrainer.Model = VirtualTrainer.Model(),
        faults: [(at: TimeInterval, fault: VirtualSensors.Fault)] = []
    ) -> RideSimulation {
        let simulation = RideSimulation(segments: segments, rider: rider, devices: devices, model: model)
        for entry in faults { simulation.schedule(.fault(entry.fault), at: entry.at) }
        return simulation
    }

    private static func mean(_ values: ArraySlice<Int?>) -> Double {
        let present = values.compactMap { $0 }
        guard !present.isEmpty else { return 0 }
        return Double(present.reduce(0, +)) / Double(present.count)
    }

    // MARK: - A healthy ride

    @Test("A steady ride: ERG holds every target, the pedals end up on it, the recording is whole")
    func sr_4975afc9_ak_mhz7_steadyRide() {
        let simulation = Self.ride()
        simulation.run(for: 845)
        #expect(Array(simulation.written.prefix(3)) == [.requestControl, .startOrResume, .targetPower(150)])
        #expect(simulation.unheldSeconds().isEmpty)
        #expect(simulation.overTargetSeconds().isEmpty)
        #expect(!simulation.seconds.contains { $0.status == .unsupported })
        #expect(simulation.seconds[500].status == .erg)
        // The power match took the pedals' 2.5 % out: they read the target.
        let pedals = simulation.meanRiderWatts(420..<720) * simulation.sensors.pedalRatio
        #expect(abs(pedals - 300) < 7)

        // The plan's end paused the ride exactly there.
        #expect(simulation.clock?.isRunning == false)
        #expect(abs(simulation.elapsed - 840) < 0.001)
        let samples = simulation.recorder.samples
        #expect((840...841).contains(samples.count))
        #expect(samples.powerSource == .pedals)
        #expect(abs(Self.mean(samples.power[420..<720]) - 300) < 8)
        #expect(!samples.power[10..<830].contains(nil))
        #expect(samples.erg[500] == true)

        simulation.finish()
        #expect(simulation.written.last == .reset)
        #expect(!simulation.sensors.trainer.hasControl)
        #expect(simulation.sensors.trainer.mode == .idle)
    }

    @Test("Pause and resume by hand: flat road while paused, ERG again without a kick")
    func sr_4975afc9_ak_mhz7_pauseByHand() {
        let simulation = Self.ride([Self.erg(120, 150), Self.erg(600, 300)])
        simulation.schedule(.pause, at: 200)
        simulation.schedule(.resume, at: 260)
        simulation.run(for: 800)
        #expect(simulation.seconds[230].target == nil)
        #expect(!simulation.seconds[230].trainerHoldsErg)
        #expect(simulation.seconds[275].trainerHoldsErg)
        #expect(simulation.maxRiderWatts(262..<400) <= Self.ceiling)
        #expect(simulation.unheldSeconds().isEmpty)
        // 720 planned seconds, ridden over 780 on the wall clock.
        #expect(abs(simulation.elapsed - 720) < 0.001)
    }

    // MARK: - R-1: a pause in pedalling

    @Test("R-1: 12 s without pedalling in a 300 W interval doesn't wind the target up")
    func sr_e412b197_ak_x696_pedalPause() {
        let simulation = Self.ride(rider: VirtualRider.steady().pausing([300..<312]))
        simulation.run(for: 845)
        #expect(simulation.seconds[305].riderWatts == 0)
        #expect(simulation.maxRiderWatts(312..<420) <= Self.ceiling)
        #expect(simulation.overTargetSeconds().isEmpty)
        #expect(simulation.unheldSeconds().isEmpty)
    }

    @Test("R-1: coasting three seconds every twenty, like outdoors, doesn't either")
    func sr_e412b197_ak_x696_manyShortCoasts() {
        let coasts = stride(from: 130, to: 720, by: 20).map { TimeInterval($0)..<TimeInterval($0 + 3) }
        let simulation = Self.ride(rider: VirtualRider.steady().pausing(coasts))
        simulation.run(for: 845)
        #expect(simulation.maxRiderWatts(130..<720) <= Self.ceiling)
        #expect(simulation.overTargetSeconds().isEmpty)
    }

    // MARK: - R-5: control lost

    @Test(
        "R-5 / #663: another app takes the trainer for 40 s — ERG comes back, and without a kick",
        arguments: [false, true]
    )
    func sr_4975afc9_ak_gk0t_controlTakenOver(announced: Bool) {
        let simulation = Self.ride(faults: [(300, .takeOver(seconds: 40, announced: announced))])
        simulation.run(for: 845)
        // The rider rode free at 200 W meanwhile; the app knew and said so.
        #expect(!simulation.seconds[320].trainerHoldsErg)
        #expect(simulation.seconds[330].status == .refused)
        #expect(simulation.seconds[365].trainerHoldsErg)
        #expect(simulation.seconds[365].status == .erg)
        // Issue #663: those 40 s below the target must not count as "the trainer reads low".
        #expect(simulation.maxRiderWatts(345..<720) <= Self.ceiling)
        #expect(simulation.overTargetSeconds().isEmpty)
        #expect(simulation.unheldSeconds().isEmpty)
    }

    @Test("R-5: without pedals a silently lost trainer is noticed by the refresh of the target")
    func sr_4975afc9_ak_x89d_silentLossWithoutPedals() {
        let simulation = Self.ride(
            devices: [.trainer, .strap], faults: [(300, .takeOver(seconds: 5, announced: false))]
        )
        simulation.run(for: 845)
        #expect(!simulation.seconds[303].trainerHoldsErg)
        #expect(simulation.seconds[350].trainerHoldsErg)
        #expect(simulation.unheldSeconds().isEmpty)
    }

    @Test("A trainer that loses its link or its power comes back into ERG on its own")
    func sr_4975afc9_ak_x89d_trainerLinkLost() {
        for fault in [VirtualSensors.Fault.linkLoss(.trainer, seconds: 20), .powerCut(seconds: 20)] {
            let simulation = Self.ride(faults: [(300, fault)])
            simulation.run(for: 845)
            #expect(!simulation.seconds[310].trainerHoldsErg)
            #expect(simulation.seconds[332].trainerHoldsErg)
            #expect(simulation.maxRiderWatts(325..<720) <= Self.ceiling)
            #expect(simulation.unheldSeconds().isEmpty)
            // The pedals kept the recording going.
            #expect(!simulation.recorder.samples.power[290..<340].contains(nil))
        }
    }

    // MARK: - R-6: rejected targets

    @Test("R-6: a target below the trainer's range is held at its lowest, and ERG goes on")
    func sr_565a9e08_ak_qqtk_targetBelowRange() {
        var model = VirtualTrainer.Model()
        model.powerRange = 80...1_800
        let simulation = Self.ride([Self.erg(120, 200), Self.erg(120, 60), Self.erg(120, 200)], model: model)
        simulation.run(for: 365)
        #expect(!simulation.seconds.contains { $0.status == .unsupported })
        #expect(simulation.seconds[200].trainerHoldsErg)
        #expect(simulation.seconds[200].commanded == 80)
        #expect(simulation.seconds[330].status == .erg)
        #expect((170...230).contains(simulation.seconds[330].commanded))
    }

    @Test("Failed or unanswered commands at a segment change only delay the new target")
    func sr_4975afc9_ak_mgt7_commandsFailOrVanish() {
        let failed = Self.ride(faults: [(119, .reject(opCode: 0x05, result: .failed, times: 3))])
        failed.run(for: 300)
        #expect(failed.seconds[136].commanded > 250)
        #expect(!failed.seconds.contains { $0.status == .unsupported })

        let silent = Self.ride(faults: [(115, .silentControlPoint(seconds: 20))])
        silent.run(for: 300)
        #expect(silent.seconds[125].commanded < 200)
        #expect(silent.seconds[145].commanded > 250)
        #expect(silent.unheldSeconds().isEmpty)
    }

    @Test("#663: a trainer that never answers its start command still gets its target")
    func sr_4975afc9_ak_mgt7_startNeverAnswered() {
        let simulation = Self.ride(faults: [(0, .ignore(opCode: TrainerCommand.startOrResume.opCode))])
        simulation.run(for: 60)
        #expect(simulation.seconds[10].trainerHoldsErg)
        #expect(simulation.seconds[10].status == .erg)
    }

    @Test("#663: the controller alone — the start's timeout moves on, a lost trainer isn't corrected")
    func sr_4975afc9_ak_mgt7_controllerFixes() {
        var controller = TrainerController()
        controller.update(target: 200, pedals: nil, at: 0)
        #expect(controller.next(at: 0) == .requestControl)
        controller.received(.init(requestOpCode: 0x00, result: .success), at: 0)
        #expect(controller.next(at: 0) == .startOrResume)
        #expect(controller.next(at: 1) == nil)
        #expect(controller.next(at: TrainerController.responseTimeout) == .targetPower(200))
        controller.received(.init(requestOpCode: 0x05, result: .success), at: 3)

        // Holding 200 W with the pedals on it, long past the settle time: nothing to correct.
        var now: TimeInterval = 4
        while now < 40 {
            controller.update(target: 200, pedals: 200, at: now)
            if let command = controller.next(at: now) {
                controller.received(.init(requestOpCode: command.opCode, result: .success), at: now)
            }
            now += 1
        }
        // Another app takes over; the rider pedals 120 W free for two minutes. The request for
        // control is refused each time, and the pedals' 120 W change nothing.
        controller.machineStatus(.controlPermissionLost)
        while now < 160 {
            controller.update(target: 200, pedals: 120, at: now)
            if let command = controller.next(at: now) {
                #expect(command == .requestControl)
                controller.received(.init(requestOpCode: 0x00, result: .controlNotPermitted), at: now)
            }
            now += 1
        }
        #expect(controller.status == .refused)
        // Control is back: the target goes out as planned, not wound up to 230 W.
        var written: [TrainerCommand] = []
        while now < 175 {
            controller.update(target: 200, pedals: 120, at: now)
            while let command = controller.next(at: now) {
                written.append(command)
                controller.received(.init(requestOpCode: command.opCode, result: .success), at: now)
            }
            now += 1
        }
        #expect(written == [.requestControl, .startOrResume, .targetPower(200)])
        #expect(controller.status == .erg)
    }

    // MARK: - R-7: the plan's end with the screen locked

    @Test("R-7: with the screen locked the ride still pauses exactly at the plan's end")
    func sr_8b27212f_ak_n3x8_planEndLocked() {
        let simulation = Self.ride([Self.erg(60, 150), Self.erg(60, 200)])
        simulation.screenLocked = true
        simulation.run(for: 200)
        #expect(simulation.clock?.isRunning == false)
        #expect(simulation.clock?.pausedByHand == true)
        #expect(abs(simulation.elapsed - 120) < 0.001)
        #expect((120...121).contains(simulation.recorder.samples.count))
        #expect(simulation.seconds.last?.target == nil)
        // The trainer was let go of its target.
        #expect(simulation.sensors.trainer.mode == .flatRoad)
        #expect(!simulation.recorder.samples.power[5..<118].contains(nil))
    }

    @Test("R-7: even when every device is silent across the plan's end")
    func sr_8b27212f_ak_n3x8_planEndLockedAndSilent() {
        let silence = VirtualSensors.Device.allCases.map {
            (at: TimeInterval(110), fault: VirtualSensors.Fault.dropout($0, seconds: 30))
        }
        let simulation = Self.ride([Self.erg(60, 150), Self.erg(60, 200)], faults: silence)
        simulation.screenLocked = true
        simulation.run(for: 200)
        #expect(simulation.clock?.isRunning == false)
        #expect(abs(simulation.elapsed - 120) < 0.001)
        #expect((120...121).contains(simulation.recorder.samples.count))
    }

    // MARK: - Dropouts

    @Test("Pedals silent for 20 s: the trainer's power fills the recording, ERG doesn't move")
    func sr_e412b197_ak_ycm8_pedalDropout() {
        let simulation = Self.ride(faults: [(300, .dropout(.pedals, seconds: 20))])
        simulation.run(for: 845)
        let samples = simulation.recorder.samples
        #expect(!samples.power[295..<330].contains(nil))
        #expect(samples.powerFromTrainer >= 10)
        #expect(simulation.maxRiderWatts(300..<420) <= Self.ceiling)
        #expect(simulation.unheldSeconds().isEmpty)
    }

    @Test("Open (#663 follow-up): a dead pedal costs the rider at most the power match's 15 %")
    func sr_e412b197_ak_ycm8_deadPedal() {
        let simulation = Self.ride(faults: [(300, .pedalScale(0.55))])
        simulation.run(for: 845)
        #expect(simulation.maxRiderWatts(300..<720) <= 300 * (1 + PowerMatch.maxShare) + 3)
        #expect(simulation.unheldSeconds().isEmpty)
    }
}
