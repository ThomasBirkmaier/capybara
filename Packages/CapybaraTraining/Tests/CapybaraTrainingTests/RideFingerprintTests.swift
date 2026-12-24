import Testing
import Foundation
@testable import CapybaraTraining

/// Performance review H3: a ride's stored fingerprint says what decoding its series says.
@Suite("RideFingerprint")
struct RideFingerprintTests {
    private let start = Date(timeIntervalSince1970: 1_790_000_000)

    /// 40 minutes: power climbing in steps with a few short and one long gap, heart rate with a
    /// drop-out, a route east and back.
    private func series() -> ActivitySeries {
        let points = (0..<2_400).map { second -> ActivityPoint in
            let shortGap = second % 97 == 0
            let longGap = (1_000..<1_030).contains(second)
            let power = shortGap || longGap ? nil : 150 + (second / 120) * 7 + (second % 13)
            let heartRate = (600..<612).contains(second) ? nil : 120 + second / 60
            let east = second < 1_200 ? Double(second) : Double(2_400 - second)
            return ActivityPoint(
                time: start.addingTimeInterval(TimeInterval(second)),
                latitude: 48.0, longitude: 11.0 + east * 0.0001, distance: Double(second) * 8,
                heartRate: heartRate, power: power
            )
        }
        return ActivitySeries(points: points, start: start)
    }

    @Test("Bests, normalized power and work match the activity page")
    func sr_a9c8703d_ak_bh7j_figuresMatchTheSummary() {
        let series = series()
        let fingerprint = RideFingerprint(series: series, distanceMeters: nil)
        let summary = ActivityAnalysis.summarize(figures: ActivityAnalysis.Figures(), series: series, profile: nil)
        #expect(fingerprint.bests == ActivityAnalysis.bests(series))
        #expect(fingerprint.bests == summary.bests)
        #expect(fingerprint.normalizedPower == summary.normalizedPower)
        #expect(fingerprint.kilojoules == summary.kilojoules)
    }

    @Test("Time in zones from the histograms equals the series' for any profile")
    func sr_a9c8703d_ak_bh7j_zonesForAnyProfile() {
        let series = series()
        let fingerprint = RideFingerprint(series: series, distanceMeters: nil)
        let power = ActivityAnalysis.filled(series.power)
        let heartRate = ActivityAnalysis.filled(series.heartRate)
        for ftp in [180, 233, 301] {
            var profile = PowerProfile()
            profile.setValue(ftp, for: .threshold)
            profile.setValue(185, for: .maxHeartRate)
            let powerZones = TrainingZones.powerZones(profile: profile)
            let heartRateZones = TrainingZones.heartRateZones(profile: profile)
            #expect(fingerprint.power.zoneSeconds(zones: powerZones) == RideAnalysis.zoneSeconds(power, zones: powerZones))
            #expect(
                fingerprint.heartRate.zoneSeconds(zones: heartRateZones)
                    == RideAnalysis.zoneSeconds(heartRate, zones: heartRateZones)
            )
        }
        #expect(fingerprint.power.totalSeconds == power.compactMap { $0 }.count)
    }

    @Test("The route key and the 20-minute heart rate match the comparisons and the timeline")
    func sr_a9c8703d_ak_bh7j_routeAndHeartRate() throws {
        let series = series()
        let fingerprint = RideFingerprint(series: series, distanceMeters: nil)
        var expected = try #require(ActivityComparisons.routeKey(series, distanceMeters: ActivityAnalysis.lastDistance(series)))
        // The stored key keeps start, halfway point and distance; the track (issue #861) is only
        // worked out where rides are compared.
        expected.track = []
        #expect(fingerprint.routeKey == expected)
        let heartRate = ActivityAnalysis.filled(series.heartRate)
        #expect(fingerprint.twentyMinuteHeartRate == RideBests.bestMean(heartRate.map { $0 ?? 0 }, window: 1_200))
        #expect(fingerprint.maxHeartRate == RideBests.heldMaximum(heartRate, seconds: RideBests.heartRateHold))
        #expect(fingerprint.steady == SteadySegments.find(power: ActivityAnalysis.filled(series.power), heartRate: heartRate))
    }

    @Test("Without power or heart rate the figures stay empty")
    func sr_a9c8703d_ak_bh7j_emptyRide() {
        let fingerprint = RideFingerprint(power: [nil, nil], heartRate: [])
        #expect(fingerprint.normalizedPower == nil)
        #expect(fingerprint.kilojoules == nil)
        #expect(fingerprint.bests.isEmpty)
        #expect(fingerprint.twentyMinuteHeartRate == nil)
        #expect(fingerprint.power.isEmpty)
        #expect(fingerprint.routeKey == nil)
    }

    @Test("Stored and read back; another version reads as missing")
    func sr_a9c8703d_ak_vbd8_storing() throws {
        let fingerprint = RideFingerprint(series: series(), distanceMeters: 19_200)
        let data = try #require(fingerprint.encoded())
        #expect(RideFingerprint(data: data) == fingerprint)
        var old = fingerprint
        old.version = RideFingerprint.oldestReadableVersion - 1
        #expect(RideFingerprint(data: try #require(old.encoded())) == nil)
        var newer = fingerprint
        newer.version = RideFingerprint.currentVersion + 1
        #expect(RideFingerprint(data: try #require(newer.encoded())) == nil)
        // Issue #712: a version 1 fingerprint is read, without steady segments, until it is made again.
        var first = fingerprint
        first.version = 1
        first.steady = nil
        let firstData = try #require(first.encoded())
        let read = try #require(RideFingerprint(data: firstData))
        #expect(read.twentyMinutes == fingerprint.twentyMinutes)
        #expect(read.steady == nil)
        #expect(!read.isCurrent)
        #expect(RideFingerprint(data: Data("{}".utf8)) == nil)
    }

    /// Code review E5: the check of every imported ride at launch reads the version from the end
    /// of the blob instead of decoding it, and gives the answer the decoded fingerprint gives.
    @Test("A current blob is recognised without decoding, an older one is not current")
    func sr_a9c8703d_ak_vbd8_currentWithoutDecoding() throws {
        let fingerprint = RideFingerprint(series: series(), distanceMeters: 19_200)
        let data = try #require(fingerprint.encoded())
        #expect(String(decoding: data.suffix(12), as: UTF8.self) == "\"version\":\(RideFingerprint.currentVersion)}")
        #expect(RideFingerprint.isCurrent(data: data))
        #expect(RideFingerprint.isCurrent(data: try #require(RideFingerprint().encoded())))
        var first = fingerprint
        first.version = 1
        #expect(!RideFingerprint.isCurrent(data: try #require(first.encoded())))
        var newer = fingerprint
        newer.version = RideFingerprint.currentVersion + 1
        #expect(!RideFingerprint.isCurrent(data: try #require(newer.encoded())))
        #expect(!RideFingerprint.isCurrent(data: Data("{}".utf8)))
    }
}
