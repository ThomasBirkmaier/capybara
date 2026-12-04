import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The overview after a ride (issue #473): intervals, efficiency, decoupling, recovery, zones,
/// the headline, the comparison with the last ride of the same unit, and "How hard was it?".
@Suite("RideAnalysis")
@MainActor
struct RideAnalysisTests {

    private static let profile = PowerProfile(thresholdWatts: 260, maxHeartRate: 190)

    /// Warm-up, 2 × 4 min at 250–270 W with 2 min between, cool-down: 1 020 s.
    private static let planned = [
        RideSegment(name: "Warm-up", seconds: 300, mode: .erg, power: .init(140, 160)),
        RideSegment(name: "Interval 1", seconds: 240, mode: .erg, power: .init(250, 270)),
        RideSegment(name: "Recovery", seconds: 120, mode: .erg, power: .init(120, 150)),
        RideSegment(name: "Interval 2", seconds: 240, mode: .erg, power: .init(250, 270)),
        RideSegment(name: "Cool-down", seconds: 120, mode: .free)
    ]

    private static func value(_ value: Double, _ source: RideSensorSource) -> RideLiveReadings.Value {
        RideLiveReadings.Value(value: value, source: source)
    }

    /// Power and heart rate per segment: 150/120, 260/150, 130/130, 260/160, 100/125.
    private static func recording(secondHeartRate: Double = 160) -> RideSamples {
        let plan: [(Int, Double, Double)] = [
            (300, 150, 120), (240, 260, 150), (120, 130, 130), (240, 260, secondHeartRate), (120, 100, 125)
        ]
        var samples = RideSamples()
        var second = 0
        for (seconds, power, heartRate) in plan {
            for _ in 0..<seconds {
                samples.record(
                    second: second, power: value(power, .trainer), cadence: value(90, .trainer),
                    heartRate: value(heartRate, .strap), erg: true
                )
                second += 1
            }
        }
        return samples
    }

    private static func result(_ samples: RideSamples) -> RideResult {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var result = RideResult(
            source: .manual, startedAt: start, finishedAt: start.addingTimeInterval(1_020),
            durationSeconds: 1_020,
            segments: planned.enumerated().map { RideResult.Segment(index: $0, seconds: $1.seconds, skipped: false) }
        )
        result.applyMeasurements(samples, spans: RideAnalysis.spans(result), planned: planned)
        return result
    }

    @Test("The work the recording measured lands in the result")
    func sr_710867a4_ak_pmhn_measuredWork() throws {
        let work = try #require(Self.result(Self.recording()).kilojoules)
        // 300 s at 150 W, 240 s at 260 W, 120 s at 130 W, 240 s at 260 W, 120 s at 100 W.
        #expect(abs(work - 197.4) < 0.5)
    }

    private static func summary(secondHeartRate: Double = 160) -> RideAnalysis.Summary {
        let samples = recording(secondHeartRate: secondHeartRate)
        return RideAnalysis.summarize(
            result: result(samples), planned: planned, samples: samples, profile: profile
        )
    }

    // MARK: - Structure

    @Test("Spans run back to back over the ridden segments; empty ones have none")
    func sr_710867a4_ak_pmhn_spans() {
        let start = Date(timeIntervalSince1970: 0)
        let result = RideResult(
            source: .manual, startedAt: start, finishedAt: start, durationSeconds: 90,
            segments: [
                .init(index: 0, seconds: 60, skipped: false),
                .init(index: 1, seconds: 0, skipped: true),
                .init(index: 2, seconds: 30, skipped: false)
            ]
        )
        let spans = RideAnalysis.spans(result)
        #expect(spans.map(\.index) == [0, 2])
        #expect(spans.map(\.start) == [0, 60])
        #expect(spans.map(\.end) == [60, 90])
    }

    @Test("Intervals are the segments near the hardest target; a steady ride has none")
    func sr_710867a4_ak_pmhn_intervalIndices() {
        #expect(RideAnalysis.intervalIndices(Self.planned) == [1, 3])
        let steady = [RideSegment(name: "Z2", seconds: 3_600, mode: .erg, power: .init(170, 190))]
        #expect(RideAnalysis.intervalIndices(steady).isEmpty)
        #expect(RideAnalysis.intervalIndices([RideSegment(name: "Free", seconds: 600, mode: .free)]).isEmpty)
    }

    // MARK: - Figures

    @Test("Intervals, efficiency and decoupling come from the work seconds")
    func sr_710867a4_ak_g1fj_workFigures() throws {
        let summary = Self.summary()
        #expect(summary.isRecorded)
        #expect(summary.hasIntervals)
        #expect(summary.intervals.map(\.name) == ["Interval 1", "Interval 2"])
        #expect(summary.intervals.map(\.avgPower) == [260, 260])
        #expect(summary.intervals.map(\.avgHeartRate) == [150, 160])
        #expect(summary.intervals.allSatisfy { $0.isInTarget })
        #expect(summary.intervalsInTarget == 2)
        #expect(summary.inTarget == 1)
        #expect(summary.workPower == 260)
        #expect(summary.workHeartRate == 155)
        let efficiency = try #require(summary.efficiency)
        #expect(abs(efficiency - 260.0 / 155) < 0.0001)
        // 260/150 against 260/160: the heart rate drifted up by 6.25 %.
        let decoupling = try #require(summary.decouplingPercent)
        #expect(abs(decoupling - 6.25) < 0.0001)
        #expect(Self.summary(secondHeartRate: 150).decouplingPercent == 0)
    }

    @Test("Heart-rate recovery is the drop a minute after each interval")
    func sr_710867a4_ak_g1fj_recovery() throws {
        // 150 → 130 after the first, 160 → 125 after the second.
        let recovery = try #require(Self.summary().heartRateRecovery)
        #expect(abs(recovery - 27.5) < 0.0001)
        #expect(RideAnalysis.heartRateRecovery(Array(repeating: 140, count: 100), intervalEnds: [80]) == nil)
    }

    @Test("Time in zones counts seconds per power and heart-rate zone")
    func sr_710867a4_ak_jw6g_zones() {
        let summary = Self.summary()
        // 150 W = Z2, 260 W = Z4, 130 and 100 W = Z1.
        #expect(summary.powerZoneSeconds == [240, 300, 0, 480, 0, 0])
        // 120, 130, 125 bpm = Z2; 150 = Z3; 160 = Z4 (of 190).
        #expect(summary.heartRateZoneSeconds == [0, 540, 240, 240, 0])
        let noProfile = RideAnalysis.summarize(
            result: Self.result(Self.recording()), planned: Self.planned, samples: Self.recording(), profile: nil
        )
        #expect(noProfile.powerZoneSeconds.isEmpty)
        #expect(noProfile.heartRateZoneSeconds.isEmpty)
        #expect(summary.powerTrace.count == 102)
    }

    @Test("A cadence that drops by 5 rpm from the first to the last third gets a hint")
    func sr_710867a4_ak_jw6g_cadenceFade() {
        #expect(RideAnalysis.cadenceFades(Array(repeating: 92, count: 60) + Array(repeating: 86, count: 60)
            + Array(repeating: 85, count: 60)))
        #expect(!RideAnalysis.cadenceFades(Array(repeating: 90, count: 180)))
        #expect(!RideAnalysis.cadenceFades([95, 80, 70]))
    }

    @Test("Shares are weighted by the segments' seconds")
    func sr_710867a4_ak_g1fj_weightedShare() {
        let segments = [
            RideResult.Segment(index: 0, seconds: 300, skipped: false, timeInTarget: .init(power: 1)),
            RideResult.Segment(index: 1, seconds: 100, skipped: false, timeInTarget: .init(power: 0.6)),
            RideResult.Segment(index: 2, seconds: 50, skipped: false)
        ]
        #expect(RideAnalysis.weightedShare(segments) { $0.power } == 0.9)
        #expect(RideAnalysis.weightedShare(segments) { $0.cadence } == nil)
    }

    @Test("A manual log has only what was typed in")
    func sr_710867a4_ak_ymmr_manualLog() {
        let start = Date(timeIntervalSince1970: 0)
        let result = RideResult(
            source: .manual, startedAt: start, finishedAt: start, durationSeconds: 1_800, avgPower: 200
        )
        let summary = RideAnalysis.summarize(result: result, planned: Self.planned, samples: nil, profile: nil)
        #expect(!summary.isRecorded)
        #expect(summary.avgPower == 200)
        #expect(summary.efficiency == nil)
        #expect(summary.powerTrace.isEmpty)
        #expect(RideAnalysis.headline(summary, previousEfficiencies: []) == .logged)
    }

    // MARK: - Headline and comparison

    @Test("The headline counts intervals in target and spots a best efficiency")
    func sr_710867a4_ak_ymmr_headline() {
        let summary = Self.summary()
        #expect(RideAnalysis.headline(summary, previousEfficiencies: [])
            == .allInTarget(intervals: 2, bestEfficiency: false))
        #expect(RideAnalysis.headline(summary, previousEfficiencies: [1.5, 1.6])
            == .allInTarget(intervals: 2, bestEfficiency: true))
        #expect(RideAnalysis.headline(summary, previousEfficiencies: [1.8])
            == .allInTarget(intervals: 2, bestEfficiency: false))

        var missed = summary
        missed.intervals[1].inTarget = 0.8
        #expect(RideAnalysis.headline(missed, previousEfficiencies: []) == .someInTarget(inTarget: 1, intervals: 2))

        var steady = summary
        steady.intervals = []
        #expect(RideAnalysis.headline(steady, previousEfficiencies: [1.0]) == .bestEfficiency)
        #expect(RideAnalysis.headline(steady, previousEfficiencies: []) == .steady(inTarget: 1))
    }

    @Test("The comparison takes efficiency, heart rate and decoupling against the earlier ride")
    func sr_88a8e2ca_ak_by8j_comparison() throws {
        let current = Self.summary(secondHeartRate: 150)
        let previous = Self.summary()
        let comparison = RideAnalysis.compare(current, with: previous)
        let heartRate = try #require(comparison.heartRate)
        #expect(heartRate.change == -5)
        #expect(try #require(comparison.efficiency).change > 0)
        #expect(try #require(comparison.decoupling).change < 0)
        #expect(!comparison.isEmpty)
        var empty = previous
        empty.efficiency = nil
        empty.workHeartRate = nil
        empty.decouplingPercent = nil
        #expect(RideAnalysis.compare(current, with: empty).isEmpty)
    }

    // MARK: - Same unit

    @Test("Rides group by template lineage and segment durations, else by name and segment lengths")
    func sr_f622d742_ak_zbqc_historyKey() throws {
        func key(_ template: String?, _ name: String, _ seconds: [Int], root: String? = nil) -> String? {
            RideHistory.key(of: RideUnitSource(
                templateId: template, lineageRoot: root, name: name, segmentSeconds: seconds
            ))
        }
        #expect(key("threshold-3x8", "Anything", [600, 480]) == "template:threshold-3x8|600,480")
        #expect(key("threshold-3x8", "Other name", [600, 480]) == key("threshold-3x8", "Anything", [600, 480]))
        #expect(key("custom-variant", "Variant", [600, 480], root: "threshold-3x8") == "template:threshold-3x8|600,480")
        #expect(key("threshold-3x8", "Anything", []) == nil)
        let first = key(nil, "Tempo ", [600, 1_200])
        #expect(first == "plan:tempo|600,1200")
        #expect(first == key(nil, "tempo", [600, 1_200]))
        #expect(first != key(nil, "Tempo", [600, 900]))
        #expect(key(nil, " ", [600]) == nil)
        #expect(key(nil, "Tempo", []) == nil)
        #expect(RideHistory.key(of: RideUnitSource(
            templateId: "threshold-3x8", name: "Free", segmentSeconds: [600], origin: .free
        )) == nil)

        // Name, category, notes, segment names, cadence, heart rate, power and mode don't count.
        let base = try #require(RideLibrary.template(id: "threshold-3x8"))
        var dressed = base
        dressed.name = "Renamed"
        dressed.category = .custom
        dressed.note = "A note"
        for index in dressed.segments.indices {
            dressed.segments[index].name = "Part \(index)"
            dressed.segments[index].cadence = TargetCorridor.Range(90, 100)
            dressed.segments[index].heartRatePercent = TargetCorridor.Range(80, 90)
            dressed.segments[index].heartRateReference = .thresholdHeartRate
            dressed.segments[index].power = RelativePowerTarget(.map, 70, 75)
            dressed.segments[index].mode = .free
            dressed.segments[index].note = "Steady"
        }
        #expect(RideHistory.key(of: dressed, custom: []) == RideHistory.key(of: base, custom: []))
        var longer = base
        longer.segments[1].seconds += 60
        #expect(RideHistory.key(of: longer, custom: []) != RideHistory.key(of: base, custom: []))
    }

    @Test("Earlier rides are the ridden days of the same unit before this one")
    func sr_f622d742_ak_zbqc_earlierRides() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        func ride(_ day: Int, template: String?, status: TrainingDayStatus = .completed) -> TrainingDay {
            let made = TrainingDay()
            made.sessionType = .cycling
            made.rideTemplateId = template
            made.rideName = "Threshold"
            made.date = Date(timeIntervalSince1970: Double(day) * 86_400)
            made.status = status
            if status == .completed {
                made.rideResult = RideResult(
                    source: .manual, startedAt: made.date, finishedAt: made.date, durationSeconds: 600
                )
            }
            context.insert(made)
            return made
        }
        let old = ride(1, template: "threshold-3x8")
        let other = ride(2, template: "subthreshold-2x20")
        let planned = ride(3, template: "threshold-3x8", status: .planned)
        let middle = ride(4, template: "threshold-3x8")
        let current = ride(5, template: "threshold-3x8")
        let later = ride(6, template: "threshold-3x8")
        let all = [later, current, middle, planned, other, old]
        #expect(RideHistory.earlierRides(than: current, in: all).map(\.id) == [old.id, middle.id])
        #expect(RideHistory.rides(sameAs: current, in: all).map(\.id)
            == [old.id, middle.id, current.id, later.id])

        let free = ride(7, template: nil)
        free.rideOrigin = .free
        #expect(RideHistory.key(of: free) == nil)
    }

    // MARK: - How hard was it?

    @Test("RPE and note are kept on the ridden result; a blank note is none")
    func sr_710867a4_ak_q67y_feedback() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let day = TrainingDay()
        day.sessionType = .cycling
        context.insert(day)
        RideDayActions.setFeedback(rpe: 7, note: "Legs", on: day, context: context)
        #expect(day.rideResult == nil)

        let start = Date(timeIntervalSince1970: 0)
        day.rideResult = RideResult(source: .manual, startedAt: start, finishedAt: start, durationSeconds: 60)
        RideDayActions.setFeedback(rpe: 7, note: "Legs heavy", on: day, context: context)
        #expect(day.rideResult?.rpe == 7)
        #expect(day.rideResult?.note == "Legs heavy")
        RideDayActions.setFeedback(rpe: 14, note: "  ", on: day, context: context)
        #expect(day.rideResult?.rpe == 10)
        #expect(day.rideResult?.note == nil)
        RideDayActions.setFeedback(rpe: nil, note: "", on: day, context: context)
        #expect(day.rideResult?.rpe == nil)

        // The note survives the stored JSON and goes into the export.
        day.rideResult?.note = "Windy"
        let data = try JSONEncoder().encode(day.rideResult)
        let decoded = try JSONDecoder().decode(RideResult.self, from: data)
        #expect(decoded.note == "Windy")
        let exported = InterchangeRidePlan.result(from: decoded)
        #expect(exported.note == "Windy")
    }

    @Test("A result stored before notes existed decodes without one")
    func sr_710867a4_ak_q67y_oldResultDecodes() throws {
        let json = #"{"source":"manual","startedAt":0,"finishedAt":60,"durationSeconds":60,"rpe":6}"#
        let result = try JSONDecoder().decode(RideResult.self, from: Data(json.utf8))
        #expect(result.note == nil)
        #expect(result.rpe == 6)
    }
}
