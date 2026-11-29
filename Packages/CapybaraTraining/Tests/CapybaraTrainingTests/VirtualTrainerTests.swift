import Testing
import Foundation
@testable import CapybaraTraining

/// The virtual trainer (issue #663): its control point and brake, the simulated devices' bytes,
/// and whole rides on it through the app's real ERG control — the live review's "check on the
/// device" findings R-1, R-5, R-6 and R-7 replayed without a bike, plus what the virtual trainer
/// found itself.
@Suite("VirtualTrainer")
@MainActor
struct VirtualTrainerTests {

    // MARK: - The trainer alone

    @Test("Control point: control first, one app at a time, targets inside the power range")
    func sr_4e5d0012_ak_mx8k_controlPoint() {
        var trainer = VirtualTrainer()
        #expect(trainer.write(.targetPower(200), at: 0) == .controlNotPermitted)
        #expect(trainer.write(.requestControl, at: 0) == .success)
        #expect(trainer.write(.startOrResume, at: 0) == .success)
        #expect(trainer.write(.targetPower(200), at: 0) == .success)
        #expect(trainer.mode == .erg)
        #expect(trainer.commandedWatts == 200)
        #expect(trainer.write(.targetPower(5_000), at: 0) == .invalidParameter)
        #expect(trainer.commandedWatts == 200)
        #expect(trainer.write(.flatRoad, at: 0) == .success)
        #expect(trainer.mode == .flatRoad)
        #expect(trainer.write(.reset, at: 0) == .success)
        #expect(!trainer.hasControl)
        #expect(trainer.mode == .idle)
    }

    @Test("Control point faults: another app, rejected commands, silence")
    func sr_4e5d0012_ak_tznr_controlPointFaults() {
        var trainer = VirtualTrainer()
        _ = trainer.write(.requestControl, at: 0)
        _ = trainer.write(.targetPower(200), at: 0)
        trainer.takeOver(until: 30)
        #expect(trainer.mode == .idle)
        #expect(trainer.write(.targetPower(210), at: 1) == .controlNotPermitted)
        #expect(trainer.write(.requestControl, at: 29) == .controlNotPermitted)
        #expect(trainer.write(.requestControl, at: 30) == .success)

        trainer.reject(opCode: 0x05, with: .failed, times: 2)
        #expect(trainer.write(.startOrResume, at: 31) == .success)
        #expect(trainer.write(.targetPower(210), at: 31) == .failed)
        #expect(trainer.write(.targetPower(210), at: 31) == .failed)
        #expect(trainer.write(.targetPower(210), at: 31) == .success)

        trainer.silenceControlPoint(until: 40)
        #expect(trainer.write(.targetPower(220), at: 35) == nil)
        #expect(trainer.commandedWatts == 210)
        #expect(trainer.write(.targetPower(220), at: 40) == .success)
        trainer.ignore(opCode: 0x07)
        #expect(trainer.write(.startOrResume, at: 41) == nil)
    }

    /// A trainer in ERG at `watts`, after `seconds` of pedalling at `cadence`.
    private static func ergTrainer(
        watts: Int, cadence: Double, seconds: Int, model: VirtualTrainer.Model = VirtualTrainer.Model()
    ) -> VirtualTrainer {
        var trainer = VirtualTrainer(model: model)
        _ = trainer.write(.requestControl, at: 0)
        _ = trainer.write(.targetPower(watts), at: 0)
        for _ in 0..<(seconds * 4) { trainer.step(0.25, cadence: cadence, legWatts: 0) }
        return trainer
    }

    @Test("ERG: the power follows a new target with a lag, whatever the legs want")
    func sr_4e5d0012_ak_mx8k_ergLag() {
        var trainer = Self.ergTrainer(watts: 150, cadence: 90, seconds: 30)
        #expect(abs(trainer.riderWatts - 150) < 1)
        _ = trainer.write(.targetPower(300), at: 30)
        for _ in 0..<4 { trainer.step(0.25, cadence: 90, legWatts: 500) }
        #expect(trainer.riderWatts > 160)
        #expect(trainer.riderWatts < 290)
        for _ in 0..<60 { trainer.step(0.25, cadence: 90, legWatts: 500) }
        #expect(abs(trainer.riderWatts - 300) < 1)
        #expect(abs(trainer.reportedWatts - 300) < 2)
    }

    @Test("Flywheel: no power without pedalling, and it has to spin up again")
    func sr_4e5d0012_ak_mx8k_flywheel() {
        var trainer = Self.ergTrainer(watts: 300, cadence: 90, seconds: 30)
        let rolling = trainer.speedKmh
        for _ in 0..<40 { trainer.step(0.25, cadence: 0, legWatts: 0) }
        #expect(trainer.riderWatts == 0)
        #expect(trainer.speedKmh < rolling / 4)
        // Back on the pedals the brake can't hold 300 W on a slow flywheel right away.
        trainer.step(0.25, cadence: 90, legWatts: 0)
        #expect(trainer.riderWatts < 200)
        for _ in 0..<40 { trainer.step(0.25, cadence: 90, legWatts: 0) }
        #expect(abs(trainer.riderWatts - 300) < 1)
    }

    @Test("Limits: a slow flywheel can't hold a high target, a fast one can't go below its floor")
    func sr_4e5d0012_ak_mx8k_ceilingAndFloor() {
        let grinding = Self.ergTrainer(watts: 300, cadence: 25, seconds: 60)
        #expect(grinding.riderWatts < 250)
        var bigGear = VirtualTrainer.Model()
        bigGear.kmhPerRpm = 0.45
        let spinning = Self.ergTrainer(watts: 100, cadence: 90, seconds: 60, model: bigGear)
        #expect(spinning.riderWatts > 140)
    }

    @Test("Free riding: the legs set the power")
    func sr_4e5d0012_ak_mx8k_freeRiding() {
        var trainer = VirtualTrainer()
        for _ in 0..<20 { trainer.step(0.25, cadence: 85, legWatts: 180) }
        #expect(trainer.riderWatts == 180)
        trainer.step(0.25, cadence: 0, legWatts: 180)
        #expect(trainer.riderWatts == 0)
    }

    // MARK: - The devices

    private static let ids: [VirtualSensors.Device: UUID] = [.trainer: UUID(), .pedals: UUID(), .strap: UUID()]

    private static func id(of device: VirtualSensors.Device) -> UUID {
        ids[device] ?? UUID()
    }

    /// The devices that sent a reading in `events`.
    private static func readings(in events: [VirtualSensors.Event]) -> Set<VirtualSensors.Device> {
        var devices: Set<VirtualSensors.Device> = []
        for case let .reading(device, _) in events { devices.insert(device) }
        return devices
    }

    private static func role(of device: VirtualSensors.Device) -> PairedSensors.Role {
        switch device {
        case .trainer: .trainer
        case .pedals: .powerMeter
        case .strap: .heartRate
        }
    }

    @Test("Devices: connect after a moment, then one notification a second in the real encoding")
    func sr_4e5d0012_ak_mx8k_deviceNotifications() {
        var sensors = VirtualSensors(seed: 7)
        sensors.connect(Set(VirtualSensors.Device.allCases))
        var events: [VirtualSensors.Event] = []
        let effort = VirtualRider.Effort(cadence: 90, watts: 200)
        for _ in 0..<80 { events += sensors.step(0.25, effort: effort) }
        #expect(events.contains(.connected(.trainer)))
        #expect(events.contains(.connected(.pedals)))
        #expect(events.contains(.connected(.strap)))
        #expect(events.contains(.powerRange(0...1_800)))

        var fusion = RideSensorFusion()
        var readings = 0
        var time: TimeInterval = 0
        var replay = VirtualSensors(seed: 7)
        replay.connect(Set(VirtualSensors.Device.allCases))
        for _ in 0..<80 {
            time += 0.25
            for case let .reading(device, reading) in replay.step(0.25, effort: effort) {
                readings += 1
                fusion.ingest(reading, from: Self.id(of: device), role: Self.role(of: device), at: time)
            }
        }
        // 19 s connected, three devices at 1 Hz.
        #expect((54...57).contains(readings))
        let power = fusion.current(.power, at: time)
        #expect(power?.source == .pedals)
        // Free riding at 200 W; the pedals read 2.5 % above, with a little noise.
        #expect(abs((power?.value ?? 0) - 205) < 15)
        let cadence = fusion.current(.cadence, at: time)
        #expect(cadence?.source == .pedals)
        #expect(abs((cadence?.value ?? 0) - 90) < 3)
        #expect((fusion.current(.heartRate, at: time)?.value ?? 0) > 80)
        #expect((fusion.speedKmh(at: time) ?? 0) > 20)
        #expect(fusion.balanceLeft(at: time) == 50)
    }

    @Test("Devices: the same seed rides the same ride")
    func sr_4e5d0012_ak_tznr_deterministic() {
        func run(seed: UInt64) -> [VirtualSensors.Event] {
            var sensors = VirtualSensors(seed: seed)
            sensors.connect([.trainer, .pedals])
            var events: [VirtualSensors.Event] = []
            for _ in 0..<60 { events += sensors.step(0.25, effort: VirtualRider.Effort(cadence: 90, watts: 200)) }
            return events
        }
        #expect(run(seed: 3) == run(seed: 3))
        #expect(run(seed: 3) != run(seed: 4))
    }

    @Test("Device faults: a dropout sends nothing, a lost link comes back, commands get answers")
    func sr_4e5d0012_ak_tznr_deviceFaults() {
        var sensors = VirtualSensors()
        sensors.connect([.trainer, .pedals])
        let effort = VirtualRider.Effort(cadence: 90, watts: 200)
        for _ in 0..<12 { _ = sensors.step(0.25, effort: effort) }
        #expect(sensors.isLinked(.trainer))

        sensors.write(.requestControl)
        var events: [VirtualSensors.Event] = []
        for _ in 0..<2 { events += sensors.step(0.25, effort: effort) }
        #expect(events.contains(.controlResponse(.init(requestOpCode: 0x00, result: .success))))

        #expect(sensors.inject(.dropout(.pedals, seconds: 5)).isEmpty)
        events = []
        for _ in 0..<16 { events += sensors.step(0.25, effort: effort) }
        #expect(!Self.readings(in: events).contains(.pedals))
        #expect(Self.readings(in: events).contains(.trainer))

        #expect(sensors.inject(.linkLoss(.trainer, seconds: 3)) == [.disconnected(.trainer)])
        #expect(!sensors.trainer.hasControl)
        events = []
        for _ in 0..<16 { events += sensors.step(0.25, effort: effort) }
        #expect(events.contains(.connected(.trainer)))
        #expect(sensors.disconnectAll().count == 2)
    }

    @Test("Rider: steady, with pauses, or the seconds of a recorded ride")
    func sr_4e5d0012_ak_mx8k_rider() {
        let steady = VirtualRider.steady(cadence: 88, watts: 210).pausing([10..<20])
        #expect(steady.effort(at: 5) == VirtualRider.Effort(cadence: 88, watts: 210))
        #expect(steady.effort(at: 10).cadence == 0)
        #expect(steady.effort(at: 20).cadence == 88)

        let start = Date(timeIntervalSinceReferenceDate: 0)
        let points = [
            ActivityPoint(time: start, heartRate: 120, cadence: 80, power: 200),
            ActivityPoint(time: start.addingTimeInterval(1), heartRate: 121, cadence: 0, power: 0),
            ActivityPoint(time: start.addingTimeInterval(3), heartRate: 122, power: 240)
        ]
        let recorded = VirtualRider.replaying(ActivitySeries(points: points, start: start))
        #expect(recorded?.effort(at: 0.5) == VirtualRider.Effort(cadence: 80, watts: 200, heartRate: 120))
        #expect(recorded?.effort(at: 1).cadence == 0)
        // A gap in the file is a stop; power without cadence assumes one.
        #expect(recorded?.effort(at: 2) == VirtualRider.Effort(cadence: 0, watts: 0))
        let assumed = VirtualRider.Effort(cadence: VirtualRider.assumedCadence, watts: 240, heartRate: 122)
        #expect(recorded?.effort(at: 3) == assumed)
        #expect(recorded?.effort(at: 60).cadence == 0)
        let heartOnly = ActivitySeries(points: [ActivityPoint(time: start, heartRate: 120)], start: start)
        #expect(VirtualRider.replaying(heartOnly) == nil)
    }
}
