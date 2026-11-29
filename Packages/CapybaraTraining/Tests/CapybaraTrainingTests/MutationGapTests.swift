import Testing
import Foundation
import CoreGraphics
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Blind spots a mutation run found (`scripts/mutation-testing`): each test here fails for a
/// deliberately planted bug that every other test let through. They are the pure rules among
/// those finds; the ones that need a store sit in the suite of their subject.
@Suite("MutationGaps")
@MainActor
struct MutationGapTests {

    private func date(_ day: Int, hour: Int = 0) -> Date {
        Date(timeIntervalSince1970: 1_795_341_600 + TimeInterval(day * 86_400 + hour * 3_600))
    }

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }

    // MARK: - Activities

    @Test("FIT balance: exactly 100 % is a value, above it is none, the high bit names the right leg")
    func sr_c6ea11f9_ak_yqk1_fitLeftShareLimits() {
        #expect(FitActivityDecoder.leftShare(100) == 100)
        #expect(FitActivityDecoder.leftShare(0x80 | 100) == 0)
        #expect(FitActivityDecoder.leftShare(0x80 | 30) == 70)
        #expect(FitActivityDecoder.leftShare(46) == 46)
        #expect(FitActivityDecoder.leftShare(101) == nil)
    }

    @Test("A gzip file with an extra header field and a file name unpacks")
    func sr_c6ea11f9_ak_q7q8_gzipSkipsExtraField() throws {
        // Flags FEXTRA + FNAME, a 6-byte extra field, the name "ride.fit".
        let packed = try #require(Data(
            base64Encoded: "H4sIDAAAAAAA/wYAQUICAAECcmlkZS5maXQAS04sqExKLEpUKMpMSS1WSMxLUcjJTCspBgD205xIGAAAAA=="
        ))
        #expect(Gzip.isGzip(packed))
        #expect(Gzip.decompress(packed) == Data("capybara rides and lifts".utf8))
    }

    @Test("A ridden day's figures leave out values that are zero")
    func sr_c6ea11f9_ak_yyp5_rideFiguresDropZeros() {
        let day = TrainingDay()
        var result = RideResult(
            source: .trainer, startedAt: date(0), finishedAt: date(0, hour: 1), durationSeconds: 3_600
        )
        result.avgPower = 0
        result.maxPower = 251.6
        day.rideResult = result
        #expect(day.rideFigures.averagePower == nil)
        #expect(day.rideFigures.maxPower == 252)
        #expect(day.rideFigures.averageHeartRate == nil)
    }

    @Test("A gap is filled up to the longest allowed length, the limit included")
    func sr_c6ea11f9_ak_yyp5_filledGapLimit() {
        #expect(ActivityAnalysis.filled([1, nil, nil, nil, 2], maxGap: 3) == [1, 1, 1, 1, 2])
        #expect(ActivityAnalysis.filled([1, nil, nil, nil, nil, 2], maxGap: 3) == [1, nil, nil, nil, nil, 2])
    }

    // MARK: - Cycling

    @Test("Saving the profile that is already saved, or an empty one, leaves the history alone")
    func sr_c6ea11f9_ak_b47s_recordingTheSameProfileChangesNothing() {
        let profile = PowerProfile(thresholdWatts: 250)
        let history = PowerProfileHistory().recording(profile, previous: nil, now: date(0), calendar: utc)
        #expect(history.entries.count == 1)
        #expect(history.recording(profile, previous: profile, now: date(5), calendar: utc) == history)
        #expect(history.recording(PowerProfile(), previous: profile, now: date(5), calendar: utc) == history)
        #expect(history.recording(PowerProfile(thresholdWatts: 260), previous: profile, now: date(5), calendar: utc)
            .entries.count == 2)
    }

    @Test("A comparison with one figure is not empty")
    func sr_4e191849_ak_swf7_comparisonIsEmptyOnlyWithoutFigures() {
        let delta = RideAnalysis.Delta(1.9, 1.8)
        #expect(RideAnalysis.Comparison(efficiency: nil, heartRate: nil, decoupling: nil).isEmpty)
        #expect(!RideAnalysis.Comparison(efficiency: delta, heartRate: nil, decoupling: nil).isEmpty)
        #expect(!RideAnalysis.Comparison(efficiency: nil, heartRate: nil, decoupling: delta).isEmpty)
    }

    @Test("Every built-in workout starts with a warm-up and ends with a cool-down")
    func sr_c6ea11f9_ak_b47s_libraryWorkoutsAreFramed() {
        for template in RideLibrary.templates {
            #expect(template.segments.first?.name == "Warm-up", "\(template.id)")
            #expect(template.segments.last?.name == "Cool-down", "\(template.id)")
        }
    }

    @Test("An empty profile seeds no history")
    func sr_c6ea11f9_ak_b47s_emptyProfileSeedsNothing() {
        #expect(PowerProfileHistory.seeded(from: nil, since: date(0)) == PowerProfileHistory())
        #expect(PowerProfileHistory.seeded(from: PowerProfile(), since: date(0)) == PowerProfileHistory())
        let seeded = PowerProfileHistory.seeded(from: PowerProfile(thresholdWatts: 250), since: date(0))
        #expect(seeded.entries.map(\.validFrom) == [date(0)])
    }

    @Test("The balance note names the interval furthest from 50 %, wherever it comes")
    func sr_c6ea11f9_ak_yqk1_balanceNoteNamesTheWorstInterval() {
        #expect(
            RideBalance.note(left: 50, intervalShares: [46, 42, nil, 55]) == .evenExcept(interval: 2, left: 42)
        )
        #expect(
            RideBalance.note(left: 50, intervalShares: [53, 50, 58]) == .evenExcept(interval: 3, left: 58)
        )
        #expect(RideBalance.note(left: 50, intervalShares: [49, nil, 51]) == .even)
    }

    @Test("A template's main reference is the one with the most work seconds")
    func sr_c6ea11f9_ak_b47s_mainReferenceByWorkSeconds() {
        let template = RideTemplate(id: "custom-mixed", name: "Mixed", category: .custom, segments: [
            .init("Warm-up", seconds: 900, power: .init(.threshold, 50, 60)),
            .init("MAP", seconds: 120, power: .init(.map, 100, 105)),
            .init("Threshold", seconds: 600, power: .init(.threshold, 95, 100))
        ])
        #expect(template.mainReference == .threshold)
    }

    @Test("Power has six zones, heart rate five")
    func sr_c6ea11f9_ak_yqk1_zoneCounts() {
        #expect(TrainingZones.Kind.power.zoneCount == 6)
        #expect(TrainingZones.Kind.heartRate.zoneCount == 5)
    }

    @Test("A whole-recording span never ends before it starts")
    func sr_c6ea11f9_ak_yyp5_wholeSpan() {
        #expect(RideMetrics.Span.whole(90) == RideMetrics.Span(index: 0, start: 0, end: 90))
        #expect(RideMetrics.Span.whole(-5) == RideMetrics.Span(index: 0, start: 0, end: 0))
    }

    // MARK: - Sensors and the live ride

    @Test("Live readings ignore values no sensor can mean")
    func sr_c6ea11f9_ak_yr4p_liveReadingsRejectNonsense() {
        var readings = RideLiveReadings()
        readings.record(-5, metric: .power, source: .pedals, at: 10)
        readings.record(.nan, metric: .power, source: .pedals, at: 10)
        readings.record(.infinity, metric: .power, source: .pedals, at: 10)
        #expect(readings.current(.power, at: 10) == nil)
        readings.record(0, metric: .power, source: .pedals, at: 11)
        #expect(readings.current(.power, at: 11)?.value == 0)
    }

    @Test("Samples stop at the longest ride and ignore seconds before the start")
    func sr_c6ea11f9_ak_yr4p_samplesStayInBounds() {
        var samples = RideSamples()
        samples.record(second: RideSamples.maxSeconds, power: nil, cadence: nil, heartRate: nil)
        #expect(samples.count == 0)
        samples.record(second: 2, power: nil, cadence: nil, heartRate: nil)
        samples.record(second: -1, power: nil, cadence: nil, heartRate: nil)
        #expect(samples.count == 3)
        samples.record(second: RideSamples.maxSeconds - 1, power: nil, cadence: nil, heartRate: nil)
        #expect(samples.count == RideSamples.maxSeconds)
        samples.record(second: RideSamples.maxSeconds, power: nil, cadence: nil, heartRate: nil)
        #expect(samples.count == RideSamples.maxSeconds)
    }

    @Test("A recording of an unknown version or a cut-off one is not read")
    func sr_c6ea11f9_ak_yr4p_samplesRejectForeignData() {
        #expect(RideSamples(data: Data()) == nil)
        #expect(RideSamples(data: Data([99] + [UInt8](repeating: 0, count: 20))) == nil)
        #expect(RideSamples(data: Data([1] + [UInt8](repeating: 0, count: 10))) == nil)
        var samples = RideSamples()
        samples.record(second: 0, power: nil, cadence: nil, heartRate: nil)
        #expect(RideSamples(data: samples.encoded())?.count == 1)
    }

    @Test("A skip counts from just over a second into the segment; a double tap within it doesn't")
    func sr_c6ea11f9_ak_q7q8_skipDebounceWindow() {
        let doubleTap = RideTimeline.position(planned: [60, 60], skips: [0.5], at: 10)
        #expect(doubleTap.index == 0)
        let real = RideTimeline.position(planned: [60, 60], skips: [1.5], at: 10)
        #expect(real.index == 1)
        #expect(real.segmentStart == 1.5)
    }

    @Test("The trainer's speed counts late in a ride too")
    func sr_c6ea11f9_ak_yr4p_fusionSpeedLateInARide() {
        let kickr = UUID()
        var fusion = RideSensorFusion()
        fusion.ingest(.bike(.init(speedKmh: 28)), from: kickr, role: .trainer, at: 3_600)
        #expect(fusion.speedKmh(at: 3_601) == 28)
        #expect(fusion.speedKmh(at: 3_600 + RideLiveReadings.staleAfter + 0.1) == nil)
    }

    // MARK: - Strength

    @Test("A built-in exercise's id never changes: profile and slug alone decide it")
    func sr_6851ece1_ak_t932_builtInExerciseIdIsPinned() throws {
        let profile = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        #expect(
            UUID.builtInExerciseId(profileId: profile, slug: "squat").uuidString
                == "6B653A47-5543-5E04-AEB5-0B6DD37758A0"
        )
        #expect(
            UUID.builtInExerciseClusterId(profileId: profile, slug: "squat").uuidString
                == "B82C12DB-8420-5E7A-876E-3986656D2950"
        )
    }

    @Test("A 1RM change on the range's last day shows as a change, not as the carried value")
    func sr_2cd6cf61_ak_qjy1_trackedStepAtRangeEnd() {
        let changes = [
            OneRepMax.OneRepMaxChange(date: date(0), kilograms: 100),
            OneRepMax.OneRepMaxChange(date: date(20), kilograms: 110)
        ]
        let steps = ExerciseHistory.trackedSteps(changes, in: date(10)...date(20))
        #expect(steps == [
            ExerciseHistory.TrackedStep(date: date(10), kilograms: 100, source: .entered, isChange: false),
            ExerciseHistory.TrackedStep(date: date(20), kilograms: 110, source: .entered, isChange: true)
        ])
    }

    @Test("The plan verdict needs one compared set; all full is its own case")
    func sr_4e191849_ak_swf7_planVerdict() {
        #expect(StrengthSessionSummary.verdict(full: 0, compared: 0) == nil)
        #expect(StrengthSessionSummary.verdict(full: 1, compared: 1) == .allSetsFull)
        #expect(StrengthSessionSummary.verdict(full: 0, compared: 1) == .setsFull(full: 0, compared: 1))
        #expect(StrengthSessionSummary.verdict(full: 2, compared: 3) == .setsFull(full: 2, compared: 3))
    }

    @Test("Of two planned sessions on one day the earlier one is current")
    func sr_111322aa_ak_r9j7_currentDayTieBreak() {
        let morning = CurrentDayResolver.Candidate(id: UUID(), date: date(1, hour: 7), isPlanned: true)
        let evening = CurrentDayResolver.Candidate(id: UUID(), date: date(1, hour: 18), isPlanned: true)
        let later = CurrentDayResolver.Candidate(id: UUID(), date: date(2, hour: 6), isPlanned: true)
        #expect(CurrentDayResolver.firstUnfinishedDayID(in: [later, evening, morning], calendar: utc) == morning.id)
    }

    // MARK: - Export and layout

    @Test("Rounding for the export drops values that aren't numbers")
    func sr_4e191849_ak_qy80_exportRounding() {
        #expect(InterchangeCompactExport.rounded(1.26) == 1.3)
        #expect(InterchangeCompactExport.rounded(1.234, decimals: 2) == 1.23)
        #expect(InterchangeCompactExport.rounded(nil) == nil)
        #expect(InterchangeCompactExport.rounded(.nan) == nil)
        #expect(InterchangeCompactExport.rounded(.infinity) == nil)
    }

    @Test("A ride without form adjustment and without frozen values exports no scaling")
    func sr_4e191849_ak_qy80_exportedScalingOnlyWhenThereIsSomething() {
        let neutral = AppliedRideScaling(profile: nil, scaling: DailyScaling())
        #expect(InterchangeRidePlan.exportedScaling(neutral) == nil)
        let frozen = AppliedRideScaling(profile: PowerProfile(thresholdWatts: 250), scaling: DailyScaling())
        #expect(InterchangeRidePlan.exportedScaling(frozen) != nil)
        let tired = AppliedRideScaling(profile: nil, scaling: DailyScaling(overallPercent: -5))
        #expect(InterchangeRidePlan.exportedScaling(tired)?.overallPercent == -5)
    }

    @Test("The runway below the last card is the minimum when the content ends above it")
    func sr_4e191849_ak_bb49_trailingRunway() {
        #expect(
            CardSnapResolver.trailingRunway(viewportHeight: 600, lastPageTop: 100, contentBottom: 300, minimum: 24) == 400
        )
        #expect(
            CardSnapResolver.trailingRunway(viewportHeight: 600, lastPageTop: 500, contentBottom: 400, minimum: 24) == 24
        )
        #expect(
            CardSnapResolver.trailingRunway(viewportHeight: 0, lastPageTop: 100, contentBottom: 300, minimum: 24) == 24
        )
    }

    @Test("The muscle chart's labels are stacked evenly from the top")
    func sr_4e191849_ak_bb49_sankeyTargetsAreEvenlyStacked() throws {
        let layout = MuscleSankeyLayout(
            percents: [50, 30, 20], size: CGSize(width: 300, height: 200),
            metrics: MuscleSankeyLayout.Metrics(sourceHeight: 120, slotHeight: 40)
        )
        // The source card sits in the middle of the content height (here exactly as tall).
        #expect(layout.sourceFrame.midY == 60)
        let centers = layout.targets.map(\.frame.midY)
        try #require(centers.count == 3)
        let step = centers[1] - centers[0]
        #expect(step > 0)
        #expect(abs((centers[2] - centers[1]) - step) < 0.001)
        #expect(abs(centers[0] - step / 2) < 0.001)
    }
}
