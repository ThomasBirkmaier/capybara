import Foundation
import Testing
@testable import CapybaraTraining

/// Issue #702: the exported result of a ridden day is worked out once and kept, and worked out
/// anew as soon as anything it is made from differs. The counts hold because every test here
/// runs on the main actor without a suspension point, so no other test's exports fall in between.
@Suite("Ride export cache")
@MainActor
struct RideExportCacheTests {
    private static let start = Date(timeIntervalSince1970: 1_790_000_000)

    private static func samples(watts: Int, bpm: Int = 130, seconds: Int = 600) -> RideSamples {
        var samples = RideSamples()
        for second in 0..<seconds {
            samples.record(
                second: second, power: RideLiveReadings.Value(value: Double(watts), source: .trainer),
                cadence: nil, heartRate: RideLiveReadings.Value(value: Double(bpm), source: .strap)
            )
        }
        return samples
    }

    /// A ridden and recorded day: 10 minutes at 170 W.
    private static func riddenDay() -> TrainingDay {
        let day = TrainingDay()
        day.sessionType = .cycling
        day.rideSegments = [RideSegment(name: "Steady", seconds: 600, mode: .free, power: .init(160, 180))]
        day.rideSamples = samples(watts: 170)
        day.rideResult = RideResult(
            source: .trainer, startedAt: start, finishedAt: start.addingTimeInterval(600), durationSeconds: 600,
            avgPower: 170, avgHeartRate: 130, segments: [RideResult.Segment(index: 0, seconds: 600, skipped: false)]
        )
        day.status = .completed
        return day
    }

    private static func exported(_ day: TrainingDay) throws -> InterchangeCyclingSession.Result {
        try #require(InterchangeRidePlan.plan(of: day)?.result)
    }

    @Test("An unchanged ride is worked out once, however often it is exported")
    func sr_a9c8703d_ak_jt03_unchangedRide() throws {
        let day = Self.riddenDay()
        let before = RideExportCache.computeCount
        let first = try Self.exported(day)
        #expect(first.samples?.power == [Int?](repeating: 170, count: 60))
        #expect(first.bests?.fiveMinutesWatts == 170)
        for _ in 0..<3 {
            let again = try Self.exported(day)
            #expect(again == first)
        }
        #expect(RideExportCache.computeCount == before + 1)
    }

    @Test("A new recording, feedback, a form change and a dropped recording are each worked out anew")
    func sr_a9c8703d_ak_jt03_changedRide() throws {
        let day = Self.riddenDay()
        let before = RideExportCache.computeCount
        let original = try Self.exported(day)
        #expect(original.samples?.power.first == 170)

        // The same result with another recording.
        day.rideSamples = Self.samples(watts: 200)
        let recorded = try Self.exported(day)
        #expect(recorded.samples?.power.first == 200)
        #expect(recorded.bests?.fiveMinutesWatts == 200)

        var result = try #require(day.rideResult)
        result.rpe = 8
        day.rideResult = result
        let rated = try Self.exported(day)
        #expect(rated.rpe == 8)

        day.rideFormChanges = [RideFormChange(segment: 0, second: 300, percent: -5)]
        let changed = try Self.exported(day)
        #expect(changed.formChanges == [.init(segmentIndex: 0, atSecond: 300, percent: -5)])

        day.rideSamples = nil
        let bare = try Self.exported(day)
        #expect(bare.samples == nil)
        #expect(bare.bests == nil)
        #expect(bare.rpe == 8)
        #expect(RideExportCache.computeCount == before + 5)
    }

    @Test("A reopened ride exports no result; finished again unchanged, the kept one counts")
    func sr_a9c8703d_ak_jt03_reopenedRide() throws {
        let day = Self.riddenDay()
        let first = try Self.exported(day)
        let before = RideExportCache.computeCount

        day.status = .planned
        let reopened = try #require(InterchangeRidePlan.plan(of: day))
        #expect(reopened.result == nil)
        #expect(reopened.resultKept == true)

        day.status = .completed
        let finishedAgain = try Self.exported(day)
        #expect(finishedAgain == first)
        #expect(RideExportCache.computeCount == before)
    }

    @Test("The same ride read into a new object, as after a restore, is not worked out again")
    func sr_a9c8703d_ak_jt03_restoredRide() throws {
        let day = Self.riddenDay()
        let first = try Self.exported(day)
        let before = RideExportCache.computeCount

        let restored = TrainingDay()
        restored.id = day.id
        restored.sessionType = .cycling
        restored.rideSegmentsData = day.rideSegmentsData
        restored.rideSamplesData = day.rideSamplesData
        restored.rideResultData = day.rideResultData
        restored.status = .completed
        let sameRide = try Self.exported(restored)
        #expect(sameRide == first)
        #expect(RideExportCache.computeCount == before)

        // A restore that brings another recording back for the same ride is worked out anew.
        restored.rideSamples = Self.samples(watts: 150)
        let otherRecording = try Self.exported(restored)
        #expect(otherRecording.samples?.power.first == 150)
        #expect(RideExportCache.computeCount == before + 1)
    }

    @Test("After a reset every ride is worked out again, to the same result")
    func sr_a9c8703d_ak_jt03_reset() throws {
        let day = Self.riddenDay()
        let first = try Self.exported(day)
        RideExportCache.reset()
        let before = RideExportCache.computeCount
        let again = try Self.exported(day)
        #expect(again == first)
        #expect(RideExportCache.computeCount == before + 1)
    }
}
