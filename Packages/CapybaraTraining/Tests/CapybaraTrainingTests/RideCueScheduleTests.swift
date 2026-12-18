import Testing
import Foundation
@testable import CapybaraTraining

/// Issue #958: the live ride's touch cues — three ticks before a segment hands over, one cue by
/// the next segment's effort, one warning per stretch outside the target.
@Suite("RideCueSchedule")
struct RideCueScheduleTests {

    private typealias Cue = RideCueSchedule.Cue

    private static let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// A segment of `seconds` that targets `watts` in ERG, or a free one without a power target.
    private static func segment(_ seconds: Int, watts: Int? = nil) -> RideSegment {
        guard let watts else { return RideSegment(name: "Free", seconds: seconds, mode: .free) }
        return RideSegment(
            name: "\(watts) W", seconds: seconds, mode: .erg, power: .init(Double(watts), Double(watts))
        )
    }

    /// A corridor that has seen one reading (`nil`: none), so it shows its state at once.
    private static func corridor(
        _ metric: TargetCorridor.Metric, _ lower: Double, _ upper: Double, value: Double?
    ) -> CorridorTracker {
        var tracker = CorridorTracker(metric: metric, range: .init(lower, upper), smoothingWindow: 0)
        tracker.record(value, at: start)
        return tracker
    }

    private static let powerBelow = corridor(.power, 190, 210, value: 150)
    private static let powerIn = corridor(.power, 190, 210, value: 200)

    /// One screen update of a planned ride at `elapsed`.
    private static func step(
        _ schedule: inout RideCueSchedule, _ segments: [RideSegment], at elapsed: TimeInterval,
        skips: [TimeInterval] = [], running: Bool = true, corridors: [CorridorTracker] = []
    ) -> Cue? {
        let position = RideTimeline.position(planned: segments.map(\.seconds), skips: skips, at: elapsed)
        return schedule.cue(
            at: elapsed, isRunning: running, segments: segments, position: position, corridors: corridors
        )
    }

    /// Every cue of a planned ride updated once a second over `seconds`, by ride second.
    private static func ride(
        _ segments: [RideSegment], _ seconds: ClosedRange<Int>, schedule: inout RideCueSchedule,
        corridors: (Int) -> [CorridorTracker] = { _ in [] }
    ) -> [Int: Cue] {
        var cues: [Int: Cue] = [:]
        for second in seconds {
            if let cue = step(&schedule, segments, at: TimeInterval(second), corridors: corridors(second)) {
                cues[second] = cue
            }
        }
        return cues
    }

    // MARK: - Ticks before a segment changes (SR-ffc904)

    @Test("Ticks at 3, 2 and 1 seconds left, none before")
    func sr_0cffc904_ak_vnqb_ticksAtThreeTwoOne() {
        var schedule = RideCueSchedule()
        let segments = [Self.segment(60, watts: 150), Self.segment(60, watts: 150)]
        let cues = Self.ride(segments, 0...59, schedule: &schedule)
        #expect(cues == [57: .countdown(secondsLeft: 3), 58: .countdown(secondsLeft: 2), 59: .countdown(secondsLeft: 1)])
    }

    @Test("A tick never plays twice in a segment, also across a pause")
    func sr_0cffc904_ak_wz43_noTickTwice() {
        var schedule = RideCueSchedule()
        let segments = [Self.segment(60, watts: 150), Self.segment(60, watts: 150)]
        #expect(Self.step(&schedule, segments, at: 56) == nil)
        #expect(Self.step(&schedule, segments, at: 57) == .countdown(secondsLeft: 3))
        #expect(Self.step(&schedule, segments, at: 57.4) == nil)
        #expect(Self.step(&schedule, segments, at: 57.9) == nil)
        #expect(Self.step(&schedule, segments, at: 58) == .countdown(secondsLeft: 2))
        // Paused at 1.8 s left, resumed: the 2 doesn't come again.
        #expect(Self.step(&schedule, segments, at: 58.2, running: false) == nil)
        #expect(Self.step(&schedule, segments, at: 58.2) == nil)
        #expect(Self.step(&schedule, segments, at: 59) == .countdown(secondsLeft: 1))
        #expect(Self.step(&schedule, segments, at: 59.5) == nil)
    }

    @Test("No ticks before the ride's end or in a short segment")
    func sr_0cffc904_ak_ccc9_noTicksAtTheEndOrInShortSegments() {
        var last = RideCueSchedule()
        let segments = [Self.segment(60, watts: 150), Self.segment(60, watts: 150)]
        #expect(Self.ride(segments, 100...119, schedule: &last).isEmpty)

        var short = RideCueSchedule()
        let shortFirst = [Self.segment(9, watts: 150), Self.segment(60, watts: 150)]
        #expect(Self.ride(shortFirst, 0...8, schedule: &short).isEmpty)

        // Ten seconds is long enough.
        var ten = RideCueSchedule()
        let tenFirst = [Self.segment(10, watts: 150), Self.segment(60, watts: 150)]
        #expect(Self.ride(tenFirst, 0...9, schedule: &ten).count == 3)
    }

    @Test("No ticks while paused or before the start")
    func sr_0cffc904_ak_xr2q_noTicksWhilePaused() {
        var schedule = RideCueSchedule()
        let segments = [Self.segment(60, watts: 150), Self.segment(60, watts: 150)]
        for second in 50...59 {
            #expect(Self.step(&schedule, segments, at: TimeInterval(second), running: false) == nil)
        }
        var ready = RideCueSchedule()
        #expect(Self.step(&ready, [Self.segment(3, watts: 150), Self.segment(60)], at: 0, running: false) == nil)
    }

    @Test("A late update plays only the current second's tick")
    func sr_0cffc904_ak_j5b7_lateUpdatePlaysOnlyTheCurrentTick() {
        var schedule = RideCueSchedule()
        let segments = [Self.segment(60, watts: 150), Self.segment(60, watts: 150)]
        #expect(Self.step(&schedule, segments, at: 50) == nil)
        #expect(Self.step(&schedule, segments, at: 58) == .countdown(secondsLeft: 2))
        #expect(Self.step(&schedule, segments, at: 58.5) == nil)
        #expect(Self.step(&schedule, segments, at: 59) == .countdown(secondsLeft: 1))
    }

    // MARK: - The start of a segment (SR-b180b0)

    @Test("Into a harder segment")
    func sr_acb180b0_ak_gkwf_harder() {
        var schedule = RideCueSchedule()
        let segments = [Self.segment(60, watts: 150), Self.segment(60, watts: 250)]
        #expect(Self.step(&schedule, segments, at: 59.5) == .countdown(secondsLeft: 1))
        #expect(Self.step(&schedule, segments, at: 60) == .intervalChange(.harder))
        #expect(Self.step(&schedule, segments, at: 61) == nil)
    }

    @Test("Into an easier segment")
    func sr_acb180b0_ak_kv2r_easier() {
        var schedule = RideCueSchedule()
        let segments = [Self.segment(60, watts: 250), Self.segment(60, watts: 150)]
        #expect(Self.step(&schedule, segments, at: 59.5) == .countdown(secondsLeft: 1))
        #expect(Self.step(&schedule, segments, at: 60.4) == .intervalChange(.easier))
    }

    @Test("Into a segment as hard, or one without a power target")
    func sr_acb180b0_ak_qdcy_same() {
        var equal = RideCueSchedule()
        let level = [Self.segment(60, watts: 200), Self.segment(60, watts: 200)]
        _ = Self.step(&equal, level, at: 59.5)
        #expect(Self.step(&equal, level, at: 60) == .intervalChange(.same))

        var free = RideCueSchedule()
        let intoFree = [Self.segment(60, watts: 200), Self.segment(60)]
        _ = Self.step(&free, intoFree, at: 59.5)
        #expect(Self.step(&free, intoFree, at: 60) == .intervalChange(.same))

        // A range's middle counts like ERG watts: 180–220 W against an explicit 200 W.
        let range = RideSegment(name: "Range", seconds: 60, mode: .free, power: .init(180, 220))
        let explicit = RideSegment(name: "ERG", seconds: 60, mode: .erg, power: .init(100, 300), ergWatts: 210)
        #expect(RideCueSchedule.effort(from: range, to: explicit) == .harder)
        #expect(RideCueSchedule.effort(from: explicit, to: range) == .easier)
    }

    @Test("A skip gives the next segment's cue")
    func sr_acb180b0_ak_ys4d_skipGivesTheCue() {
        var schedule = RideCueSchedule()
        let segments = [Self.segment(600, watts: 150), Self.segment(600, watts: 250)]
        #expect(Self.step(&schedule, segments, at: 100) == nil)
        #expect(Self.step(&schedule, segments, at: 101, skips: [100.5]) == .intervalChange(.harder))
        #expect(Self.step(&schedule, segments, at: 102, skips: [100.5]) == nil)
    }

    @Test("No cue for a jump, an undone skip or the ride's end")
    func sr_acb180b0_ak_wm80_noCueForJumpsUndoOrTheEnd() {
        let segments = [Self.segment(600, watts: 150), Self.segment(600, watts: 250), Self.segment(600, watts: 100)]
        var jump = RideCueSchedule()
        #expect(Self.step(&jump, segments, at: 10) == nil)
        #expect(Self.step(&jump, segments, at: 1300) == nil)

        var undo = RideCueSchedule()
        _ = Self.step(&undo, segments, at: 100)
        #expect(Self.step(&undo, segments, at: 101, skips: [100.5]) == .intervalChange(.harder))
        #expect(Self.step(&undo, segments, at: 102) == nil)
        // Riding on in the segment brought back is quiet too.
        #expect(Self.step(&undo, segments, at: 103) == nil)

        var end = RideCueSchedule()
        _ = Self.step(&end, segments, at: 1799)
        #expect(Self.step(&end, segments, at: 1800) == nil)
        #expect(Self.step(&end, segments, at: 1801) == nil)
    }

    // MARK: - One warning off target (SR-2b55ef)

    @Test("One warning after 10 s below the power target")
    func sr_042b55ef_ak_vp44_warnsAfterTenSeconds() {
        var schedule = RideCueSchedule()
        let segments = [Self.segment(600, watts: 200)]
        let cues = Self.ride(segments, 0...30, schedule: &schedule) { _ in [Self.powerBelow] }
        #expect(cues == [10: .offTarget])
    }

    @Test("A free ride warns once after 10 s above the cadence target")
    func sr_042b55ef_ak_xgx6_freeRideWarns() {
        var schedule = RideCueSchedule()
        let corridors = [Self.powerIn, Self.corridor(.cadence, 85, 95, value: 110)]
        var cues: [Int: Cue] = [:]
        for second in 0...30 {
            if let cue = schedule.cue(at: TimeInterval(second), isRunning: true, corridors: corridors) {
                cues[second] = cue
            }
        }
        #expect(cues == [10: .offTarget])
    }

    @Test("No second warning while the ride stays off target, over a new segment too")
    func sr_042b55ef_ak_r489_noRepeat() {
        var schedule = RideCueSchedule()
        let segments = [Self.segment(40, watts: 200), Self.segment(600, watts: 200)]
        let cues = Self.ride(segments, 0...100, schedule: &schedule) { _ in [Self.powerBelow] }
        #expect(cues == [
            10: .offTarget,
            37: .countdown(secondsLeft: 3), 38: .countdown(secondsLeft: 2), 39: .countdown(secondsLeft: 1),
            40: .intervalChange(.same)
        ])
    }

    @Test("Back in target arms the warning again")
    func sr_042b55ef_ak_wrpp_returnArmsAgain() {
        var schedule = RideCueSchedule()
        let segments = [Self.segment(600, watts: 200)]
        let cues = Self.ride(segments, 0...40, schedule: &schedule) { $0 == 11 ? [Self.powerIn] : [Self.powerBelow] }
        #expect(cues == [10: .offTarget, 22: .offTarget])
    }

    @Test("A pause, a missing reading or a new target starts the count again")
    func sr_042b55ef_ak_nczm_countStartsAgain() {
        let segments = [Self.segment(600, watts: 200)]

        var paused = RideCueSchedule()
        for second in 0...8 { _ = Self.step(&paused, segments, at: TimeInterval(second), corridors: [Self.powerBelow]) }
        #expect(Self.step(&paused, segments, at: 9, running: false, corridors: [Self.powerBelow]) == nil)
        let afterPause = Self.ride(segments, 10...25, schedule: &paused) { _ in [Self.powerBelow] }
        #expect(afterPause == [20: .offTarget])

        var lost = RideCueSchedule()
        let noReading = Self.corridor(.power, 190, 210, value: nil)
        let lostCues = Self.ride(segments, 0...25, schedule: &lost) { $0 == 9 ? [noReading] : [Self.powerBelow] }
        #expect(lostCues == [20: .offTarget])

        var moved = RideCueSchedule()
        let newTarget = Self.corridor(.power, 230, 250, value: 150)
        let movedCues = Self.ride(segments, 0...25, schedule: &moved) { $0 >= 8 ? [newTarget] : [Self.powerBelow] }
        #expect(movedCues == [18: .offTarget])
    }

    @Test("Heart rate never warns, nor power in a heart-rate hold segment")
    func sr_042b55ef_ak_pw2c_heartRateAndHoldDoNotWarn() {
        let trackers: [TargetCorridor.Metric: CorridorTracker] = [
            .power: Self.powerIn,
            .heartRate: Self.corridor(.heartRate, 140, 150, value: 120),
            .cadence: Self.corridor(.cadence, 85, 95, value: 90)
        ]
        let watched = RideCueSchedule.watchedCorridors(trackers)
        #expect(watched.map(\.metric) == [.power, .cadence])
        let segments = [Self.segment(600, watts: 200)]
        var schedule = RideCueSchedule()
        #expect(Self.ride(segments, 0...30, schedule: &schedule) { _ in watched }.isEmpty)

        var holding = trackers
        holding[.power] = Self.powerBelow
        let held = RideCueSchedule.watchedCorridors(holding, holdsHeartRate: true)
        #expect(held.map(\.metric) == [.cadence])
        var hold = RideCueSchedule()
        #expect(Self.ride(segments, 0...30, schedule: &hold) { _ in held }.isEmpty)
    }

    @Test("A warning due with another cue waits for the next free second")
    func sr_042b55ef_ak_cd8b_warningWaitsForAFreeSecond() {
        // Outside from 49 s: due at 59, which is the tick at 1 s left; 60 starts the next segment.
        var schedule = RideCueSchedule()
        let segments = [Self.segment(60, watts: 200), Self.segment(600, watts: 200)]
        let cues = Self.ride(segments, 40...70, schedule: &schedule) { $0 >= 49 ? [Self.powerBelow] : [Self.powerIn] }
        #expect(cues == [
            57: .countdown(secondsLeft: 3), 58: .countdown(secondsLeft: 2), 59: .countdown(secondsLeft: 1),
            60: .intervalChange(.same), 61: .offTarget
        ])
    }

    @Test("Any watched corridor outside its target puts the ride outside")
    func sr_042b55ef_ak_vp44_anyCorridorOutsideCounts() {
        typealias Status = RideCueSchedule.TargetStatus
        #expect(Status([.inTarget, .above]) == .outside)
        #expect(Status([.below, .noSignal]) == .outside)
        #expect(Status([.inTarget, .noTarget]) == .inTarget)
        #expect(Status([.noSignal, .noTarget]) == .unknown)
        #expect(Status([]) == .unknown)
    }
}

/// Issue #958: the touch cue after a set's log.
@Suite("SetLogCue")
struct SetLogCueTests {

    @Test("A saved set with more to come")
    func sr_a89baae7_ak_tsv0_savedSet() {
        #expect(SetLogCue.after(completing: true, isCompleted: true, exerciseResolved: false, finishesSession: false)
            == .setSaved)
    }

    @Test("The exercise's last open set")
    func sr_a89baae7_ak_xph3_exerciseDone() {
        #expect(SetLogCue.after(completing: true, isCompleted: true, exerciseResolved: true, finishesSession: false)
            == .exerciseDone)
    }

    @Test("The set that finishes the session gets no set cue")
    func sr_a89baae7_ak_wfgj_sessionFinishSpeaks() {
        #expect(SetLogCue.after(completing: true, isCompleted: true, exerciseResolved: true, finishesSession: true)
            == nil)
    }

    @Test("Reopening, or a log that waits for a question, gets none")
    func sr_a89baae7_ak_q5q3_reopenOrWaitingLog() {
        #expect(SetLogCue.after(completing: false, isCompleted: false, exerciseResolved: false, finishesSession: false)
            == nil)
        #expect(SetLogCue.after(completing: true, isCompleted: false, exerciseResolved: false, finishesSession: false)
            == nil)
    }
}
