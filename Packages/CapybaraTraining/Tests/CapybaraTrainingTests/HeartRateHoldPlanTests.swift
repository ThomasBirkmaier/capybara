import Testing
import Foundation
@testable import CapybaraTraining

/// Issue #936: a heart-rate hold segment in a plan (the template rules), worked out at the start,
/// and what the ride day and the live ride say about it.
@Suite("HeartRateHold plan")
@MainActor
struct HeartRateHoldPlanTests {

    typealias Validator = InterchangePlanValidatorTests

    /// Warm-up, 40 minutes holding 76–81 % LTHR from 65–70 % FTP, cool-down.
    static let zone2 = RideTemplate(
        id: "custom-z2", name: "Endurance 60 · Z2", category: .endurance,
        segments: [
            .init("Warm-up", seconds: 600, power: RelativePowerTarget(.threshold, 50, 65)),
            .init(
                "Endurance", seconds: 2_400, power: RelativePowerTarget(.threshold, 65, 70),
                cadence: .init(85, 90), heartRatePercent: .init(76, 81), heartRateReference: .thresholdHeartRate,
                heartRateHold: true
            ),
            .init("Cool-down", seconds: 600, power: RelativePowerTarget(.threshold, 45, 55))
        ]
    )

    static let profile = PowerProfile(thresholdWatts: 190, maxHeartRate: 183, thresholdHeartRate: 163)

    static var library: InterchangePlanLibrary {
        var library = Validator.library
        library.powerProfile = profile
        return library
    }

    static func issues(
        _ change: (inout RideTemplate.Segment) -> Void, library: InterchangePlanLibrary = library
    ) throws -> (errors: Set<InterchangePlanIssue.Code>, warnings: Set<InterchangePlanIssue.Code>) {
        var plan = try Validator.fixture()
        var template = zone2
        change(&template.segments[1])
        plan.rideTemplates = [template]
        let result = Validator.validate(plan, library: library)
        return (Set(result.errors.map(\.code)), Set(result.warnings.map(\.code)))
    }

    // MARK: - Plan rules

    @Test("A hold segment against the LTHR, from at most 75 % FTP, for 40 minutes is accepted and kept")
    func sr_9f65b438_ak_tg3f_accepted() throws {
        let result = try Self.issues { _ in }
        #expect(result.errors.isEmpty)
        #expect(result.warnings.isEmpty)
        // Stored in the library (JSON) and read back, the mark stays; the plan's own key reads too.
        let stored = try JSONDecoder().decode(RideTemplate.self, from: JSONEncoder().encode(Self.zone2))
        #expect(stored.segments[1].heartRateHold == true)
        #expect(stored == Self.zone2)
        let written = #"{"name":"Z2","seconds":2400,"power":{"reference":"threshold","lowerPercent":65,"upperPercent":70},"#
            + #""heartRatePercent":{"lower":76,"upper":81},"heartRateReference":"thresholdHeartRate","heartRateHold":true}"#
        let segment = try JSONDecoder().decode(RideTemplate.Segment.self, from: Data(written.utf8))
        #expect(segment.heartRateHold == true)
        #expect(segment.mode == .erg)
    }

    @Test("Refused without a heart-rate target of the LTHR")
    func sr_9f65b438_ak_nps8_needsThresholdHeartRate() throws {
        #expect(try Self.issues { $0.heartRatePercent = nil; $0.heartRateReference = nil }.errors == [.invalidRideTemplate])
        #expect(try Self.issues { $0.heartRateReference = nil }.errors == [.invalidRideTemplate])
        #expect(try Self.issues { $0.heartRateReference = .maxHeartRate }.errors == [.invalidRideTemplate])
    }

    @Test("Refused free, without power, against another value or above 75 % FTP")
    func sr_9f65b438_ak_h072_needsAnEasyStartTarget() throws {
        #expect(try Self.issues { $0.mode = .free }.errors == [.invalidRideTemplate])
        #expect(try Self.issues { $0.mode = .free; $0.power = nil }.errors == [.invalidRideTemplate])
        #expect(try Self.issues { $0.power = RelativePowerTarget(.map, 50, 55) }.errors == [.invalidRideTemplate])
        #expect(try Self.issues { $0.power = RelativePowerTarget(.threshold, 70, 76) }.errors == [.invalidRideTemplate])
        #expect(try Self.issues { $0.power = RelativePowerTarget(.threshold, 70, 75) }.errors.isEmpty)
    }

    @Test("Refused under 20 minutes or above 94 % of the LTHR")
    func sr_9f65b438_ak_zmwv_lengthAndBand() throws {
        #expect(try Self.issues { $0.seconds = 1_199 }.errors == [.invalidRideTemplate])
        #expect(try Self.issues { $0.seconds = 1_200 }.errors.isEmpty)
        #expect(try Self.issues { $0.heartRatePercent = .init(88, 95) }.errors == [.invalidRideTemplate])
        #expect(try Self.issues { $0.heartRatePercent = .init(88, 94) }.errors.isEmpty)
    }

    @Test("Refused in a ride written in watts")
    func sr_9f65b438_ak_gdsb_notInWattPlans() throws {
        var plan = try Validator.fixture()
        var day = Validator.ride(daysAfterStart: 5, plan: plan)
        var session = try #require(day.cycling)
        session.segments[1].heartRate = [124, 132]
        session.segments[1].heartRateHold = true
        day.cycling = session
        plan.weeks[0].days.append(day)
        #expect(Validator.errorCodes(plan) == [.invalidRide])
        session.segments[1].heartRateHold = false
        day.cycling = session
        plan.weeks[0].days[plan.weeks[0].days.count - 1] = day
        #expect(Validator.errorCodes(plan).isEmpty)
    }

    @Test("A mark set to false counts as none")
    func sr_9f65b438_ak_zj2q_falseIsNone() throws {
        let result = try Self.issues { $0.heartRateHold = false; $0.seconds = 600; $0.heartRateReference = nil }
        #expect(result.errors.isEmpty)
        let written = #"{"name":"Spin","seconds":600,"heartRateHold":false}"#
        let segment = try JSONDecoder().decode(RideTemplate.Segment.self, from: Data(written.utf8))
        #expect(segment.heartRateHold == nil)
        #expect(RideSegment(name: "Spin", seconds: 600, mode: .free, heartRateHold: false).heartRateHold == nil)
    }

    @Test("Without an LTHR in the export the plan warns")
    func sr_9f65b438_ak_dq97_warnsWithoutThreshold() throws {
        var library = Self.library
        library.powerProfile = PowerProfile(thresholdWatts: 190, maxHeartRate: 183)
        let result = try Self.issues({ _ in }, library: library)
        #expect(result.errors.isEmpty)
        #expect(result.warnings == [.rideHoldWithoutThreshold])
    }

    // MARK: - At the start

    @Test("76–81 % of an LTHR of 163 becomes 124–132 bpm and keeps the mark")
    func sr_ace066d5_ak_wk4s_band() throws {
        let resolved = Self.zone2.resolve(profile: Self.profile)
        let hold = resolved.segments[1]
        #expect(hold.heartRate == .init(124, 132))
        #expect(hold.heartRateHold == true)
        #expect(hold.holdsHeartRate)
        #expect(hold.mode == .erg)
        #expect(!resolved.segments[0].holdsHeartRate)
        #expect(resolved.unheld.isEmpty)
    }

    @Test("A band narrower than 8 bpm is widened around its middle")
    func sr_ace066d5_ak_mmd0_widened() throws {
        var template = Self.zone2
        template.segments[1].heartRatePercent = .init(78, 80) // 127–130 bpm
        let band = try #require(template.resolve(profile: Self.profile).segments[1].heartRate)
        #expect(band == .init(124.5, 132.5))
        #expect(HeartRateHold.widenedBand(.init(120, 130)) == .init(120, 130))
        // Only a hold segment is widened.
        template.segments[1].heartRateHold = nil
        #expect(template.resolve(profile: Self.profile).segments[1].heartRate == .init(127, 130))
    }

    @Test("The start target is the middle of the range, rounded to 5 W")
    func sr_ace066d5_ak_kb6q_startTarget() throws {
        var template = Self.zone2
        template.segments[1].power = RelativePowerTarget(.threshold, 65, 67) // 123.5–127.3 → 125–125 W
        #expect(template.resolve(profile: Self.profile).segments[1].ergTarget == 125)
        template.segments[1].power = RelativePowerTarget(.threshold, 60, 65) // 115–125 W
        #expect(template.resolve(profile: Self.profile).segments[1].ergTarget == 120)
        template.segments[1].power = RelativePowerTarget(.threshold, 60, 63) // 115–120 W, middle 117.5
        #expect(template.resolve(profile: Self.profile).segments[1].ergTarget == 120)
    }

    @Test("Without an LTHR the segment rides as plain ERG and the preview names it")
    func sr_ace066d5_ak_cv95_withoutThreshold() throws {
        let resolved = Self.zone2.resolve(profile: PowerProfile(thresholdWatts: 190, maxHeartRate: 183))
        let segment = resolved.segments[1]
        #expect(segment.heartRate == nil)
        #expect(!segment.holdsHeartRate)
        #expect(segment.mode == .erg)
        #expect(resolved.unheld == [1])
        #expect(!HeartRateHold.applies(to: segment, mode: .erg, profile: Self.profile, memory: .init()))
        // Without an FTP there are no watts to start from: no hold either, and the preview names it.
        let withoutWatts = Self.zone2.resolve(profile: PowerProfile(maxHeartRate: 183, thresholdHeartRate: 163))
        #expect(!withoutWatts.segments[1].holdsHeartRate)
        #expect(withoutWatts.segments[1].heartRateHold == nil)
        #expect(withoutWatts.unheld == [1])
    }

    // MARK: - What the athlete sees

    @Test("The day names the hold's minutes, its band in % LTHR and bpm, and its start target")
    func sr_8eb30b0d_ak_ff35_onTheDay() throws {
        let segments = Self.zone2.resolve(profile: Self.profile).segments
        #expect(HeartRateHold.holdSeconds(segments) == 2_400)
        let hold = segments[1]
        let band = try #require(hold.heartRate)
        #expect(HeartRateHold.percentOfThreshold(band, profile: Self.profile) == .init(76, 81))
        #expect(HeartRateHold.percentOfThreshold(band, profile: PowerProfile(thresholdWatts: 190)) == nil)
        #expect(hold.ergTarget == 130) // 65–70 % of 190 W = 125–135 W
        #expect(HeartRateHold.holdSeconds(Self.zone2.resolve(profile: PowerProfile(thresholdWatts: 190)).segments) == 0)
    }

    @Test("The first 8 minutes name the band and the minute the hold starts")
    func sr_8eb30b0d_ak_hsh0_settling() {
        let samples = HeartRateHoldTests.steady(120, seconds: 200)
        let status = HeartRateHold.status(
            at: HeartRateHoldTests.position(samples), samples: samples, profile: HeartRateHoldTests.profile,
            changes: [], memory: .init()
        )
        #expect(status == .settling(fromMinute: 8))
    }

    @Test("A running hold names where the heart rate is and the target; after a step, the step")
    func sr_8eb30b0d_ak_ng52_holding() {
        let profile = HeartRateHoldTests.profile
        func status(_ samples: RideSamples, _ changes: [RideFormChange] = []) -> HeartRateHold.Status? {
            HeartRateHold.status(
                at: HeartRateHoldTests.position(samples), samples: samples, profile: profile, changes: changes,
                memory: .init()
            )
        }
        #expect(status(HeartRateHoldTests.steady(128)) == .holding(placement: .inside, target: 125))
        #expect(status(HeartRateHoldTests.steady(120)) == .holding(placement: .below, target: 125))
        #expect(status(HeartRateHoldTests.steady(135)) == .holding(placement: .above, target: 125))
        // A step at 680 to 120 W: for 60 s it is named, with the heart rate it answered.
        let stepped = HeartRateHoldTests.steady(134)
        let step = [HeartRateHoldTests.step(-5, at: 680)]
        #expect(status(stepped, step) == .stepped(watts: -5, target: 120, predicted: 134))
        let later = HeartRateHoldTests.steady(130, watts: 120, seconds: 740)
        #expect(status(later, step) == .holding(placement: .inside, target: 120))
    }

    @Test("A pause, the floor or the hold switched off")
    func sr_8eb30b0d_ak_jyfb_waitingFloorOff() {
        let profile = HeartRateHoldTests.profile
        var power = Array(repeating: Optional(125), count: 700)
        power[690] = 0
        let paused = HeartRateHoldTests.recording(power: power, heartRate: Array(repeating: 125, count: 700))
        let position = HeartRateHoldTests.position(paused)
        #expect(HeartRateHold.status(
            at: position, samples: paused, profile: profile, changes: [], memory: .init()
        ) == .waiting)
        let steady = HeartRateHoldTests.steady(128)
        #expect(HeartRateHold.status(
            at: HeartRateHoldTests.position(steady), samples: steady, profile: profile, changes: [],
            memory: .init(quietUntilSecond: 720)
        ) == .waiting)
        let floor = [HeartRateHoldTests.step(-30, at: 100)]
        #expect(HeartRateHold.status(
            at: HeartRateHoldTests.position(steady), samples: steady, profile: profile, changes: floor,
            memory: .init(floorNoticeShown: true)
        ) == .atFloor(target: 95))
        #expect(HeartRateHold.status(
            at: HeartRateHoldTests.position(steady), samples: steady, profile: profile, changes: [],
            memory: .init(isOff: true)
        ) == nil)
    }
}
