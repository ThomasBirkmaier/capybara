import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #1144: the hard segments of a planned ride, the − / + that moves the running and every
/// coming one, and what the day, the time in target, the analysis and the export make of it.
@Suite("RideEfforts")
@MainActor
struct RideEffortsTests {

    nonisolated private static let profile = PowerProfile(
        sprintWatts: 900, anaerobicWatts: 450, mapWatts: 320, thresholdWatts: 250, maxHeartRate: 190,
        thresholdHeartRate: 160
    )
    nonisolated private static let start = Date(timeIntervalSince1970: 1_790_000_000)

    nonisolated private static func erg(_ seconds: Int, _ watts: Int, name: String = "Interval") -> RideSegment {
        RideSegment(name: name, seconds: seconds, mode: .erg, power: .init(Double(watts), Double(watts)))
    }

    nonisolated private static func sprint(_ seconds: Int, _ watts: Int) -> RideSegment {
        RideSegment(name: "Sprint", seconds: seconds, mode: .free, power: .init(Double(watts), Double(watts)))
    }

    /// Warm-up, three intervals at 260 W with recoveries at 120 W between them, cool-down.
    nonisolated private static let intervals = [
        erg(600, 140, name: "Warm-up"), erg(240, 260), erg(120, 120, name: "Recovery"), erg(240, 260),
        erg(120, 120, name: "Recovery"), erg(240, 260), erg(300, 110, name: "Cool-down")
    ]

    private static func startedRide(_ segments: [RideSegment], _ context: ModelContext) -> TrainingDay {
        let ride = TrainingDay()
        context.insert(ride)
        ride.sessionType = .cycling
        ride.rideSegments = segments
        RideDayActions.stampStart(ride, at: start, profile: profile, context: context)
        return ride
    }

    private static func indices(_ segments: [RideSegment], ftp: Int? = 250) -> [Int] {
        RideEfforts.indices(of: segments, thresholdWatts: ftp)
    }

    // MARK: - Which segments

    @Test("The efforts of every library ride", arguments: [
        ("endurance-60", [1]),
        ("sweetspot-3x12", [1, 3, 5]),
        ("subthreshold-2x20", [1, 3]),
        ("threshold-3x8", [1, 3, 5]),
        ("vo2max-5x3", [1, 3, 5, 7, 9]),
        ("vo2max-2x8-30-15", [1, 3, 5, 7, 9, 11, 13, 15, 18, 20, 22, 24, 26, 28, 30, 32]),
        ("sprint-8x10", [1, 3, 5, 7, 9, 11, 13, 15])
    ])
    func sr_7fb14f_ak_f54n_library(id: String, expected: [Int]) throws {
        let template = try #require(RideLibrary.template(id: id))
        #expect(Self.indices(template.resolve(profile: Self.profile).segments) == expected)
    }

    @Test("Steps and over-unders count in full, warm-up, recoveries and cool-down never")
    func sr_7fb14f_ak_f54n_shapes() {
        #expect(Self.indices(Self.intervals) == [1, 3, 5])
        let steps = [Self.erg(600, 140), Self.erg(180, 300), Self.erg(120, 120), Self.erg(180, 260), Self.erg(120, 120), Self.erg(180, 220)]
        #expect(Self.indices(steps) == [1, 3, 5])
        let overUnder = [Self.erg(600, 140), Self.erg(60, 270), Self.erg(120, 230), Self.erg(60, 270), Self.erg(120, 230), Self.erg(600, 120)]
        #expect(Self.indices(overUnder) == [1, 2, 3, 4])
        // One steady segment is its own effort, and a segment without a length is none.
        #expect(Self.indices([Self.erg(3_600, 170)]) == [0])
        #expect(Self.indices([Self.erg(600, 140), Self.erg(0, 260), Self.erg(240, 260)]) == [2])
    }

    @Test("Sprints in an endurance ride are left out, in a sprint ride they are the efforts")
    func sr_7fb14f_ak_wby0_sprints() {
        let endurance = [
            Self.erg(600, 130), Self.erg(1_200, 175), Self.sprint(10, 800), Self.erg(1_200, 175),
            Self.sprint(20, 700), Self.erg(1_200, 175), Self.erg(300, 120)
        ]
        #expect(Self.indices(endurance) == [1, 3, 5])
        // 149 W are less than 60 % of 250 W, so only the sprints are hard.
        let easy = [Self.erg(600, 130), Self.sprint(10, 800), Self.erg(290, 149), Self.sprint(10, 800), Self.erg(300, 120)]
        #expect(Self.indices(easy) == [1, 3])
        #expect(Self.indices(endurance, ftp: nil) == [2, 4])
    }

    // MARK: - The control

    @Test("No control in a test, without watts, in a heart-rate hold and after the last effort")
    func sr_7fb14f_ak_jwsc_nothingToMove() throws {
        let day = TrainingDay()
        day.sessionType = .cycling
        day.rideTemplateId = "test-20min"
        let test = try #require(RideLibrary.template(id: "test-20min")).resolve(profile: Self.profile).segments
        #expect(day.rideEfforts(in: test, profile: Self.profile).isEmpty)

        let untargeted = [RideSegment(name: "Ride", seconds: 600, mode: .free)]
        #expect(Self.indices(untargeted).isEmpty)
        #expect(RideEfforts.control(planned: untargeted, efforts: [], changes: [], at: 0) == nil)

        var hold = Self.erg(2_400, 150)
        hold.heartRate = .init(124, 132)
        hold.heartRateHold = true
        let mixed = [hold, Self.erg(240, 260), Self.erg(300, 110)]
        #expect(Self.indices(mixed) == [1])
        #expect(RideEfforts.control(planned: mixed, efforts: [1], changes: [], at: 0) == nil)
        #expect(RideEfforts.control(planned: mixed, efforts: [1], changes: [], at: 1) != nil)
        #expect(RideEfforts.control(planned: mixed, efforts: [1], changes: [], at: 2) == nil)
        #expect(RideEfforts.control(planned: mixed, efforts: [1], changes: [], at: 3) == nil)
    }

    @Test("A tap moves the running and every later effort by 5 % of its plan, nothing else")
    func sr_7fb14f_ak_x7gw_runningAndLater() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let ride = Self.startedRide(Self.intervals, context)
        #expect(ride.rideEfforts(in: ride.rideSegmentsAsPlanned, profile: Self.profile) == [1, 3, 5])

        // In the recovery after the first interval.
        let before = try #require(RideEfforts.control(
            planned: ride.rideSegmentsAsPlanned, efforts: [1, 3, 5], changes: ride.rideFormChanges, at: 2
        ))
        #expect(before == .init(effort: 3, affected: [3, 5], percent: 0, plannedWatts: 260, targetWatts: 260))
        RideDayActions.moveEfforts(
            before.affected, to: try #require(before.percent(raised: false)), at: (segment: 2, second: 900),
            on: ride, context: context
        )
        // 95 % of 260 W are 247 W, rounded to 245 W.
        #expect(ride.effectiveRideSegments.map(\.ergTarget) == [140, 260, 120, 245, 120, 245, 110])
        #expect(ride.rideSegmentsAsPlanned == Self.intervals)

        // Inside the second interval another tap: 10 % off the plan, not 5 % off the 245 W.
        let running = try #require(RideEfforts.control(
            planned: ride.rideSegmentsAsPlanned, efforts: [1, 3, 5], changes: ride.rideFormChanges, at: 3
        ))
        #expect(running == .init(effort: 3, affected: [3, 5], percent: -5, plannedWatts: 260, targetWatts: 245))
        RideDayActions.moveEfforts([3, 5], to: -10, at: (segment: 3, second: 1_000), on: ride, context: context)
        #expect(ride.effectiveRideSegments.map(\.ergTarget) == [140, 260, 120, 235, 120, 235, 110])

        // A good last interval: above the plan, and the one before it stays as ridden.
        RideDayActions.moveEfforts([5], to: 5, at: (segment: 5, second: 1_400), on: ride, context: context)
        #expect(ride.effectiveRideSegments.map(\.ergTarget) == [140, 260, 120, 235, 120, 275, 110])
    }

    @Test("Efforts of different targets each move from their own plan")
    func sr_7fb14f_ak_x7gw_ownPlan() {
        let segments = [Self.erg(180, 300), Self.erg(120, 120), Self.erg(180, 260), Self.erg(120, 120), Self.erg(180, 220)]
        let change = RideFormChange(segment: 0, second: 10, percent: 0, effortPercent: -10, effortSegments: [0, 2, 4])
        #expect(RideFormChange.apply([change], to: segments).map(\.ergTarget) == [270, 120, 235, 120, 200])
        // Together with a form change the percentages multiply and are rounded once.
        let form = RideFormChange(segment: 0, second: 5, percent: -5)
        #expect(RideFormChange.apply([form, change], to: segments)[0].ergTarget == PowerProfile.roundedToFive(300 * 0.95 * 0.9))
    }

    @Test("The range ends at 30 % below and 15 % above the plan")
    func sr_7fb14f_ak_q880_limits() throws {
        func control(_ percent: Int) -> RideEfforts.Control {
            .init(effort: 1, affected: [1], percent: percent, plannedWatts: 260, targetWatts: 260)
        }
        #expect(control(-25).percent(raised: false) == -30)
        #expect(control(-30).percent(raised: false) == nil)
        #expect(control(-30).percent(raised: true) == -25)
        #expect(control(10).percent(raised: true) == 15)
        #expect(control(15).percent(raised: true) == nil)

        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let ride = Self.startedRide(Self.intervals, context)
        RideDayActions.moveEfforts([1, 3, 5], to: 20, at: (segment: 1, second: 700), on: ride, context: context)
        RideDayActions.moveEfforts([1, 3, 5], to: -35, at: (segment: 1, second: 700), on: ride, context: context)
        #expect(ride.rideFormChanges.isEmpty)
    }

    // MARK: - What is stored

    @Test("Taps close together are one change, and going back leaves none")
    func sr_7fb14f_ak_srtw_joined() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let ride = Self.startedRide(Self.intervals, context)
        func tap(_ percent: Int, segment: Int = 1, second: Int, efforts: [Int] = [1, 3, 5]) {
            RideDayActions.moveEfforts(efforts, to: percent, at: (segment: segment, second: second), on: ride, context: context)
        }
        tap(-5, second: 700)
        tap(-10, second: 710)
        let first = RideFormChange(segment: 1, second: 710, percent: 0, effortPercent: -10, effortSegments: [1, 3, 5])
        #expect(ride.rideFormChanges == [first])
        // 11 seconds later it is a change of its own.
        tap(-15, second: 721)
        #expect(ride.rideFormChanges.map(\.effortPercent) == [-10, -15])
        // Back to where it was within 10 seconds: only the first change is left.
        tap(-10, second: 725)
        #expect(ride.rideFormChanges == [first])
        // A tap in another segment is never joined, and back to the plan is a change too.
        tap(-5, segment: 2, second: 845, efforts: [3, 5])
        tap(0, segment: 3, second: 846, efforts: [3, 5])
        #expect(ride.rideFormChanges.map(\.effortPercent) == [-10, -5, 0])
        #expect(ride.effectiveRideSegments.map(\.ergTarget) == [140, 235, 120, 260, 120, 260, 110])
    }

    @Test("The day keeps the change until a fresh start, and the export carries it")
    func sr_7fb14f_ak_xbsw_storedAndExported() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let ride = Self.startedRide(Self.intervals, context)
        RideDayActions.moveEfforts([3, 5], to: -10, at: (segment: 2, second: 900), on: ride, context: context)
        #expect(ride.hasEffortChange)
        let fetched = try #require(try ModelContext(container).fetch(FetchDescriptor<TrainingDay>()).first)
        #expect(fetched.rideFormChanges == ride.rideFormChanges)

        let targets = ride.effectiveRideSegments
        ride.rideResult = Self.result(of: Self.intervals)
        ride.status = .completed
        let exported = try #require(InterchangeRidePlan.plan(of: ride))
        #expect(exported.result?.formChanges == [
            .init(segmentIndex: 2, atSecond: 900, percent: 0, effortPercent: -10, effortSegments: [3, 5])
        ])
        let read = try JSONDecoder().decode(InterchangeCyclingSession.self, from: JSONEncoder().encode(exported))
        #expect(read.riddenSegments == targets)
        #expect(read.segmentsBeforeEfforts == Self.intervals)
        // A trained day takes no change any more.
        RideDayActions.moveEfforts([5], to: 5, at: (segment: 5, second: 1_400), on: ride, context: context)
        #expect(ride.rideFormChanges.count == 1)

        let other = Self.startedRide(Self.intervals, context)
        RideDayActions.moveEfforts([1, 3, 5], to: 5, at: (segment: 0, second: 60), on: other, context: context)
        RideDayActions.discardStart(other, context: context)
        #expect(!other.hasEffortChange)
    }

    @Test("A change from before this version reads as it was")
    func sr_7fb14f_ak_xbsw_olderData() throws {
        let old = Data(#"[{"segment":1,"second":600,"percent":-5},{"segment":0,"second":90,"percent":0,"watts":-5}]"#.utf8)
        let changes = try JSONDecoder().decode([RideFormChange].self, from: old)
        #expect(changes == [
            RideFormChange(segment: 1, second: 600, percent: -5), RideFormChange(segment: 0, second: 90, percent: 0, watts: -5)
        ])
        #expect(changes.filter(\.isEffortChange).isEmpty)
        #expect(RideFormChange.apply(changes, to: [Self.erg(600, 140), Self.erg(600, 200)]).map(\.ergTarget) == [135, 190])
    }

    // MARK: - What is made of it

    @Test("Each second counts against the target in force, the first 5 after a tap not at all")
    func sr_7fb14f_ak_qfqj_timeInTarget() throws {
        let container = try TestSchema.makeContainer()
        let ride = Self.startedRide([Self.erg(120, 250)], container.mainContext)
        RideDayActions.moveEfforts([0], to: -10, at: (segment: 0, second: 60), on: ride, context: container.mainContext)
        #expect(ride.rideEffortShifts == [.init(segment: 0, second: 60, watts: -25)])
        // The trainer needs 3 seconds to follow from 250 to 225 W.
        var samples = RideSamples()
        for second in 0..<120 {
            samples.record(
                second: second, power: .init(value: second < 63 ? 250 : 225, source: .trainer), cadence: nil, heartRate: nil
            )
        }
        func share(_ shifts: [RideMetrics.EffortShift]) throws -> Double {
            try #require(RideMetrics.segments(
                samples, spans: [.init(index: 0, start: 0, end: 120)], planned: ride.effectiveRideSegments,
                effortShifts: shifts
            ).first?.timeInTarget?.power)
        }
        #expect(try share(ride.rideEffortShifts) == 1)
        #expect(try share([]) < 0.75)
    }

    @Test("Two taps in one segment add up, and one during a recovery shifts nothing")
    func sr_7fb14f_ak_qfqj_shifts() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let ride = Self.startedRide(Self.intervals, context)
        RideDayActions.moveEfforts([1, 3, 5], to: -5, at: (segment: 1, second: 650), on: ride, context: context)
        RideDayActions.moveEfforts([1, 3, 5], to: -10, at: (segment: 1, second: 700), on: ride, context: context)
        RideDayActions.moveEfforts([3, 5], to: -15, at: (segment: 2, second: 850), on: ride, context: context)
        #expect(ride.rideEffortShifts == [
            .init(segment: 1, second: 650, watts: -15), .init(segment: 1, second: 700, watts: -10)
        ])
        let shifts = RideMetrics.targetShifts(
            brakeSteps: [], effortShifts: ride.rideEffortShifts, segment: 1, seconds: 649..<701
        )
        #expect(shifts?.first == 25)
        #expect(shifts?[1] == 10)
        #expect(shifts?.last == 0)
    }

    @Test("Efforts turned down by 30 % stay the ride's work intervals")
    func sr_7fb14f_ak_px9q_workIntervals() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let ride = Self.startedRide(Self.intervals, context)
        RideDayActions.moveEfforts([3, 5], to: -30, at: (segment: 3, second: 970), on: ride, context: context)
        // Against the ridden targets only the first interval would be left.
        #expect(RideAnalysis.intervalIndices(ride.effectiveRideSegments) == [1])
        ride.rideResult = Self.result(of: Self.intervals)
        ride.status = .completed
        let summary = try #require(RideAnalysis.summarize(ride, profile: Self.profile))
        #expect(summary.intervals.map(\.index) == [1, 3, 5])

        let digest = try #require(InterchangeRidePlan.plan(of: ride).flatMap { InterchangeRideDigest($0) })
        #expect(digest.intervals.map(\.targetWatts) == [260, 183, 180])
        #expect(digest.effortSteps == [
            .init(second: 970, percent: -30, interval: 2, duringEffort: true, plannedWatts: 260, targetWatts: 180)
        ])

        // The page draws the second interval's target in two parts, before and after the tap.
        #expect(summary.blocks.count == 7)
        let parts = summary.targetBlocks.filter { $0.index == 3 }
        #expect(parts.map(\.start) == [960, 970])
        #expect(parts.map(\.end) == [970, 1_200])
        #expect(parts.map { $0.power?.midpoint } == [260, 180])
    }

    @Test("Moves are told apart when an effort ran under them, and counted from the plan without the brake")
    func sr_7fb14f_ak_px9q_steps() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        func steps(_ segments: [RideSegment], _ changes: [RideFormChange]) throws -> [InterchangeRideDigest.EffortStep] {
            let ride = Self.startedRide(segments, context)
            ride.rideFormChanges = changes
            ride.rideResult = Self.result(of: segments)
            ride.status = .completed
            return try #require(InterchangeRidePlan.plan(of: ride).flatMap { InterchangeRideDigest($0) }).effortSteps
        }
        func move(_ percent: Int, segment: Int, second: Int, _ efforts: [Int]) -> RideFormChange {
            RideFormChange(segment: segment, second: second, percent: 0, effortPercent: percent, effortSegments: efforts)
        }
        // Down and back to the plan within one steady segment, whose brake had cut 20 W: both count.
        let steady = try steps([Self.erg(2_700, 170)], [
            RideFormChange(segment: 0, second: 500, percent: 0, watts: -20),
            move(-10, segment: 0, second: 600, [0]), move(0, segment: 0, second: 2_400, [0])
        ])
        #expect(steady == [
            .init(second: 600, percent: -10, interval: nil, duringEffort: true, plannedWatts: 170, targetWatts: 155),
            .init(second: 2_400, percent: 0, interval: nil, duringEffort: true, plannedWatts: 170, targetWatts: 170)
        ])
        // Replaced in the warm-up already, and taken back in the recovery: no effort ran under it.
        let corrected = try steps(Self.intervals, [
            move(-10, segment: 0, second: 60, [1, 3, 5]), move(-5, segment: 0, second: 300, [1, 3, 5]),
            move(-15, segment: 2, second: 850, [3, 5]), move(-5, segment: 2, second: 900, [3, 5])
        ])
        #expect(corrected == [
            .init(second: 300, percent: -5, interval: 1, duringEffort: false, plannedWatts: 260, targetWatts: 245)
        ])
    }

    @Test("A form hint taken during the ride never drops an effort")
    func sr_7fb14f_ak_f54n_afterFormHint() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let ride = Self.startedRide(
            [Self.erg(480, 300), Self.erg(480, 240), Self.erg(480, 215), Self.erg(300, 110)], context
        )
        RideDayActions.changeForm(by: -5, from: 1, at: 700, on: ride, context: context)
        // 205 W are 68 % of 300 W, the 215 W of the plan 72 %.
        #expect(ride.effectiveRideSegments.map(\.ergTarget) == [300, 230, 205, 105])
        #expect(ride.rideEfforts(in: ride.rideSegmentsAtStart, profile: Self.profile) == [0, 1, 2])
    }

    @Test("After a change by hand no form hint comes, and the brake keeps to the planned easy segments")
    func sr_7fb14f_ak_v0fx_hintAndBrake() throws {
        // 170 W is zone 2, 165 bpm far above it: without the change this is a hint to lower.
        let steady = Self.erg(1_200, 170)
        var samples = RideSamples()
        for second in 0..<400 {
            samples.record(
                second: second, power: .init(value: 170, source: .trainer), cadence: nil,
                heartRate: .init(value: 165, source: .strap)
            )
        }
        let position = RideFormAdvisor.Position(segment: steady, index: 0, mode: .erg, intoSegment: 400)
        func hint(movedByHand: Bool) -> RideFormAdvisor.Advice? {
            RideFormAdvisor.advice(
                at: position, second: 400, samples: samples, profile: Self.profile, memory: .init(), movedByHand: movedByHand
            )
        }
        #expect(hint(movedByHand: false)?.direction == .lower)
        #expect(hint(movedByHand: true) == nil)

        // 200 W are 80 % of the FTP, 180 W only 72 %: turned down it is still no easy segment.
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let ride = Self.startedRide([Self.erg(1_800, 200), Self.erg(1_800, 150)], context)
        RideDayActions.moveEfforts([0, 1], to: -10, at: (segment: 0, second: 60), on: ride, context: context)
        let lowered = ride.rideSegmentsBeforeBrake
        #expect(HeartRateBrake.applies(to: lowered[0], mode: .erg, profile: Self.profile, memory: .init()))
        func works(_ index: Int) -> Bool {
            RideDayActions.brakeWorks(in: index, mode: .erg, profile: Self.profile, on: ride, memory: .init())
        }
        #expect(!works(0))
        #expect(works(1))
        #expect(!works(2))
        let result = RideDayActions.checkBrake(
            at: .init(planned: lowered[0], index: 0, mode: .erg, intoSegment: 400, second: 400),
            reading: (samples, Self.profile), on: ride, memory: .init(), context: context
        )
        #expect(!result.changed)
    }

    @Test("An easy segment turned up keeps its brake, and the control shows the target the trainer holds")
    func sr_7fb14f_ak_v0fx_brakeStays() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        // 185 W are 74 % of the FTP, 195 W 78 %.
        let ride = Self.startedRide([Self.erg(2_700, 185)], context)
        RideDayActions.brake(by: -10, in: 0, at: 500, on: ride, context: context)
        RideDayActions.moveEfforts([0], to: 5, at: (segment: 0, second: 600), on: ride, context: context)
        #expect(RideDayActions.brakeWorks(in: 0, mode: .erg, profile: Self.profile, on: ride, memory: .init()))
        let control = try #require(RideEfforts.control(
            planned: ride.rideSegmentsAsPlanned, efforts: [0], changes: ride.rideFormChanges, at: 0
        ))
        #expect(control == .init(effort: 0, affected: [0], percent: 5, plannedWatts: 185, targetWatts: 185))
        #expect(ride.effectiveRideSegments[0].ergTarget == 185)

        // The heart rate long well below the limit: the brake gives its watts back.
        var samples = RideSamples()
        for second in 0..<1_000 {
            samples.record(
                second: second, power: .init(value: 185, source: .trainer), cadence: nil,
                heartRate: .init(value: 100, source: .strap)
            )
        }
        let result = RideDayActions.checkBrake(
            at: .init(planned: ride.rideSegmentsBeforeBrake[0], index: 0, mode: .erg, intoSegment: 1_000, second: 1_000),
            reading: (samples, Self.profile), on: ride, memory: .init(), context: context
        )
        #expect(result.changed)
        #expect(ride.effectiveRideSegments[0].ergTarget == 190)
    }

    // MARK: - The foot of the screen and the interval card

    @Test("Next is the following segment with a length, none in the last one")
    func sr_5c0dcc_ak_ryc9_next() {
        let segments = [Self.erg(600, 140), Self.erg(0, 999), Self.erg(240, 250), RideSegment(name: "Free", seconds: 180, mode: .free)]
        #expect(RideEfforts.nextSegment(segments, after: 0) == segments[2])
        #expect(RideEfforts.nextSegment(segments, after: 2) == segments[3])
        #expect(RideEfforts.nextSegment(segments, after: 3) == nil)
        #expect(RideEfforts.nextSegment(segments, after: 4) == nil)
    }

    @Test("The running or next effort is counted, nothing after the last one or with fewer than two")
    func sr_5c0dcc_ak_r20x_count() {
        let efforts = [1, 3, 5]
        #expect(RideEfforts.progress(efforts, at: 0) == .init(number: 1, count: 3, isNext: true))
        #expect(RideEfforts.progress(efforts, at: 3) == .init(number: 2, count: 3, isNext: false))
        #expect(RideEfforts.progress(efforts, at: 4) == .init(number: 3, count: 3, isNext: true))
        #expect(RideEfforts.progress(efforts, at: 6) == nil)
        #expect(RideEfforts.progress([1], at: 0) == nil)
    }

    @Test("The time left is the rest of the segment and every later one, with skips taken out")
    func sr_5c0dcc_ak_jxq6_timeLeft() {
        let planned = Self.intervals.map(\.seconds)
        func left(skips: [TimeInterval], at elapsed: TimeInterval) -> Int {
            RideEfforts.remainingSeconds(
                Self.intervals, position: RideTimeline.position(planned: planned, skips: skips, at: elapsed)
            )
        }
        #expect(left(skips: [], at: 0) == 1_860)
        #expect(left(skips: [], at: 700.4) == 1_160)
        // The warm-up skipped after a minute.
        #expect(left(skips: [60], at: 100) == 1_220)
        #expect(left(skips: [], at: 5_000) == 0)
    }

    /// A ride logged by its segments, each ridden to its end.
    private static func result(of segments: [RideSegment]) -> RideResult {
        let seconds = Double(segments.totalSeconds)
        return RideResult(
            source: .trainer, startedAt: start, finishedAt: start.addingTimeInterval(seconds), durationSeconds: seconds,
            segments: segments.enumerated().map { .init(index: $0.offset, seconds: $0.element.seconds, skipped: false) }
        )
    }
}
