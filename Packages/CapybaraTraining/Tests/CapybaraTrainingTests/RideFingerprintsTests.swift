import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Performance review H3: the stored fingerprint of an imported ride is made in the background,
/// dropped with its series, and read in place of the series with the same results.
@Suite("RideFingerprints")
@MainActor
struct RideFingerprintsTests {
    private let start = Date(timeIntervalSince1970: 1_790_000_000)

    /// 30 minutes with smart-recording gaps in power, a heart-rate drop-out and, if `route`, a
    /// route east.
    private func seriesData(route: Bool = true, offset: Int = 0) throws -> Data {
        let points = (0..<1_800).map { second -> ActivityPoint in
            let power = second % 7 == 0 ? nil : 140 + offset + (second / 90) * 9 + (second % 11)
            let heartRate = (300..<310).contains(second) ? nil : 115 + second / 40
            return ActivityPoint(
                time: start.addingTimeInterval(TimeInterval(second)),
                latitude: route ? 48.0 : nil, longitude: route ? 11.0 + Double(second) * 0.0001 : nil,
                distance: Double(second) * 8, heartRate: heartRate, power: power
            )
        }
        return try ActivitySeries(points: points, start: start).encoded()
    }

    private func ride(_ data: Data?, sport: ActivitySport = .ride, in context: ModelContext) -> ExternalActivity {
        let activity = ExternalActivity()
        activity.sport = sport
        activity.startDate = start
        activity.distanceMeters = 14_400
        activity.replaceSeries(data)
        context.insert(activity)
        return activity
    }

    private func makeAll(in context: ModelContext) throws -> Int {
        let jobs = try RideFingerprints.pending(in: context, limit: 10)
        return try RideFingerprints.store(RideFingerprints.make(jobs), from: jobs, in: context)
    }

    @Test("Pending finds imported rides with a series and without a fingerprint, once")
    func sr_a9c8703d_ak_vbd8_pendingAndStore() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let outdoor = ride(try seriesData(), in: context)
        let indoor = ride(try seriesData(route: false), sport: .indoorRide, in: context)
        _ = ride(nil, in: context)
        _ = ride(try seriesData(), sport: .run, in: context)

        #expect(Set(try RideFingerprints.pending(in: context, limit: 10).map(\.id)) == [outdoor.id, indoor.id])
        #expect(try makeAll(in: context) == 2)
        #expect(outdoor.fingerprint != nil)
        #expect(indoor.fingerprint != nil)
        #expect(try RideFingerprints.pending(in: context, limit: 10).isEmpty)
    }

    @Test("A new series drops the fingerprint, and one made from the old series isn't stored")
    func sr_a9c8703d_ak_vbd8_replacedSeries() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let activity = ride(try seriesData(), in: context)
        let jobs = try RideFingerprints.pending(in: context, limit: 10)
        let results = RideFingerprints.make(jobs)

        activity.replaceSeries(try seriesData(offset: 30))
        #expect(try RideFingerprints.store(results, from: jobs, in: context) == 0)
        #expect(activity.fingerprint == nil)

        #expect(try makeAll(in: context) == 1)
        let fingerprint = try #require(activity.fingerprint)
        activity.replaceSeries(try seriesData())
        #expect(activity.fingerprint == nil)
        #expect(fingerprint.fiveMinutes != nil)
    }

    @Test("A fingerprint made with older rules is still read, and made again")
    func sr_a9c8703d_ak_vbd8_olderVersion() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let activity = ride(try seriesData(), in: context)
        #expect(try makeAll(in: context) == 1)
        var old = try #require(activity.fingerprint)
        old.version = 1
        old.steady = nil
        activity.fingerprintData = old.encoded()
        #expect(activity.fingerprint?.isCurrent == false)
        #expect(activity.fingerprint?.twentyMinutes == old.twentyMinutes)
        #expect(try makeAll(in: context) == 1)
        #expect(activity.fingerprint?.isCurrent == true)
        #expect(activity.fingerprint?.steady != nil)
    }

    @Test("An undecodable series gets an empty fingerprint and isn't tried again")
    func sr_a9c8703d_ak_vbd8_undecodableSeries() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let activity = ride(Data([9, 9, 9]), in: context)
        #expect(try makeAll(in: context) == 1)
        #expect(activity.fingerprint == RideFingerprint())
        #expect(try RideFingerprints.pending(in: context, limit: 10).isEmpty)
    }

    @Test("Figures, time in zones and the workout check read the same from the fingerprint")
    func sr_a9c8703d_ak_vbd8_readersAgree() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let outdoor = ride(try seriesData(), in: context)
        let noRoute = ride(try seriesData(route: false), in: context)

        var profile = PowerProfile()
        profile.setValue(230, for: .threshold)
        profile.setValue(185, for: .maxHeartRate)
        let series = try #require(outdoor.series)
        let before = RideFigureCache.figures(
            power: ActivityAnalysis.filled(series.power), heartRate: ActivityAnalysis.filled(series.heartRate)
        )
        let powerZones = TrainingZones.powerIntensityZones(profile: profile)
        let heartRateZones = TrainingZones.heartRateIntensityZones(profile: profile)
        let intensityBefore = TrainingTime.intensity(
            seconds: 1_800, power: ActivityAnalysis.filled(series.power),
            heartRate: ActivityAnalysis.filled(series.heartRate),
            powerZones: powerZones, heartRateZones: heartRateZones
        )
        let workoutBefore = [RideHistory.isWorkoutRide(outdoor), RideHistory.isWorkoutRide(noRoute)]

        #expect(try makeAll(in: context) == 2)
        #expect(RideFigureCache.figures(of: outdoor) == before)
        let fingerprint = try #require(outdoor.fingerprint)
        #expect(
            TrainingTime.intensity(
                seconds: 1_800, power: fingerprint.power, heartRate: fingerprint.heartRate,
                powerZones: powerZones, heartRateZones: heartRateZones
            ) == intensityBefore
        )
        #expect([RideHistory.isWorkoutRide(outdoor), RideHistory.isWorkoutRide(noRoute)] == workoutBefore)
        #expect(workoutBefore == [false, true])
    }
}
