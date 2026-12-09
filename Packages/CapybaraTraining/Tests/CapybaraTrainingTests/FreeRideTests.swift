import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The Ride tab (issue #464): a free ride's settings and their log, the resistance command for
/// Free mode, where a ride from the tab lands, and how an abandoned one is cleaned up.
@Suite("FreeRide")
@MainActor
struct FreeRideTests {

    private static let profile = PowerProfile(thresholdWatts: 275, maxHeartRate: 186)

    // MARK: - Settings

    @Test("Start: the last ERG value, else 65 % of the FTP, else 180 W; resistance 30 %, no cadence")
    func sr_21c2177d_ak_czhm_startValues() {
        #expect(FreeRide.defaultErgWatts(profile: Self.profile, last: nil) == 180) // 178.75 → 180
        #expect(FreeRide.defaultErgWatts(profile: PowerProfile(thresholdWatts: 300), last: nil) == 195)
        #expect(FreeRide.defaultErgWatts(profile: Self.profile, last: 230) == 230)
        #expect(FreeRide.defaultErgWatts(profile: Self.profile, last: 0) == 180)
        #expect(FreeRide.defaultErgWatts(profile: nil, last: nil) == 180)
        #expect(FreeRide.defaultErgWatts(profile: nil, last: 900) == 600)
        let start = FreeRide.start(profile: Self.profile, lastErgWatts: nil)
        #expect(start.current == FreeRide.Setting(mode: .erg, ergWatts: 180, resistancePercent: 30))
        #expect(start.ergTarget == 180)
        #expect(start.resistanceTarget == nil)
        #expect(start.cadenceTarget == nil)
        #expect(start.cadenceCorridor == nil)
        #expect(FreeRide.shareOfFTP(180, profile: Self.profile) == 65)
        #expect(FreeRide.shareOfFTP(180, profile: nil) == nil)
    }

    @Test("±: 5 W (long press 25 W onto the grid) in ERG, 5 % in Free, within the ranges")
    func sr_21c2177d_ak_mshn_steps() {
        var settings = FreeRide.start(profile: nil, lastErgWatts: 183)
        settings.step(up: true, at: 100)
        #expect(settings.current.ergWatts == 185)  // off-grid snaps up to the next 5
        settings.step(up: true, long: true, at: 101)
        #expect(settings.current.ergWatts == 200)
        settings.step(up: true, long: true, at: 102)
        #expect(settings.current.ergWatts == 225)
        settings.step(up: false, at: 103)
        #expect(settings.current.ergWatts == 220)

        settings.setMode(.free, at: 104)
        #expect(settings.ergTarget == nil)
        #expect(settings.resistanceTarget == 30)
        settings.step(up: true, at: 105)
        #expect(settings.resistanceTarget == 35)
        for second in 0..<30 { settings.step(up: false, at: 106 + Double(second)) }
        #expect(settings.resistanceTarget == 0)
        // Free mode keeps the ERG value for the way back.
        settings.setMode(.erg, at: 200)
        #expect(settings.ergTarget == 220)

        var high = FreeRide.start(profile: nil, lastErgWatts: 590)
        high.step(up: true, long: true, at: 0)
        #expect(high.current.ergWatts == 600)
        high.step(up: true, at: 1)
        #expect(high.current.ergWatts == 600)
        var low = FreeRide.start(profile: nil, lastErgWatts: 55)
        low.step(up: false, long: true, at: 0)
        #expect(low.current.ergWatts == 50)
    }

    @Test("Cadence target: + from off starts at 60, − below 60 is off, 120 at most")
    func sr_21c2177d_ak_mshn_cadence() {
        var settings = FreeRide.start(profile: nil, lastErgWatts: nil)
        settings.stepCadence(up: false)
        #expect(settings.cadenceTarget == nil)
        settings.stepCadence(up: true)
        #expect(settings.cadenceTarget == 60)
        #expect(settings.cadenceCorridor == TargetCorridor.Range(55, 65))
        settings.stepCadence(up: false)
        #expect(settings.cadenceTarget == nil)
        for _ in 0..<20 { settings.stepCadence(up: true) }
        #expect(settings.cadenceTarget == 120)
        // Not a trainer change: nothing is logged.
        #expect(settings.changes.isEmpty)
    }

    @Test("The log: quick taps are one change, a change back undoes it, early ones move the start")
    func sr_21c2177d_ak_p8cf_changeLog() {
        var settings = FreeRide.start(profile: nil, lastErgWatts: 180)
        // In the first seconds: the start setting itself changes.
        settings.step(up: true, at: 3)
        #expect(settings.start.ergWatts == 185)
        #expect(settings.changes.isEmpty)

        settings.step(up: true, at: 300)
        settings.step(up: true, at: 302)
        settings.step(up: true, at: 305)
        #expect(settings.changes == [
            FreeRide.Change(elapsed: 300, setting: .init(mode: .erg, ergWatts: 200, resistancePercent: 30))
        ])
        // Back to 185 within the window: the change is gone.
        settings.step(up: false, long: false, at: 306)
        settings.step(up: false, long: false, at: 307)
        settings.step(up: false, long: false, at: 308)
        #expect(settings.changes.isEmpty)

        settings.setMode(.free, at: 600)
        settings.step(up: true, at: 900)
        #expect(settings.changes.map(\.elapsed) == [600, 900])
        #expect(settings.changes.last?.setting == .init(mode: .free, ergWatts: 185, resistancePercent: 35))
    }

    @Test("Saved: one segment per setting, whole seconds up to the end, ERG holds its watts")
    func sr_21c2177d_ak_p8cf_segments() {
        var settings = FreeRide.start(profile: nil, lastErgWatts: 180)
        settings.stepCadence(up: true)
        settings.setMode(.free, at: 600.4)
        settings.step(up: true, at: 1_200.7)
        // A change after the end is ignored.
        settings.changes.append(.init(elapsed: 5_000, setting: settings.current))
        let segments = FreeRide.segments(settings, endedAt: 1_800.9)
        #expect(segments.map(\.seconds) == [600, 600, 600])
        #expect(segments.map(\.name) == ["Free ride 1", "Free ride 2", "Free ride 3"])
        #expect(segments[0].mode == .erg)
        #expect(segments[0].power == TargetCorridor.Range(180, 180))
        #expect(segments[0].ergWatts == 180)
        #expect(segments[1].mode == .free)
        #expect(segments[1].power == nil)
        #expect(segments[1].note == "Resistance 30 %")
        #expect(segments[2].note == "Resistance 35 %")
        #expect(segments.allSatisfy { $0.cadence == TargetCorridor.Range(55, 65) })
        // The timeline finishes every one of them at the end.
        let results = RideTimeline.segmentResults(planned: segments.map(\.seconds), skips: [], endedAt: 1_800.9)
        #expect(results.allSatisfy { !$0.skipped })

        let plain = FreeRide.segments(FreeRide.start(profile: nil, lastErgWatts: nil), endedAt: 2_700)
        #expect(plain.map(\.name) == ["Free ride"])
        #expect(plain.map(\.seconds) == [2_700])
    }

    @Test("The settings travel in the ride state; older states decode without them")
    func sr_21c2177d_ak_p8cf_storedSettings() throws {
        let dayID = UUID()
        var settings = FreeRide.start(profile: nil, lastErgWatts: 200)
        settings.setMode(.free, at: 400)
        let raw = ActiveRideState(dayId: dayID, freeRide: settings).encoded()
        #expect(ActiveRideState.freeRide(in: raw, forDayID: dayID) == settings)
        #expect(ActiveRideState.freeRide(in: raw, forDayID: UUID()) == nil)
        let older = #"{"dayId":"\#(dayID.uuidString)","skips":[]}"#
        #expect(ActiveRideState.decode(older)?.freeRide == nil)
    }

    // MARK: - Resistance

    private static func run(_ controller: inout TrainerController, at now: TimeInterval) -> [TrainerCommand] {
        var written: [TrainerCommand] = []
        while let command = controller.next(at: now) {
            written.append(command)
            controller.received(.init(requestOpCode: command.opCode, result: .success), at: now)
        }
        return written
    }

    @Test("Free mode sets the resistance level: control, start, level; a new level once")
    func sr_21c2177d_ak_jk7p_resistance() {
        #expect(TrainerCommand.targetResistance(300).bytes == Data([0x04, 0x2C, 0x01]))
        #expect(TrainerCommand.targetResistance(-20).bytes == Data([0x04, 0xEC, 0xFF]))
        // Without the trainer's range, 0–100 % go out as 0.0–100.0 (the KICKR's levels).
        #expect(ResistanceLevelRange.assumed.level(forPercent: 30) == 300)
        #expect(ResistanceLevelRange.assumed.level(forPercent: 150) == 1_000)
        #expect(ResistanceLevelRange.assumed.level(forPercent: -5) == 0)

        var controller = TrainerController()
        controller.update(target: nil, resistance: 30, pedals: nil, at: 0)
        #expect(Self.run(&controller, at: 0) == [.requestControl, .startOrResume, .targetResistance(300)])
        #expect(controller.status == .off)
        #expect(!controller.isErg)
        controller.update(target: nil, resistance: 30, pedals: nil, at: 1)
        #expect(Self.run(&controller, at: 1).isEmpty)
        controller.update(target: nil, resistance: 35, pedals: nil, at: 2)
        #expect(Self.run(&controller, at: 2) == [.targetResistance(350)])
        // ERG takes over; a pause rides flat road.
        controller.update(target: 180, resistance: 35, pedals: nil, at: 3)
        #expect(Self.run(&controller, at: 3) == [.targetPower(180)])
        #expect(controller.isErg)
        controller.update(target: nil, resistance: nil, pedals: nil, at: 4)
        #expect(Self.run(&controller, at: 4) == [.flatRoad])
    }

    @Test("A trainer without resistance levels rides Free mode on flat road")
    func sr_21c2177d_ak_jk7p_resistanceUnsupported() {
        var controller = TrainerController()
        controller.update(target: nil, resistance: 30, pedals: nil, at: 0)
        #expect(controller.next(at: 0) == .requestControl)
        controller.received(.init(requestOpCode: 0x00, result: .success), at: 0)
        #expect(controller.next(at: 0) == .startOrResume)
        controller.received(.init(requestOpCode: 0x07, result: .success), at: 0)
        #expect(controller.next(at: 0) == .targetResistance(300))
        controller.received(.init(requestOpCode: 0x04, result: .notSupported), at: 0)
        #expect(controller.refusesResistance)
        #expect(Self.run(&controller, at: 1) == [.flatRoad])
        controller.update(target: nil, resistance: 40, pedals: nil, at: 2)
        #expect(Self.run(&controller, at: 2).isEmpty)
        #expect(controller.status == .off)
        #expect(controller.release() == .reset)
    }

    @Test("Free mode lays the percent onto the trainer's own resistance range, in its steps")
    func sr_21c2177d_ak_zbdx_resistanceRange() {
        // Minimum 0, maximum 20.0, increment 0.5 (in the unit of 0.1).
        let range = ResistanceLevelRange.parse(Data([0x00, 0x00, 0xC8, 0x00, 0x05, 0x00]))
        #expect(range == ResistanceLevelRange(lower: 0, upper: 200, increment: 5))
        #expect(range?.level(forPercent: 0) == 0)
        #expect(range?.level(forPercent: 30) == 60)
        #expect(range?.level(forPercent: 33) == 65)
        #expect(range?.level(forPercent: 100) == 200)
        // An offset range and an increment that doesn't reach the top exactly stay inside it.
        let offset = ResistanceLevelRange(lower: 10, upper: 107, increment: 10)
        #expect(offset.level(forPercent: 0) == 10)
        #expect(offset.level(forPercent: 100) == 107)
        // Unreadable ranges are dropped; a missing increment counts as 1.
        #expect(ResistanceLevelRange.parse(Data([0xC8, 0x00, 0xC8, 0x00, 0x01, 0x00])) == nil)
        #expect(ResistanceLevelRange.parse(Data([0x00, 0x00])) == nil)
        #expect(ResistanceLevelRange.parse(Data([0x00, 0x00, 0x64, 0x00]))?.increment == 1)

        var controller = TrainerController()
        controller.setResistanceRange(range)
        controller.update(target: nil, resistance: 30, pedals: nil, at: 0)
        #expect(Self.run(&controller, at: 0) == [.requestControl, .startOrResume, .targetResistance(60)])
    }

    @Test("A refused resistance level is tried again after the trainer connects anew")
    func sr_21c2177d_ak_zbdx_resistanceAfterReconnect() {
        var controller = TrainerController()
        controller.update(target: nil, resistance: 30, pedals: nil, at: 0)
        #expect(controller.next(at: 0) == .requestControl)
        controller.received(.init(requestOpCode: 0x00, result: .success), at: 0)
        #expect(controller.next(at: 0) == .startOrResume)
        controller.received(.init(requestOpCode: 0x07, result: .success), at: 0)
        #expect(controller.next(at: 0) == .targetResistance(300))
        controller.received(.init(requestOpCode: 0x04, result: .invalidParameter), at: 0)
        #expect(controller.refusesResistance)

        controller.trainerDisconnected()
        #expect(!controller.refusesResistance)
        controller.setResistanceRange(ResistanceLevelRange(lower: 0, upper: 200, increment: 1))
        controller.update(target: nil, resistance: 30, pedals: nil, at: 1)
        #expect(Self.run(&controller, at: 1) == [.requestControl, .startOrResume, .targetResistance(60)])
        #expect(!controller.refusesResistance)
    }

    // MARK: - Where a ride lands

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 3_600) ?? .gmt
        return calendar
    }()

    private static func date(_ day: Int, hour: Int = 0) -> Date {
        // 2026-11-23 is day 0.
        let base = Date(timeIntervalSince1970: 1_795_388_400)
        return base.addingTimeInterval(TimeInterval(day * 86_400 + hour * 3_600))
    }

    @Test("Placement: the cycle spanning the date, else the last one started, else the first")
    func sr_9ad44415_ak_t18c_placement() {
        let cycles = [[Self.date(-14), Self.date(-10)], [Self.date(-7), Self.date(-3)], [Self.date(0), Self.date(4)]]
        #expect(RideTabStart.cycleIndex(cycleDays: cycles, on: Self.date(2, hour: 9), calendar: Self.calendar) == 2)
        #expect(RideTabStart.cycleIndex(cycleDays: cycles, on: Self.date(-5), calendar: Self.calendar) == 1)
        // Between two cycles: the one before.
        #expect(RideTabStart.cycleIndex(cycleDays: cycles, on: Self.date(-1), calendar: Self.calendar) == 1)
        #expect(RideTabStart.cycleIndex(cycleDays: cycles, on: Self.date(9), calendar: Self.calendar) == 2)
        #expect(RideTabStart.cycleIndex(cycleDays: cycles, on: Self.date(-30), calendar: Self.calendar) == 0)
        #expect(RideTabStart.cycleIndex(cycleDays: [], on: Self.date(0), calendar: Self.calendar) == nil)
        #expect(RideTabStart.cycleIndex(cycleDays: [[]], on: Self.date(0), calendar: Self.calendar) == 0)

        let days = [Self.date(0), Self.date(2), Self.date(4)]
        #expect(RideTabStart.insertionIndex(dayDates: days, date: Self.date(2, hour: 18), calendar: Self.calendar) == 2)
        #expect(RideTabStart.insertionIndex(dayDates: days, date: Self.date(-1), calendar: Self.calendar) == 0)
        #expect(RideTabStart.insertionIndex(dayDates: days, date: Self.date(5), calendar: Self.calendar) == 3)
    }

    /// A running block with two cycles of strength days around today.
    private func runningBlock(profile: AthleteProfile, context: ModelContext) -> TrainingBlock {
        let block = TrainingBlock()
        block.name = "Running"
        block.startDate = Self.date(-7)
        block.profile = profile
        context.insert(block)
        for (cycleIndex, offsets) in [[-7, -4], [0, 3]].enumerated() {
            let cycle = TrainingCycle()
            cycle.sortOrder = cycleIndex
            cycle.block = block
            context.insert(cycle)
            for (order, offset) in offsets.enumerated() {
                let day = TrainingDay()
                day.date = Self.date(offset)
                day.sortOrder = order
                day.cycle = cycle
                if offset < 0 { day.status = .completed }
                context.insert(day)
            }
        }
        return block
    }

    @Test("A ride from the tab joins today's cycle of the running block, after a strength day")
    func sr_9ad44415_ak_t18c_rideInRunningBlock() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); context.insert(profile)
        let block = runningBlock(profile: profile, context: context)
        let template = try #require(RideLibrary.template(id: "threshold-3x8"))

        let ride = RideTabStart.makeRide(
            template: template, scaling: DailyScaling(overallPercent: -5), profile: profile,
            now: Self.date(0, hour: 18), calendar: Self.calendar, context: context
        )
        let week = block.sortedCycles[1].sortedDays
        #expect(week.map(\.id) == [week[0].id, ride.id, week[2].id])
        #expect(week.map(\.sortOrder) == [0, 1, 2])
        #expect(ride.date == Self.calendar.startOfDay(for: Self.date(0)))
        #expect(ride.isCycling)
        #expect(ride.rideOrigin == .library)
        #expect(ride.rideTemplateId == "threshold-3x8")
        #expect(ride.rideName == "Threshold 3 × 8")
        #expect(ride.rideScaling?.scaling.overallPercent == -5)
        #expect(!ride.isFreeRide)
        #expect(!profile.blocks.contains { $0.holdsFreeRides })
    }

    @Test("Without a running block a free ride goes to the Free rides container, made once")
    func sr_9ad44415_ak_mw9w_rideInContainer() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); context.insert(profile)
        let closed = TrainingBlock()
        closed.isClosed = true
        closed.profile = profile
        context.insert(closed)

        let first = RideTabStart.makeRide(
            template: nil, profile: profile, now: Self.date(0, hour: 7), calendar: Self.calendar, context: context
        )
        #expect(first.isFreeRide)
        #expect(first.hasRidePlan)
        #expect(first.rideName == "Free ride")
        #expect(first.rideSegments.isEmpty)
        let holder = try #require(profile.blocks.first { $0.holdsFreeRides })
        #expect(holder.name == RideTabStart.containerName)
        #expect(holder.isClosed == true)
        #expect(BlockLifecycle.isClosed(holder.lifecycleCandidate))
        #expect(holder.sortedCycles.count == 1)

        let second = RideTabStart.makeRide(
            template: nil, profile: profile, now: Self.date(1, hour: 7), calendar: Self.calendar, context: context
        )
        #expect(profile.blocks.filter(\.holdsFreeRides).count == 1)
        #expect(holder.allDays.map(\.id) == [first.id, second.id])
        // The container never counts as the running block.
        #expect(RideTabStart.runningBlock(of: profile) == nil)
    }

    @Test("A Free rides container reopened from History is closed again, rides kept; other blocks untouched")
    func sr_9ad44415_ak_mw9w_closeReopenedContainer() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); context.insert(profile)
        let ride = RideTabStart.makeRide(
            template: nil, profile: profile, now: Self.date(0, hour: 7), calendar: Self.calendar, context: context
        )
        let holder = try #require(profile.blocks.first { $0.holdsFreeRides })
        holder.isClosed = false  // the old History "Reopen"
        let reopened = TrainingBlock()
        reopened.isClosed = false
        reopened.profile = profile
        context.insert(reopened)
        try context.save()

        #expect(RideTabStart.closeReopenedContainers(context: context))

        #expect(holder.isClosed == true)
        #expect(holder.allDays.map(\.id) == [ride.id])
        #expect(reopened.isClosed == false)
        // A second run finds nothing left to fix.
        #expect(RideTabStart.closeReopenedContainers(context: context))
        #expect(holder.isClosed == true)
    }

    @Test("The export marks the Free rides container and leaves real blocks unmarked")
    func sr_9ad44415_ak_mw9w_exportMarksContainer() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); context.insert(profile)
        _ = RideTabStart.makeRide(
            template: nil, profile: profile, now: Self.date(0, hour: 7), calendar: Self.calendar, context: context
        )
        let holder = try #require(profile.blocks.first { $0.holdsFreeRides })
        let real = TrainingBlock()
        real.profile = profile
        context.insert(real)
        try context.save()

        #expect(InterchangeExportBuilder.blockRecord(holder).holdsFreeRides == true)
        #expect(InterchangeExportBuilder.blockRecord(real).holdsFreeRides == nil)
    }

    @Test("Saving a free ride turns its settings into segments; an abandoned one is removed")
    func sr_21c2177d_ak_p8cf_freeRideLifecycle() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); context.insert(profile)
        let ride = RideTabStart.makeRide(template: nil, profile: profile, calendar: Self.calendar, context: context)
        RideDayActions.stampStart(ride, at: Self.date(0, hour: 7), profile: Self.profile, context: context)
        #expect(!RideTabStart.isAbandoned(ride, stopwatchDayID: ride.id))

        var settings = FreeRide.start(profile: Self.profile, lastErgWatts: nil)
        settings.setMode(.free, at: 900)
        RideDayActions.materializeFreeRide(ride, settings: settings, endedAt: 1_800)
        #expect(ride.rideSegments.map(\.seconds) == [900, 900])
        let result = RideDayActions.result(
            planned: ride.effectiveRideSegments,
            origin: .live(skips: [], endedAt: 1_800, startedAt: ride.startedAt),
            entry: .init(durationSeconds: 1_800), now: Self.date(0, hour: 8)
        )
        #expect(RideDayActions.finish(ride, result: result, context: context))
        #expect(!ride.isFreeRide)
        #expect(ride.rideOrigin == .free)
        #expect(!RideTabStart.isAbandoned(ride, stopwatchDayID: nil))
        // Saved again later (reopened): the segments stay as ridden.
        RideDayActions.materializeFreeRide(ride, settings: nil, endedAt: 60)
        #expect(ride.rideSegments.map(\.seconds) == [900, 900])

        // Thrown away: planned again, not started, and gone once cleaned up.
        let other = RideTabStart.makeRide(template: nil, profile: profile, calendar: Self.calendar, context: context)
        RideDayActions.stampStart(other, at: Self.date(0, hour: 9), profile: nil, context: context)
        RideDayActions.discardStart(other, context: context)
        #expect(RideTabStart.isAbandoned(other, stopwatchDayID: nil))
        #expect(!RideTabStart.isAbandoned(other, stopwatchDayID: other.id))
        let otherID = other.id
        RideTabStart.removeAbandoned(
            try context.fetch(FetchDescriptor<TrainingDay>()), stopwatchDayID: nil, context: context
        )
        let remaining = try context.fetch(FetchDescriptor<TrainingDay>()).map(\.id)
        #expect(remaining.contains(ride.id))
        #expect(!remaining.contains(otherID))
    }

    @Test("A free ride saved without stored settings counts as ridden free")
    func sr_21c2177d_ak_p8cf_freeRideWithoutSettings() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); context.insert(profile)
        let ride = RideTabStart.makeRide(template: nil, profile: profile, calendar: Self.calendar, context: context)
        RideDayActions.materializeFreeRide(ride, settings: nil, endedAt: 1_234.5)
        #expect(ride.rideSegments.count == 1)
        #expect(ride.rideSegments[0].mode == .free)
        #expect(ride.rideSegments[0].seconds == 1_234)
    }

    @Test("The Ride tab's raw value is stable")
    func sr_9ad44415_ak_mw9w_rideTab() {
        #expect(AppTab.ride.rawValue == "ride")
        #expect(AppTabRouting.initialSelection(initialTab: nil, storedRaw: "ride").tab == .ride)
    }
}
