import Testing
import Foundation
@testable import CapybaraTraining

/// The power profile, the day's form and the zones (issue #462).
@Suite("PowerProfile")
struct PowerProfileTests {

    private let profile = PowerProfile(
        sprintWatts: 1000, anaerobicWatts: 500, mapWatts: 340, thresholdWatts: 275, maxHeartRate: 186
    )

    // MARK: - Resolution

    @Test("A relative target resolves to watts rounded to 5 W")
    func sr_36fa9862_ak_mn36_resolvesRoundedToFive() throws {
        let range = try #require(profile.resolve(RelativePowerTarget(.threshold, 92, 98)))
        // 253 → 255, 269.5 → 270
        #expect(range.lower == 255)
        #expect(range.upper == 270)
    }

    @Test("A target on another value uses that value")
    func sr_36fa9862_ak_mn36_resolvesAgainstItsReference() throws {
        let range = try #require(profile.resolve(RelativePowerTarget(.map, 100, 105)))
        #expect(range.lower == 340)
        #expect(range.upper == 355) // 357 → 355
    }

    @Test("Without the reference value there is no power target")
    func sr_36fa9862_ak_mn36_missingReferenceResolvesToNil() {
        let partial = PowerProfile(thresholdWatts: 250)
        #expect(partial.resolve(RelativePowerTarget(.map, 100, 105)) == nil)
        #expect(PowerProfile(mapWatts: 0).resolve(RelativePowerTarget(.map, 100, 105)) == nil)
    }

    @Test("Overall and single scaling multiply, rounding comes last")
    func sr_36fa9862_ak_mn36_scalingMultiplies() throws {
        var scaling = DailyScaling()
        scaling.setOverall(5)
        scaling.setPercent(3, for: .map)
        // 340 × 1.05 × 1.03 = 367.71
        #expect(abs((profile.scaledWatts(for: .map, scaling: scaling) ?? 0) - 367.71) < 0.001)
        let range = try #require(profile.resolve(RelativePowerTarget(.map, 100, 100), scaling: scaling))
        #expect(range.lower == 370)
        // Threshold only gets the overall 5 %: 275 × 1.05 = 288.75 → 290
        let threshold = try #require(profile.resolve(RelativePowerTarget(.threshold, 100, 100), scaling: scaling))
        #expect(threshold.lower == 290)
    }

    @Test("Scaling percentages are clamped to ±10 %")
    func sr_36fa9862_ak_fpmy_scalingClamps() {
        var scaling = DailyScaling()
        scaling.setOverall(25)
        scaling.setPercent(-30, for: .sprint)
        #expect(scaling.overallPercent == 10)
        #expect(scaling.sprintPercent == -10)
        #expect(!scaling.isNeutral)
        #expect(DailyScaling().isNeutral)
    }

    @Test("Heart-rate targets resolve from the maximum heart rate")
    func sr_36fa9862_ak_mn36_heartRateResolves() throws {
        let range = try #require(profile.resolveHeartRate(lowerPercent: 70, upperPercent: 80))
        #expect(range.lower == 130) // 130.2
        #expect(range.upper == 149) // 148.8
        #expect(PowerProfile(thresholdWatts: 250).resolveHeartRate(lowerPercent: 70, upperPercent: 80) == nil)
    }

    @Test("The profile is complete only with all four values")
    func sr_36fa9862_ak_dd18_completeness() {
        #expect(profile.isComplete)
        #expect(!PowerProfile(sprintWatts: 1000, anaerobicWatts: 500, mapWatts: 340).isComplete)
    }

    @Test("Profile and scaling decode tolerantly from partial JSON")
    func sr_36fa9862_ak_dd18_tolerantDecoding() throws {
        let decodedProfile = try JSONDecoder().decode(PowerProfile.self, from: Data(#"{"thresholdWatts":260}"#.utf8))
        #expect(decodedProfile.watts(for: .threshold) == 260)
        #expect(decodedProfile.maxHeartRate == nil)
        let scaling = try JSONDecoder().decode(DailyScaling.self, from: Data(#"{"overallPercent":-3}"#.utf8))
        #expect(scaling.overallPercent == -3)
        #expect(scaling.mapPercent == 0)
    }

    // MARK: - Absolute rides

    @Test("Absolute segments take only the overall percentage, and stay as written at 0 %")
    func sr_36fa9862_ak_fpmy_absoluteScaling() {
        let segments = [
            RideSegment(name: "Work", seconds: 480, mode: .erg, power: TargetCorridor.Range(252, 266), ergWatts: 258,
                        cadence: TargetCorridor.Range(85, 95), heartRate: TargetCorridor.Range(150, 165)),
            RideSegment(name: "Easy", seconds: 120, mode: .free)
        ]
        var scaling = DailyScaling()
        scaling.setPercent(5, for: .threshold)
        #expect(AppliedRideScaling(profile: nil, scaling: scaling).applyToAbsolute(segments) == segments)

        scaling.setOverall(-5)
        let scaled = AppliedRideScaling(profile: nil, scaling: scaling).applyToAbsolute(segments)
        #expect(scaled[0].power == TargetCorridor.Range(240, 255)) // 239.4 → 240, 252.7 → 255
        #expect(scaled[0].ergWatts == 245) // 245.1
        #expect(scaled[0].cadence == segments[0].cadence)
        #expect(scaled[0].heartRate == segments[0].heartRate)
        #expect(scaled[1] == segments[1])
    }

    // MARK: - Zones

    @Test("Power zones from FTP with lower-inclusive bounds")
    func sr_36fa9862_ak_yfdm_powerZones() throws {
        let ftp = PowerProfile(thresholdWatts: 200)
        let cases: [(Double, Int)] = [
            (0, 1), (109, 1), (110, 2), (149, 2), (150, 3), (179, 3), (180, 4), (209, 4), (210, 5), (239, 5),
            (240, 6), (900, 6)
        ]
        for (watts, zone) in cases {
            #expect(TrainingZones.powerZone(for: watts, profile: ftp)?.number == zone, "\(watts) W")
        }
        let zones = TrainingZones.zones(.power, reference: 200)
        #expect(zones.count == 6)
        #expect(zones[3].lower == 180)
        #expect(zones[3].upper == 210)
        #expect(zones[5].upper == nil)
    }

    @Test("Heart-rate zones from the maximum heart rate")
    func sr_36fa9862_ak_yfdm_heartRateZones() throws {
        let hr = PowerProfile(maxHeartRate: 200)
        let cases: [(Double, Int)] = [(100, 1), (119, 1), (120, 2), (140, 3), (160, 4), (179, 4), (180, 5), (205, 5)]
        for (bpm, zone) in cases {
            #expect(TrainingZones.heartRateZone(for: bpm, profile: hr)?.number == zone, "\(bpm) bpm")
        }
        #expect(TrainingZones.zones(.heartRate, reference: 200).count == 5)
    }

    @Test("No profile, no zones")
    func sr_36fa9862_ak_yfdm_missingProfile() {
        #expect(TrainingZones.powerZone(for: 200, profile: nil) == nil)
        #expect(TrainingZones.heartRateZone(for: 150, profile: PowerProfile(thresholdWatts: 250)) == nil)
        #expect(TrainingZones.zones(.power, reference: 0).isEmpty)
        #expect(TrainingZones.zone(for: -1, .power, reference: 200) == nil)
    }

    @Test("Zone number from % FTP")
    func sr_36fa9862_ak_yfdm_zoneNumberFromPercent() {
        #expect(TrainingZones.powerZoneNumber(forPercentOfFTP: 50) == 1)
        #expect(TrainingZones.powerZoneNumber(forPercentOfFTP: 55) == 2)
        #expect(TrainingZones.powerZoneNumber(forPercentOfFTP: 95) == 4)
        #expect(TrainingZones.powerZoneNumber(forPercentOfFTP: 105) == 5)
        #expect(TrainingZones.powerZoneNumber(forPercentOfFTP: 150) == 6)
    }
}
