import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Cycling days (issue #446): the session type and ride plan on `TrainingDay`, the exchange
/// format bridge `InterchangeRidePlan`, and strength engines ignoring cycling days.
@Suite("CyclingDay")
@MainActor
struct CyclingDayTests {

    private static let threshold = RideSegment(
        name: "Threshold 1", seconds: 480, mode: .erg,
        power: .init(250, 270), cadence: .init(88, 95), heartRate: .init(150, 165)
    )
    private static let warmUp = RideSegment(name: "Warm-up", seconds: 600, mode: .erg, power: .init(140, 160))
    private static let sprint = RideSegment(name: "Sprint", seconds: 15, mode: .free)

    // MARK: - Domain

    @Test("A new day is a strength day with no ride")
    func sr_c3204095_ak_sk0m_defaultsToStrength() {
        let day = TrainingDay()
        #expect(day.sessionType == .strength)
        #expect(!day.isCycling)
        #expect(day.rideSegments.isEmpty)
        #expect(day.rideName.isEmpty)
    }

    @Test("An unknown stored session type reads as strength")
    func sr_c3204095_ak_sk0m_unknownRawFallsBack() {
        let day = TrainingDay()
        day.sessionTypeRaw = "rowing"
        #expect(day.sessionType == .strength)
    }

    @Test("Ride segments round-trip through the stored JSON")
    func sr_c3204095_ak_rcf6_segmentsRoundTrip() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let day = TrainingDay()
        context.insert(day)
        day.sessionType = .cycling
        day.rideSegments = [Self.warmUp, Self.threshold, Self.sprint]
        context.saveChanges()

        // A fresh context gets a new instance with a cold cache, so the JSON really decodes.
        let fresh = ModelContext(container)
        let fetched = try #require(try fresh.fetch(FetchDescriptor<TrainingDay>()).first)
        #expect(fetched.isCycling)
        #expect(fetched.rideSegments == [Self.warmUp, Self.threshold, Self.sprint])
        day.rideSegments = []
        #expect(day.rideSegmentsData == nil)
    }

    @Test("ERG target is the explicit watts, else the rounded power midpoint, else none")
    func sr_c3204095_ak_zzqt_ergTarget() {
        var segment = Self.threshold
        #expect(segment.ergTarget == 260)
        segment.ergWatts = 255
        #expect(segment.ergTarget == 255)
        #expect(Self.sprint.ergTarget == nil)
        let odd = RideSegment(name: "x", seconds: 60, mode: .erg, power: .init(251, 254))
        #expect(odd.ergTarget == 253)
    }

    @Test("Total length and start offsets add up the segments")
    func sr_c3204095_ak_rcf6_totals() {
        let segments = [Self.warmUp, Self.threshold, Self.sprint]
        #expect(segments.totalSeconds == 1095)
        #expect(segments.startOffsets == [0, 600, 1080])
    }

    @Test("An inverted stored range decodes normalised")
    func sr_c3204095_ak_rcf6_invertedRangeDecodes() throws {
        let json = Data(#"{"lower":270,"upper":250}"#.utf8)
        let range = try JSONDecoder().decode(TargetCorridor.Range.self, from: json)
        #expect(range.lower == 250)
        #expect(range.upper == 270)
    }

    @Test("Adding a cycle copies a ride day's plan")
    func sr_ca7d9fd6_ak_dg8y_addCycleCopiesRide() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = "Rider"; context.insert(profile)
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "Block", startDate: Date(), weekdays: [2, 4], iterations: 1),
            profile: profile, context: context, snapshots: []
        )
        let ride = try #require(block.sortedCycles.first?.sortedDays.last)
        ride.sessionType = .cycling
        ride.rideName = "Threshold"
        ride.rideSegments = [Self.warmUp, Self.threshold]
        context.saveChanges()

        let next = try #require(BlockPlanner.addCycle(to: block, context: context))
        let days = next.sortedDays
        #expect(days.count == 2)
        #expect(days.first?.isCycling == false)
        let copied = try #require(days.last)
        #expect(copied.isCycling)
        #expect(copied.rideName == "Threshold")
        #expect(copied.rideSegments == [Self.warmUp, Self.threshold])
    }

    private static let calendar = Calendar(identifier: .gregorian)
    /// Monday, 2026-06-01.
    private static var monday: Date {
        calendar.date(from: DateComponents(year: 2026, month: 6, day: 1)) ?? Date()
    }

    private static func weekday(_ date: Date) -> Int { calendar.component(.weekday, from: date) }

    /// A Mon/Wed/Fri block whose root cycle also has a ride on Tuesday.
    private static func blockWithTuesdayRide(
        context: ModelContext
    ) throws -> (block: TrainingBlock, ride: TrainingDay) {
        let profile = AthleteProfile(); profile.name = "Rider"; context.insert(profile)
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "Block", startDate: monday, weekdays: [2, 4, 6], iterations: 1),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        let root = try #require(block.sortedCycles.first)
        let ride = TrainingDay()
        ride.date = try #require(calendar.date(byAdding: .day, value: 1, to: monday))
        ride.sortOrder = 1
        ride.cycle = root
        root.days.append(ride)
        context.insert(ride)
        ride.sessionType = .cycling
        ride.rideSegments = [warmUp]
        for day in root.sortedDays where day.id != ride.id && day.sortOrder >= 1 {
            day.sortOrder += 1
        }
        context.saveChanges()
        return (block, ride)
    }

    @Test("A new iteration keeps strength on the weekdays and the ride on its own weekday")
    func sr_ca7d9fd6_ak_dg8y_addCycleSchedulesRideByWeekday() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let (block, _) = try Self.blockWithTuesdayRide(context: context)

        let next = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: Self.calendar))
        let days = next.sortedDays
        #expect(days.map(\.isCycling) == [false, true, false, false])
        #expect(days.map { Self.weekday($0.date) } == [2, 3, 4, 6])
        let firstDate = try #require(days.first?.date)
        #expect(Self.calendar.dateComponents([.day], from: Self.monday, to: firstDate).day == 7)
    }

    @Test("Changing the weekdays moves only strength days and never removes a ride")
    func sr_ca7d9fd6_ak_x8pj_rescheduleKeepsRide() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let (block, ride) = try Self.blockWithTuesdayRide(context: context)
        let rideDate = ride.date

        #expect(!BlockPlanner.rescheduleWouldDiscardPlannedContent(
            of: block, weekdays: [2], startDate: Self.monday, calendar: Self.calendar
        ))
        BlockPlanner.rescheduleRootCycle(
            of: block, weekdays: [2], startDate: Self.monday, context: context, calendar: Self.calendar
        )

        let days = try #require(block.sortedCycles.first).sortedDays
        #expect(days.count == 2)
        #expect(days.map(\.isCycling) == [false, true])
        #expect(days.last?.date == rideDate)
        #expect(days.map(\.sortOrder) == [0, 1])
    }

    private static func manualResult(seconds: Double = 1080) -> RideResult {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        return RideResult(
            source: .manual, startedAt: start, finishedAt: start.addingTimeInterval(seconds + 60),
            durationSeconds: seconds, avgPower: 212, avgHeartRate: 141, rpe: 7,
            segments: [.init(index: 0, seconds: 600, skipped: false), .init(index: 1, seconds: 480, skipped: false)]
        )
    }

    @Test("Ride day actions finish, skip and reopen only a ride")
    func sr_6e4d8aa4_ak_stcc_rideDayActions() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let ride = TrainingDay(); context.insert(ride)
        ride.sessionType = .cycling
        ride.rideSegments = [Self.warmUp, Self.threshold]
        let strength = TrainingDay(); context.insert(strength)
        let result = Self.manualResult()

        RideDayActions.finish(ride, result: result, context: context)
        #expect(ride.status == .completed)
        #expect(ride.rideResult == result)
        #expect(ride.durationSeconds == 1080)
        #expect(ride.startedAt == result.startedAt)
        RideDayActions.reopen(ride, context: context)
        #expect(ride.status == .planned)
        #expect(ride.rideResult == result)
        #expect(ride.durationSeconds == nil)
        #expect(ride.startedAt == nil)
        RideDayActions.skip(ride, context: context)
        #expect(ride.status == .skipped)
        #expect(ride.rideSegments == [Self.warmUp, Self.threshold])

        RideDayActions.finish(strength, result: result, context: context)
        #expect(strength.status == .planned)
        #expect(strength.rideResult == nil)
    }

    @Test("A ride result round-trips through the store")
    func sr_3074cc48_ak_wg31_resultRoundTrip() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let ride = TrainingDay(); context.insert(ride)
        ride.sessionType = .cycling
        ride.rideResult = Self.manualResult()
        context.saveChanges()
        let fetched = try #require(try ModelContext(container).fetch(FetchDescriptor<TrainingDay>()).first)
        #expect(fetched.rideResult == Self.manualResult())
        ride.rideResult = nil
        #expect(ride.rideResultData == nil)
    }

    @Test("A stored result with an unknown source and no segments still decodes")
    func sr_3074cc48_ak_wg31_resultDecodesTolerantly() throws {
        let json = Data(#"{"source":"garmin","startedAt":0,"finishedAt":60,"durationSeconds":60}"#.utf8)
        let result = try JSONDecoder().decode(RideResult.self, from: json)
        #expect(result.source == .manual)
        #expect(result.segments.isEmpty)
        #expect(result.avgPower == nil)
    }

    @Test("The export carries the result only while the ride is completed")
    func sr_3074cc48_ak_wg31_exportResult() throws {
        let day = TrainingDay()
        day.sessionType = .cycling
        day.rideSegments = [Self.warmUp, Self.threshold]
        day.rideResult = Self.manualResult()
        #expect(InterchangeRidePlan.plan(of: day)?.result == nil)

        day.status = .completed
        let result = try #require(InterchangeRidePlan.plan(of: day)?.result)
        #expect(result.source == .manual)
        #expect(result.avgPower == 212)
        #expect(result.avgHeartRate == 141)
        #expect(result.rpe == 7)
        #expect(result.durationSeconds == 1080)
        #expect(result.segments.map(\.actualSeconds) == [600, 480])
        #expect(result.powerSource == nil)
    }

    // MARK: - Ride timeline

    @Test("The timeline runs through the segments by elapsed time")
    func sr_6e4d8aa4_ak_b3s3_timelineRuns() {
        let planned = [600, 480, 15]
        let start = RideTimeline.position(planned: planned, skips: [], at: 0)
        #expect(start.index == 0)
        #expect(start.remaining == 600)
        let mid = RideTimeline.position(planned: planned, skips: [], at: 700)
        #expect(mid.index == 1)
        #expect(mid.remaining == 380)
        #expect(mid.intoSegment == 100)
        #expect(mid.laps == [.init(index: 0, start: 0, end: 600, skipped: false)])
        let done = RideTimeline.position(planned: planned, skips: [], at: 2000)
        #expect(done.isFinished)
        #expect(done.index == 3)
        #expect(done.remaining == 0)
        #expect(done.laps.map(\.seconds) == [600, 480, 15])
    }

    @Test("A skip ends the running segment early and later segments shift")
    func sr_6e4d8aa4_ak_b3s3_timelineSkips() {
        let planned = [600, 480, 15]
        let position = RideTimeline.position(planned: planned, skips: [100], at: 200)
        #expect(position.index == 1)
        #expect(position.segmentStart == 100)
        #expect(position.remaining == 380)
        #expect(position.laps == [.init(index: 0, start: 0, end: 100, skipped: true)])
        // A double tap skips only once; a future skip is not applied yet.
        let double = RideTimeline.position(planned: planned, skips: [100, 100.3, 900], at: 200)
        #expect(double == position)
        // A deliberate second skip a few seconds later does skip the next segment.
        let twice = RideTimeline.position(planned: planned, skips: [100, 104], at: 110)
        #expect(twice.index == 2)
    }

    /// Free segments of these lengths, without targets.
    static func plan(_ seconds: [Int]) -> [RideSegment] {
        seconds.enumerated().map { RideSegment(name: "S\($0.offset + 1)", seconds: $0.element, mode: .free) }
    }

    @Test("A live ride's result takes its segment times from the timeline")
    func sr_6e4d8aa4_ak_c5q9_liveResult() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let now = start.addingTimeInterval(800)
        let result = RideDayActions.result(
            planned: Self.plan([600, 480]), origin: .live(skips: [], endedAt: 700, startedAt: start),
            entry: .init(durationSeconds: 700, avgPower: 205, rpe: 6), now: now
        )
        #expect(result.startedAt == start)
        #expect(result.finishedAt == now)
        #expect(result.durationSeconds == 700)
        #expect(result.avgPower == 205)
        #expect(result.avgHeartRate == nil)
        #expect(result.segments == [.init(index: 0, seconds: 600, skipped: false), .init(index: 1, seconds: 100, skipped: true)])
    }

    @Test("Correcting a logged ride keeps its times unless the duration changes")
    func sr_6e4d8aa4_ak_c5q9_loggedCorrection() {
        let previous = Self.manualResult()
        let now = previous.finishedAt.addingTimeInterval(86_400)
        let kept = RideDayActions.result(
            planned: Self.plan([600, 480]), origin: .logged(previous: previous),
            entry: .init(durationSeconds: previous.durationSeconds, avgPower: 220, rpe: 8), now: now
        )
        #expect(kept.startedAt == previous.startedAt)
        #expect(kept.segments == previous.segments)
        #expect(kept.avgPower == 220)
        #expect(kept.avgHeartRate == nil)
        #expect(kept.rpe == 8)

        let changed = RideDayActions.result(
            planned: Self.plan([600, 480]), origin: .logged(previous: previous),
            entry: .init(durationSeconds: 1500), now: now
        )
        #expect(changed.segments.isEmpty)
        #expect(changed.finishedAt == now)
        #expect(changed.startedAt == now.addingTimeInterval(-1500))
    }

    @Test("Ending early reports the cut segment and the unreached ones as skipped")
    func sr_6e4d8aa4_ak_c5q9_timelineResults() {
        let results = RideTimeline.segmentResults(planned: [600, 480, 15], skips: [], endedAt: 700)
        #expect(results == [
            .init(index: 0, seconds: 600, skipped: false),
            .init(index: 1, seconds: 100, skipped: true),
            .init(index: 2, seconds: 0, skipped: true)
        ])
        let full = RideTimeline.segmentResults(planned: [600, 480], skips: [], endedAt: 5000)
        #expect(full.map(\.skipped) == [false, false])
    }

    @Test("The active ride state only answers for its own day")
    func sr_6e4d8aa4_ak_stcc_activeRideState() {
        let day = UUID()
        let seen = Date(timeIntervalSince1970: 1_800_000_000)
        let raw = ActiveRideState(dayId: day, skips: [12, 340], lastSeenRunning: seen).encoded()
        #expect(ActiveRideState.skips(in: raw, forDayID: day) == [12, 340])
        #expect(ActiveRideState.lastSeenRunning(in: raw, forDayID: day) == seen)
        #expect(ActiveRideState.skips(in: raw, forDayID: UUID()).isEmpty)
        #expect(ActiveRideState.lastSeenRunning(in: raw, forDayID: UUID()) == nil)
        #expect(ActiveRideState.skips(in: "", forDayID: day).isEmpty)
    }

    // MARK: - Exchange format bridge

    private static func session(_ segments: [InterchangeCyclingSession.Segment]) -> InterchangeCyclingSession {
        InterchangeCyclingSession(name: "Threshold 3 × 8", segments: segments, result: nil)
    }

    private static func segment(
        name: String = "S", seconds: Int = 60, mode: InterchangeCyclingSession.Mode = .erg,
        power: [Double]? = [200, 220], ergWatts: Int? = nil,
        cadence: [Double]? = nil, heartRate: [Double]? = nil
    ) -> InterchangeCyclingSession.Segment {
        InterchangeCyclingSession.Segment(
            name: name, seconds: seconds, mode: mode, power: power, ergWatts: ergWatts,
            cadence: cadence, heartRate: heartRate, note: nil
        )
    }

    @Test("A well-formed ride validates clean")
    func sr_c3204095_ak_b2dw_validRide() {
        let issues = InterchangeRidePlan.validate(Self.session([
            Self.segment(),
            Self.segment(name: "Sprint", seconds: 15, mode: .free, power: nil),
            Self.segment(cadence: [88, 95], heartRate: [150, 165])
        ]))
        #expect(issues.isEmpty)
    }

    @Test("Each segment rule is reported with its path")
    func sr_c3204095_ak_b2dw_invalidRide() {
        let issues = InterchangeRidePlan.validate(Self.session([
            Self.segment(name: " ", seconds: 0),
            Self.segment(power: nil),
            Self.segment(power: [220, 200]),
            Self.segment(cadence: [90]),
            Self.segment(heartRate: [0, 150]),
            Self.segment(ergWatts: 0)
        ]))
        let paths = issues.map(\.path)
        #expect(paths.contains("segments[0].name"))
        #expect(paths.contains("segments[0].seconds"))
        #expect(paths.contains("segments[1].power"))
        #expect(paths.contains("segments[2].power"))
        #expect(paths.contains("segments[3].cadence"))
        #expect(paths.contains("segments[4].heartRate"))
        #expect(paths.contains("segments[5].ergWatts"))
    }

    @Test("A ride without segments is rejected")
    func sr_c3204095_ak_b2dw_emptyRide() {
        #expect(InterchangeRidePlan.validate(Self.session([])).map(\.path) == ["segments"])
    }

    @Test("Applying a session turns the day into a cycling day; plan(of:) gives it back")
    func sr_c3204095_ak_x4q7_applyAndExportPlan() throws {
        let session = Self.session([
            Self.segment(name: "Warm-up", seconds: 600, power: [140, 160]),
            Self.segment(name: "Threshold", seconds: 480, power: [250, 270], ergWatts: 260,
                         cadence: [88, 95], heartRate: [150, 165]),
            Self.segment(name: "Sprint", seconds: 15, mode: .free, power: nil)
        ])
        let day = TrainingDay()
        InterchangeRidePlan.apply(session, to: day)
        #expect(day.isCycling)
        #expect(day.rideName == "Threshold 3 × 8")
        #expect(day.rideSegments.count == 3)
        #expect(day.rideSegments[1].power == .init(250, 270))
        #expect(day.rideSegments[2].mode == .free)

        let exported = try #require(InterchangeRidePlan.plan(of: day))
        #expect(exported == session)
    }

    @Test("A strength day exports no cycling part")
    func sr_c3204095_ak_x4q7_strengthDayHasNoPlan() {
        #expect(InterchangeRidePlan.plan(of: TrainingDay()) == nil)
    }

    @Test("The export builder writes a cycling day with its plan and no exercises")
    func sr_3074cc48_ak_wg31_exportBuilderWritesCyclingDay() {
        let day = TrainingDay()
        day.sessionType = .cycling
        day.rideName = "Endurance"
        day.rideSegments = [Self.warmUp]
        let record = InterchangeExportBuilder.dayRecord(day)
        #expect(record.sessionType == InterchangeExport.Day.cyclingSessionType)
        #expect(record.exercises.isEmpty)
        #expect(record.cycling?.name == "Endurance")
        #expect(record.cycling?.segments.first?.power == [140, 160])
    }

    // MARK: - Strength engines ignore cycling days

    @Test("Plan adherence skips cycling days")
    func sr_c3204095_ak_x4q7_enginesSkipCycling() {
        let ride = TrainingDay()
        ride.sessionType = .cycling
        ride.rideSegments = [Self.warmUp]
        ride.status = .completed
        #expect(PlanAdherence.summary(days: [ride]).days.isEmpty)
    }

    // MARK: - Day's form (issue #462)

    @Test("The day's form scales the ride, survives the store, and the start freezes the profile")
    func sr_8c1fe7a5_ak_cxf5_dailyFormOnARide() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let ride = TrainingDay(); context.insert(ride)
        ride.sessionType = .cycling
        ride.rideSegments = [Self.warmUp, Self.threshold]
        #expect(ride.effectiveRideSegments == ride.rideSegments)

        RideDayActions.setForm(DailyScaling(overallPercent: 10), on: ride, context: context)
        #expect(ride.effectiveRideSegments[1].power == TargetCorridor.Range(275, 295)) // 275, 297 → 295
        #expect(ride.rideSegments == [Self.warmUp, Self.threshold])

        let profile = PowerProfile(thresholdWatts: 260, maxHeartRate: 185)
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        RideDayActions.stampStart(ride, at: now, profile: profile, context: context)
        #expect(ride.startedAt == now)
        #expect(ride.rideScaling == AppliedRideScaling(profile: profile, scaling: DailyScaling(overallPercent: 10)))

        let fresh = ModelContext(container)
        let fetched = try #require(try fresh.fetch(FetchDescriptor<TrainingDay>()).first)
        #expect(fetched.rideScaling?.scaling.overallPercent == 10)
        #expect(fetched.rideScaling?.profile == profile)

        // Back to neutral before a ride clears the form again.
        ride.startedAt = nil
        RideDayActions.setForm(DailyScaling(), on: ride, context: context)
        #expect(ride.rideScaling == nil)
        #expect(ride.effectiveRideSegments == ride.rideSegments)
    }

    @Test("The day's form can only be set on a planned ride that hasn't started")
    func sr_8c1fe7a5_ak_j886_formOnlyBeforeTheRide() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let form = DailyScaling(overallPercent: 10)

        let strength = TrainingDay(); context.insert(strength)
        RideDayActions.setForm(form, on: strength, context: context)
        #expect(strength.rideScaling == nil)

        let started = TrainingDay(); context.insert(started)
        started.sessionType = .cycling
        started.startedAt = Date(timeIntervalSince1970: 1_790_000_000)
        RideDayActions.setForm(form, on: started, context: context)
        #expect(started.rideScaling == nil)

        let ridden = TrainingDay(); context.insert(ridden)
        ridden.sessionType = .cycling
        ridden.status = .completed
        RideDayActions.setForm(form, on: ridden, context: context)
        #expect(ridden.rideScaling == nil)
    }

    @Test("A form change is recorded only while the ride is under way, and never as 0 %")
    func sr_8c1fe7a5_ak_j886_formChangeOnlyDuringTheRide() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let waiting = TrainingDay(); context.insert(waiting)
        waiting.sessionType = .cycling
        RideDayActions.changeForm(by: -5, from: 2, at: 600, on: waiting, context: context)
        #expect(waiting.rideFormChanges.isEmpty)

        let riding = TrainingDay(); context.insert(riding)
        riding.sessionType = .cycling
        riding.startedAt = Date(timeIntervalSince1970: 1_790_000_000)
        RideDayActions.changeForm(by: 0, from: 2, at: 600, on: riding, context: context)
        #expect(riding.rideFormChanges.isEmpty)
        RideDayActions.changeForm(by: -5, from: 2, at: 600, on: riding, context: context)
        #expect(riding.rideFormChanges.map(\.percent) == [-5])
        riding.status = .completed
        RideDayActions.changeForm(by: -5, from: 3, at: 900, on: riding, context: context)
        #expect(riding.rideFormChanges.count == 1)
    }

    @Test("The power profile round-trips through the athlete profile")
    func sr_6304d2f9_ak_h7yx_powerProfileRoundTrip() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let athlete = AthleteProfile(); context.insert(athlete)
        #expect(athlete.powerProfile == nil)
        let profile = PowerProfile(sprintWatts: 900, anaerobicWatts: 480, mapWatts: 330, thresholdWatts: 265)
        athlete.powerProfile = profile
        context.saveChanges()
        let fresh = ModelContext(container)
        let fetched = try #require(try fresh.fetch(FetchDescriptor<AthleteProfile>()).first)
        #expect(fetched.powerProfile == profile)
    }

    @Test("Review R-4: undoing a skip lets the skipped segment run on")
    func sr_6e4d8aa4_ak_b3s3_undoSkip() {
        let planned = [600, 480]
        var ride = ActiveRideState(dayId: UUID(), skips: [100])
        #expect(RideTimeline.position(planned: planned, skips: ride.skips, at: 103).index == 1)
        let beforeSkip = ride.undoSkip(at: 99)
        #expect(!beforeSkip)
        let atSkip = ride.undoSkip(at: 100)
        #expect(atSkip)
        #expect(ride.skips.isEmpty)
        let position = RideTimeline.position(planned: planned, skips: ride.skips, at: 103)
        #expect(position.index == 0)
        #expect(position.remaining == 497)
    }

    @Test("Review R-11: a ride whose stopwatch another ride takes over goes back to planned")
    func sr_4a61786b_ak_mw1s_displacedRide() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let ride = TrainingDay()
        ride.sessionType = .cycling
        ride.rideSegments = Self.plan([600])
        context.insert(ride)
        let now = Date()
        RideDayActions.stampStart(ride, at: now, profile: nil, context: context)
        #expect(ride.startedAt != nil)

        let state = ActiveWorkoutState.running(dayId: ride.id, startedAt: now)
        let outcome = RideDayActions.displace(state, now: now.addingTimeInterval(120), context: context)
        #expect(outcome == .ride)
        #expect(ride.startedAt == nil)
        #expect(ride.status == .planned)
        #expect(ride.durationSeconds == nil)
        #expect(!RideDayActions.takeOverKeepsTime(of: ride))
    }

    @Test("A strength day whose stopwatch a ride takes over keeps its time on the day")
    func sr_4a61786b_ak_mw1s_displacedStrengthDay() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let strength = TrainingDay()
        context.insert(strength)
        let now = Date()
        strength.startedAt = now
        context.saveChanges()
        #expect(RideDayActions.takeOverKeepsTime(of: strength))

        // Ten minutes trained, then minimized (paused) when the ride takes over.
        let state = ActiveWorkoutState.running(dayId: strength.id, startedAt: now)
            .paused(at: now.addingTimeInterval(600))
        let outcome = RideDayActions.displace(state, now: now.addingTimeInterval(900), context: context)
        #expect(outcome == .strengthBanked)
        #expect(strength.durationSeconds == 600)
        #expect(strength.startedAt == now)
        #expect(strength.status == .planned)
        // The banked time is what the day's next first set resumes from.
        let claimed = SessionLogStore().claimBankedDuration(
            of: strength,
            in: SessionContext(context: context, allMetrics: [], snapshots: [], increment: 2.5)
        )
        #expect(claimed == 600)
    }

    @Test("A take-over from a finished day or a day that is gone keeps nothing and changes nothing")
    func sr_4a61786b_ak_mw1s_displacedNothing() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let finished = TrainingDay()
        finished.status = .completed
        finished.durationSeconds = 1_800
        context.insert(finished)
        context.saveChanges()
        let now = Date()

        let stale = ActiveWorkoutState.running(dayId: finished.id, startedAt: now)
        #expect(RideDayActions.displace(stale, now: now.addingTimeInterval(60), context: context) == .nothing)
        #expect(finished.durationSeconds == 1_800)
        // A ride that isn't under way (never started, or already ridden) isn't discarded.
        let ride = TrainingDay()
        ride.sessionType = .cycling
        ride.rideSegments = Self.plan([600])
        context.insert(ride)
        context.saveChanges()
        let idle = ActiveWorkoutState.running(dayId: ride.id, startedAt: now)
        #expect(RideDayActions.displace(idle, now: now, context: context) == .nothing)
        let gone = ActiveWorkoutState.running(dayId: UUID(), startedAt: now)
        #expect(RideDayActions.displace(gone, now: now, context: context) == .nothing)
        #expect(!RideDayActions.takeOverKeepsTime(of: finished))
        #expect(!RideDayActions.takeOverKeepsTime(of: nil))
    }

    @Test("FIT-1: the stopwatch's pauses on ridden time, kept on a live result")
    func sr_8b27212f_ak_vbt5_ridePauses() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let spans = [
            // 100 s ridden, 30 s paused, 50 s ridden, 20 s paused, then the pause that ends it.
            ActiveWorkoutState.PauseSpan(start: start.addingTimeInterval(100), end: start.addingTimeInterval(130)),
            ActiveWorkoutState.PauseSpan(start: start.addingTimeInterval(180), end: start.addingTimeInterval(200)),
            ActiveWorkoutState.PauseSpan(start: start.addingTimeInterval(260))
        ]
        let pauses = RideResult.Pause.ridden(spans, endedAt: 210, now: start.addingTimeInterval(900))
        #expect(pauses == [.init(start: 100, seconds: 30), .init(start: 150, seconds: 20)])
        // Without the closing pause, the end is now; the day's start time plays no part.
        let open = RideResult.Pause.ridden(Array(spans.prefix(2)), endedAt: 210, now: start.addingTimeInterval(260))
        #expect(open == pauses)
        #expect(RideResult.Pause.total(pauses, before: 100, including: true) == 30)
        #expect(RideResult.Pause.total(pauses, before: 100, including: false) == 0)
        #expect(RideResult.Pause.total(pauses, before: 200, including: false) == 50)

        let result = RideDayActions.result(
            planned: Self.plan([600]),
            origin: .live(skips: [], endedAt: 210, startedAt: start, pauses: pauses),
            entry: .init(durationSeconds: 210), now: start.addingTimeInterval(260)
        )
        #expect(result.pauses == pauses)
        let none = RideDayActions.result(
            planned: Self.plan([600]), origin: .live(skips: [], endedAt: 210, startedAt: start),
            entry: .init(durationSeconds: 210), now: start.addingTimeInterval(260)
        )
        #expect(none.pauses == nil)
    }
}

/// Review R-7: the ride pauses where the plan ends, whoever notices it first.
@Suite("RidePlanEnd")
struct RidePlanEndTests {
    @Test("Paused at the plan's end, also when noticed late; nothing while it runs or without a plan")
    func sr_8b27212f_ak_n3x8_planEnd() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let running = ActiveWorkoutState.running(dayId: UUID(), startedAt: start)
        let planned = [60, 30]
        #expect(RidePlanEnd.paused(running, planned: planned, skips: [], at: start.addingTimeInterval(89)) == nil)
        // Noticed ten minutes late with the screen locked: still 90 s ridden.
        let late = try #require(
            RidePlanEnd.paused(running, planned: planned, skips: [], at: start.addingTimeInterval(690))
        )
        #expect(!late.isRunning)
        #expect(late.pausedByHand)
        #expect(late.elapsed(at: start.addingTimeInterval(700)) == 90)
        // A skip ends the last segment early.
        let skipped = try #require(
            RidePlanEnd.paused(running, planned: planned, skips: [70], at: start.addingTimeInterval(75))
        )
        #expect(skipped.elapsed(at: start.addingTimeInterval(80)) == 70)
        #expect(RidePlanEnd.paused(running, planned: [], skips: [], at: start.addingTimeInterval(500)) == nil)
        #expect(RidePlanEnd.paused(late, planned: planned, skips: [], at: start.addingTimeInterval(800)) == nil)
        // Resumed after the end: it stops where it was resumed, the pauses don't overlap.
        let resumed = late.resumed(at: start.addingTimeInterval(900))
        let again = try #require(
            RidePlanEnd.paused(resumed, planned: planned, skips: [], at: start.addingTimeInterval(905))
        )
        #expect(again.elapsed(at: start.addingTimeInterval(910)) == 90)
        #expect(again.pauses.last?.start == start.addingTimeInterval(900))
    }
}

/// Review R-8: a ride picked up at launch stops at its last sign of life and runs on only when
/// the rider pedals.
@Suite("RidePickUp")
struct RidePickUpTests {
    @Test("Healed to the last sign of life, resumed on pedalling within the wait, else let go")
    func sr_8b27212f_ak_vbt5_pickUp() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let day = UUID()
        let running = ActiveWorkoutState.running(dayId: day, startedAt: start)
        // Ended by iOS around minute 20, relaunched at minute 21.
        let launch = start.addingTimeInterval(1_260)
        let healed = RidePickUp.healed(running, lastSeenRunning: start.addingTimeInterval(1_200), now: launch)
        #expect(!healed.isRunning)
        #expect(!healed.pausedByHand)
        #expect(healed.elapsed(at: launch) == 1_200)

        let waiting = RidePickUp.Phase.waiting(until: launch.addingTimeInterval(RidePickUp.wait))
        #expect(RidePickUp.next(stored: healed, dayID: day, phase: waiting, isPedalling: false, now: launch) == .wait)
        let pedalling = launch.addingTimeInterval(5)
        guard case .resume(let resumed) = RidePickUp.next(
            stored: healed, dayID: day, phase: waiting, isPedalling: true, now: pedalling
        ) else {
            Issue.record("expected a resume")
            return
        }
        // The minute in between counts as a pause.
        #expect(resumed.elapsed(at: pedalling.addingTimeInterval(10)) == 1_210)
        #expect(RidePickUp.next(stored: resumed, dayID: day, phase: .riding, isPedalling: false, now: pedalling)
            == .follow(resumed))

        // No pedalling within the wait, a pause by anyone while riding, another day: let go.
        let late = launch.addingTimeInterval(RidePickUp.wait)
        #expect(RidePickUp.next(stored: healed, dayID: day, phase: waiting, isPedalling: true, now: late) == .end)
        #expect(RidePickUp.next(stored: healed, dayID: day, phase: .riding, isPedalling: true, now: pedalling) == .end)
        let byHand = resumed.paused(at: pedalling.addingTimeInterval(30), byHand: true)
        #expect(RidePickUp.next(stored: byHand, dayID: day, phase: waiting, isPedalling: true, now: pedalling) == .end)
        #expect(RidePickUp.next(stored: healed, dayID: UUID(), phase: waiting, isPedalling: true, now: launch) == .end)
        #expect(RidePickUp.next(stored: nil, dayID: day, phase: waiting, isPedalling: true, now: launch) == .end)
    }
}
