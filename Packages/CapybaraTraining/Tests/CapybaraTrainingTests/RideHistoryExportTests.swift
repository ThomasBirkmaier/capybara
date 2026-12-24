import Foundation
import Testing
@testable import CapybaraTraining

/// Issue #856: what the export says about a ridden session for the MCP server's `ride_history`
/// (origin, comparison code, work values), the targets it reads back, the series of work
/// intervals, and the trend over plain figures.
@Suite("Ride history in the export")
@MainActor
struct RideHistoryExportTests {
    private static let start = Date(timeIntervalSince1970: 1_790_000_000)

    private static func value(_ value: Double, _ source: RideSensorSource) -> RideLiveReadings.Value {
        RideLiveReadings.Value(value: value, source: source)
    }

    /// Warm-up, two 2-minute intervals at 250 W with a minute between, cool-down.
    private static let overUnders: [RideSegment] = [
        RideSegment(name: "Warm-up", seconds: 120, mode: .free, power: .init(100, 120)),
        RideSegment(name: "Work", seconds: 120, mode: .erg, power: .init(240, 260), ergWatts: 250),
        RideSegment(name: "Easy", seconds: 60, mode: .free, power: .init(100, 120)),
        RideSegment(name: "Work", seconds: 120, mode: .erg, power: .init(240, 260), ergWatts: 250),
        RideSegment(name: "Cool-down", seconds: 120, mode: .free, power: .init(100, 120))
    ]

    /// A ridden day of `overUnders`, recorded unless `recorded` is false.
    private static func riddenDay(recorded: Bool = true) -> TrainingDay {
        let day = TrainingDay()
        day.sessionType = .cycling
        day.rideName = "Over-unders"
        day.rideSegments = overUnders
        var samples = RideSamples()
        // Easy at 110 W and 120–125 bpm, the intervals at 250 W and 150, then 155 bpm, 90 rpm.
        for second in 0..<540 {
            let working = (120..<240).contains(second) || (300..<420).contains(second)
            let heartRate: Double = working ? (second < 300 ? 150 : 155) : (second < 420 ? 120 : 125)
            samples.record(
                second: second, power: value(working ? 250 : 110, .trainer),
                cadence: value(working ? 90 : 85, .trainer), heartRate: value(heartRate, .strap)
            )
        }
        if recorded { day.rideSamples = samples }
        day.rideResult = RideResult(
            source: recorded ? .trainer : .manual, startedAt: start, finishedAt: start.addingTimeInterval(540),
            durationSeconds: 540, avgPower: 180,
            segments: overUnders.indices.map {
                RideResult.Segment(index: $0, seconds: overUnders[$0].seconds, skipped: false)
            }
        )
        day.status = .completed
        return day
    }

    private static func roundTripped(_ session: InterchangeCyclingSession?) throws -> InterchangeCyclingSession {
        let data = try JSONEncoder().encode(try #require(session))
        return try JSONDecoder().decode(InterchangeCyclingSession.self, from: data)
    }

    // MARK: - Export

    @Test("A ridden day carries its origin, the code of its comparison key and its work values")
    func sr_f97247fe_ak_k7mf_exportsRideUnitAndWork() throws {
        let day = Self.riddenDay()
        let exported = try Self.roundTripped(InterchangeRidePlan.plan(of: day))
        #expect(exported.origin == nil)
        let key = try #require(RideHistory.key(of: day))
        #expect(key == "plan:over-unders|120,120,60,120,120")
        #expect(exported.unitKey == RideHistory.unitCode(ofKey: key))
        #expect(exported.unitKey?.count == 16)
        #expect(exported.unitKey?.allSatisfy(\.isHexDigit) == true)
        // Work seconds: the two intervals. 250 W at 150 and 155 bpm: 60,000 / 36,600 W per beat.
        let work = try #require(exported.result?.work)
        #expect(work.power == 250)
        #expect(work.heartRate == 152.5)
        #expect(work.cadence == 90)
        #expect(work.wattsPerBeat == 1.639)
        // 150 → 120 and 155 → 125 bpm a minute after each interval.
        #expect(work.heartRateRecovery == 30)
        #expect(work.cadenceFades == nil)
        let summary = try #require(RideAnalysis.summarize(day, profile: nil))
        #expect(summary.workPower == work.power)
        #expect(summary.efficiency.map { ($0 * 1000).rounded() / 1000 } == work.wattsPerBeat)

        let library = Self.riddenDay()
        library.rideOrigin = .library
        #expect(InterchangeRidePlan.plan(of: library)?.origin == .library)
        #expect(InterchangeRidePlan.plan(of: library)?.unitKey == exported.unitKey)

        let free = Self.riddenDay()
        free.rideOrigin = .free
        let freeRide = try #require(InterchangeRidePlan.plan(of: free))
        #expect(freeRide.origin == .free)
        #expect(freeRide.unitKey == nil)

        let manual = try #require(InterchangeRidePlan.plan(of: Self.riddenDay(recorded: false)))
        #expect(manual.result?.work == nil)
        #expect(manual.unitKey == exported.unitKey)

        // A planned day carries neither: its key would follow its template.
        let planned = Self.riddenDay()
        planned.status = .planned
        let plan = try #require(InterchangeRidePlan.plan(of: planned))
        #expect(plan.unitKey == nil)
        #expect(plan.origin == nil)
    }

    @Test("Origin, comparison code and work values in a plan change nothing on import")
    func sr_f97247fe_ak_m8mg_importIgnoresExportOnlyFields() throws {
        let json = #"""
        {"name":"Over-unders","segments":[{"name":"Work","seconds":600,"mode":"erg","power":[240,260]}],
         "origin":"library","unitKey":"unit-of-the-ride",
         "result":{"startedAt":0,"finishedAt":600,"durationSeconds":600,"source":"trainer","segments":[],
          "work":{"power":250,"heartRate":150,"wattsPerBeat":1.667,"cadenceFades":true}}}
        """#
        let session = try JSONDecoder().decode(InterchangeCyclingSession.self, from: Data(json.utf8))
        #expect(session.origin == .library)
        #expect(session.unitKey == "unit-of-the-ride")
        #expect(session.result?.work?.wattsPerBeat == 1.667)
        var plain = session
        plain.origin = nil
        plain.unitKey = nil
        plain.result = nil
        #expect(InterchangeRidePlan.validate(session) == InterchangeRidePlan.validate(plain))
        let imported = TrainingDay()
        InterchangeRidePlan.apply(session, to: imported)
        let reference = TrainingDay()
        InterchangeRidePlan.apply(plain, to: reference)
        #expect(imported.rideOrigin == nil)
        #expect(imported.rideResult == nil)
        #expect(imported.rideName == reference.rideName)
        #expect(imported.rideSegments == reference.rideSegments)
        #expect(imported.rideTemplateId == reference.rideTemplateId)

        // An origin this version doesn't know reads as none.
        let unknown = try JSONDecoder().decode(
            InterchangeCyclingSession.self, from: Data(#"{"name":"Ride","origin":"rocket"}"#.utf8)
        )
        #expect(unknown.origin == nil)
    }

    // MARK: - Ridden targets

    @Test("The exported ride reads back the targets the app rode against, with form and brake")
    func sr_db1c2de4_ak_jktf_riddenTargets() throws {
        // Written in watts: the day's form applies, then a form change from the second interval
        // on and a brake step in the first.
        let watts = Self.riddenDay(recorded: false)
        watts.rideScaling = AppliedRideScaling(profile: nil, scaling: DailyScaling(overallPercent: -4))
        watts.rideFormChanges = [
            RideFormChange(segment: 3, second: 360, percent: 5),
            RideFormChange(segment: 1, second: 200, percent: 0, watts: -10)
        ]
        let exported = try Self.roundTripped(InterchangeRidePlan.plan(of: watts))
        #expect(exported.riddenSegments == watts.effectiveRideSegments)
        let digest = try #require(InterchangeRideDigest(exported))
        // 250 W × 0.96 = 240 W, minus the brake's 10 W; 240 W × 1.05 = 252 → 250 W.
        #expect(digest.intervals.map(\.targetWatts) == [230, 250])
        let ridden = watts.effectiveRideSegments
        #expect(digest.intervals.map(\.targetWatts) == [1, 3].map { RiddenSegments.targetWatts(ridden[$0]) })
        #expect(digest.brakeWatts == -10)

        // A template ride was resolved with the form at its start: the form isn't applied again.
        let template = Self.riddenDay(recorded: false)
        template.rideTemplateId = "custom-over-unders"
        template.rideScaling = AppliedRideScaling(profile: nil, scaling: DailyScaling(overallPercent: 5))
        let resolved = try Self.roundTripped(InterchangeRidePlan.plan(of: template))
        #expect(resolved.result?.scaling?.overallPercent == 5)
        #expect(resolved.riddenSegments == template.effectiveRideSegments)
        #expect(resolved.riddenSegments == Self.overUnders)
        #expect(InterchangeRideDigest(resolved)?.intervals.map(\.targetWatts) == [250, 250])
        #expect(InterchangeRideDigest(resolved)?.brakeWatts == 0)
    }

    // MARK: - Series

    /// Warm-up, three sets of ten 30/15 with 3 minutes between, cool-down, ridden as planned
    /// except the fifth interval of the second set, left out.
    private static func thirtyFifteen() -> InterchangeCyclingSession {
        typealias Segment = InterchangeCyclingSession.Segment
        let warm = Segment(name: "Warm-up", seconds: 600, mode: .free, power: [120, 160])
        let work = Segment(name: "30", seconds: 30, mode: .erg, power: [320, 340], ergWatts: 330)
        let easy = Segment(name: "15", seconds: 15, mode: .free, power: [100, 120])
        let rest = Segment(name: "Rest", seconds: 180, mode: .free, power: [100, 120])
        var segments = [warm]
        for set in 0..<3 {
            for rep in 0..<10 {
                segments.append(work)
                if rep < 9 { segments.append(easy) }
            }
            if set < 2 { segments.append(rest) }
        }
        segments.append(Segment(name: "Cool-down", seconds: 600, mode: .free, power: [100, 140]))
        var session = InterchangeCyclingSession(name: "30/15", segments: segments)
        var workSeen = 0
        let results = segments.enumerated().map { index, segment -> InterchangeCyclingSession.SegmentResult in
            let isWork = segment.seconds == 30
            if isWork { workSeen += 1 }
            let leftOut = isWork && workSeen == 15
            return InterchangeCyclingSession.SegmentResult(
                index: index, actualSeconds: leftOut ? 0 : segment.seconds, skipped: leftOut,
                modeUsed: isWork ? .erg : .free, avgPower: isWork ? Double(320 + workSeen % 3 * 5) : 110,
                avgCadence: isWork ? 100 : 85, avgHeartRate: isWork ? Double(150 + workSeen) : 140,
                timeInTarget: InterchangeCyclingSession.TimeInTarget(power: isWork ? 0.9 : 1)
            )
        }
        session.result = InterchangeCyclingSession.Result(
            startedAt: start, finishedAt: start.addingTimeInterval(3_000), durationSeconds: 3_000, source: .trainer,
            segments: results
        )
        return session
    }

    @Test("Equal work intervals one after the other with equal recoveries form one series")
    func sr_db1c2de4_ak_rfb0_collapsesSeries() throws {
        let digest = try #require(InterchangeRideDigest(Self.thirtyFifteen()))
        #expect(digest.series.count == 3)
        #expect(digest.series.map(\.planned) == [10, 10, 10])
        #expect(digest.series.map(\.done) == [10, 9, 10])
        #expect(digest.series.map(\.plannedSeconds) == [30, 30, 30])
        #expect(digest.series.allSatisfy { $0.targetWatts == 330...330 })
        let first = digest.series[0]
        #expect(first.minPower == 320)
        #expect(first.maxPower == 330)
        #expect(first.firstHeartRate == 151)
        #expect(first.lastHeartRate == 160)
        #expect(first.restPower == 110)
        #expect(first.restHeartRate == 140)
        #expect(first.modes == [.erg])
        #expect(abs((first.inTarget ?? 0) - 0.9) < 1e-9)
        // Warm-up, cool-down and the rests between sets belong to no series.
        #expect(digest.intervals.count == 30)
        #expect(digest.intervals.allSatisfy { $0.plannedSeconds == 30 })
        // The app counts the ridden intervals only.
        #expect(digest.intervalCount == 29)
        // Each ridden interval holds 90 %, in target since #1059.
        #expect(digest.intervalsInTarget == 29)
        #expect(digest.skippedSegments == 1)
    }

    // MARK: - Trend over plain figures

    @Test("The trend over plain figures gives the same verdict and sentence as over the history's points")
    func sr_88a8e2ca_ak_bpmj_figuresJudgeLikePoints() {
        let start = Date(timeIntervalSince1970: 0)
        func point(_ efficiency: Double?, power: Double, decoupling: Double) -> RideTrend.Point {
            var summary = RideAnalysis.summarize(
                result: RideResult(source: .manual, startedAt: start, finishedAt: start, durationSeconds: 600),
                planned: [], samples: nil, profile: nil
            )
            summary.efficiency = efficiency
            summary.workPower = power
            summary.workHeartRate = efficiency.map { power / $0 }
            summary.decouplingPercent = decoupling
            return RideTrend.Point(
                dayID: UUID(), date: start, formPercent: 0, thresholdWatts: nil, summary: summary, rpe: nil
            )
        }
        let rides = [
            point(1.60, power: 240, decoupling: 6), point(1.62, power: 245, decoupling: 5),
            point(nil, power: 250, decoupling: 4), point(1.66, power: 250, decoupling: 4),
            point(1.70, power: 255, decoupling: 2.5), point(1.72, power: 260, decoupling: 2)
        ]
        for count in 1...rides.count {
            let points = Array(rides.prefix(count))
            let figures = points.map(\.figures)
            #expect(RideTrend.efficiencyChange(of: figures) == RideTrend.efficiencyChange(points), "\(count)")
            #expect(RideTrend.headline(of: figures) == RideTrend.headline(points), "\(count)")
        }
        // Two rides: 1.60 → 1.62 is 1.25 %, below 6 %. Five rated: (1.70 + 1.72) / 2 against 1.61, 6.2 %.
        #expect(RideTrend.efficiencyThreshold(of: rides.prefix(2).map(\.figures)) == 0.06)
        #expect(RideTrend.efficiencyChange(of: rides.prefix(2).map(\.figures))?.verdict == .same)
        #expect(RideTrend.efficiencyThreshold(of: rides.map(\.figures)) == 0.04)
        // The heart rate stayed: 150.6 bpm in the first two and in the last two.
        #expect(
            RideTrend.headline(of: rides.map(\.figures))
                == .fitter(powerDelta: 15, heartRateDelta: 0, decouplingHalved: true)
        )
    }
}
