import Testing
import Foundation
@testable import CapybaraTraining

/// The start of every test ride; outside the suite so the ride builder needs no actor.
private let rpoRideStart = Date(timeIntervalSince1970: 1_797_000_000)

/// Issue #946: the RPO 1-12 test, its FTP, its checks and hints, and applying it.
@Suite("RecordPowerTest")
@MainActor
struct RecordPowerTestTests {

    private static let rideStart = rpoRideStart

    /// A test ride as the coach's template plans it: warm-up, "RPO 1", recovery, "RPO 12",
    /// cool-down. Each part is its power per second; `erg` marks seconds the trainer held.
    struct Ride {
        var warmUp: [Int?] = Array(repeating: 150, count: 300)
        var oneMinute: [Int?] = Array(repeating: 420, count: 60)
        var recovery: [Int?] = Array(repeating: 100, count: 1_200)
        var twelveMinutes: [Int?] = Array(repeating: 215, count: 720)
        var coolDown: [Int?] = Array(repeating: 120, count: 300)
        /// Heart rate per second of "RPO 12"; none when empty.
        var twelveHeartRate: [Int?] = []
        /// Seconds of the whole ride the trainer held an ERG target in, on top of the ERG segments.
        var extraErg: Set<Int> = []
        var names = ["Warm-up", "RPO 1", "Active recovery", "RPO 12", "Cool-down"]
        var oneMinuteMode = RideSegment.Mode.free
        var twelveMinuteSeconds = 720
        var skippedTwelve = false
        var pauses: [RideResult.Pause]?
        var powerSource: RideSensorSource? = .pedals

        var parts: [[Int?]] { [warmUp, oneMinute, recovery, twelveMinutes, coolDown] }

        var planned: [RideSegment] {
            let modes: [RideSegment.Mode] = [.erg, oneMinuteMode, .erg, .free, .erg]
            let seconds = [300, 60, 1_200, twelveMinuteSeconds, 300]
            return names.indices.map { RideSegment(name: names[$0], seconds: seconds[$0], mode: modes[$0]) }
        }

        var result: RideResult {
            let segments = parts.indices.map { index in
                RideResult.Segment(
                    index: index, seconds: parts[index].count, skipped: index == 3 && skippedTwelve,
                    modeUsed: planned[index].mode == .erg ? .erg : .free
                )
            }
            let total = Double(parts.reduce(0) { $0 + $1.count })
            var result = RideResult(
                source: .trainer, startedAt: rpoRideStart,
                finishedAt: rpoRideStart.addingTimeInterval(total), durationSeconds: total,
                segments: segments
            )
            result.powerSource = powerSource
            result.pauses = pauses
            return result
        }

        var samples: RideSamples {
            var samples = RideSamples()
            var second = 0
            for (index, part) in parts.enumerated() {
                for (offset, watts) in part.enumerated() {
                    let bpm = index == 3 && offset < twelveHeartRate.count ? twelveHeartRate[offset] : nil
                    samples.record(
                        second: second, power: watts.map { RideLiveReadings.Value(value: Double($0), source: .pedals) },
                        cadence: nil, heartRate: bpm.map { RideLiveReadings.Value(value: Double($0), source: .strap) },
                        erg: planned[index].mode == .erg || extraErg.contains(second)
                    )
                    second += 1
                }
            }
            return samples
        }

        func evaluate(startFTP: Int? = 190, usual: RideSensorSource? = .pedals) -> RecordPowerTest.Evaluation? {
            RecordPowerTest.evaluate(
                planned: planned, result: result, samples: samples, startFTP: startFTP, usualPowerSource: usual
            )
        }

        /// The ride as a finished day.
        func day(status: TrainingDayStatus = .completed, startFTP: Int? = 190) -> TrainingDay {
            let day = TrainingDay()
            day.sessionType = .cycling
            day.rideSegments = planned
            day.rideResult = result
            day.rideSamples = samples
            day.rideScaling = AppliedRideScaling(profile: PowerProfile(thresholdWatts: startFTP), scaling: DailyScaling())
            day.status = status
            return day
        }
    }

    private static func steady(_ watts: Int, _ seconds: Int) -> [Int?] { Array(repeating: watts, count: seconds) }

    // MARK: - Work out the FTP (SR-e0249b)

    @Test("A test ride gives RPO 1, RPO 12 and FTP = RPO 12 − 5 % of RPO 1")
    func sr_fce0249b_ak_v6j7_ftpFromBothEfforts() throws {
        let evaluation = try #require(Ride().evaluate())
        #expect(evaluation.oneMinute == 420)
        #expect(evaluation.twelveMinutes == 215)
        #expect(evaluation.ftp == 194)
        #expect(evaluation.failure == nil)
        #expect(evaluation.hints.isEmpty)
        #expect(evaluation.changePercent == 2)
        #expect(evaluation.minutes == Array(repeating: 215, count: 12))
    }

    @Test("A second without power counts as 0 W")
    func sr_fce0249b_ak_drth_gapCountsAsZero() throws {
        var ride = Ride()
        ride.oneMinute[30] = nil
        let evaluation = try #require(ride.evaluate())
        // 59 × 420 W over 60 s.
        #expect(evaluation.oneMinute == 413)
        #expect(evaluation.failure == nil)
    }

    @Test("Names are matched without letter case and surrounding spaces")
    func sr_fce0249b_ak_my0c_namesIgnoreCaseAndSpaces() {
        var ride = Ride()
        ride.names[1] = "  rpo 1 "
        ride.names[3] = "Rpo 12\n"
        #expect(ride.evaluate()?.ftp == 194)
    }

    @Test("Other segments are no test")
    func sr_fce0249b_ak_tt2s_otherSegmentsAreNoTest() {
        var onlyTwelve = Ride()
        onlyTwelve.names[1] = "Sprint"
        #expect(RecordPowerTest.efforts(in: onlyTwelve.planned) == nil)

        var twoOnes = Ride()
        twoOnes.names[2] = "RPO 1"
        #expect(RecordPowerTest.efforts(in: twoOnes.planned) == nil)

        var reversed = Ride()
        reversed.names[1] = "RPO 12"
        reversed.names[3] = "RPO 1"
        #expect(RecordPowerTest.efforts(in: reversed.planned) == nil)

        var prefixed = Ride()
        prefixed.names[1] = "RPO 1 test"
        #expect(RecordPowerTest.efforts(in: prefixed.planned) == nil)

        var erg = Ride()
        erg.oneMinuteMode = .erg
        #expect(RecordPowerTest.efforts(in: erg.planned) == nil)

        var shorter = Ride()
        shorter.twelveMinuteSeconds = 600
        #expect(RecordPowerTest.efforts(in: shorter.planned) == nil)

        #expect(RecordPowerTest.efforts(in: Ride().planned).map { [$0.oneMinute, $0.twelveMinutes] } == [1, 3])
    }

    @Test("A ride not finished or without a recording gets no evaluation")
    func sr_fce0249b_ak_sd73_onlyFinishedRecordedRides() {
        let ride = Ride()
        #expect(RecordPowerTest.evaluate(ride.day(), history: nil, days: [])?.ftp == 194)
        #expect(RecordPowerTest.evaluate(ride.day(status: .planned), history: nil, days: []) == nil)
        let unrecorded = ride.day()
        unrecorded.rideSamples = nil
        #expect(RecordPowerTest.evaluate(unrecorded, history: nil, days: []) == nil)
    }

    @Test("Heart rate of the last 8 min, two-point CP and W′ as information")
    func sr_fce0249b_ak_cck1_informationValues() throws {
        var ride = Ride()
        ride.twelveHeartRate = Self.steady(160, 240) + Self.steady(170, 480)
        let evaluation = try #require(ride.evaluate())
        #expect(evaluation.lastMinutesHeartRate == 170)
        // (215 × 720 − 420 × 60) / 660 = 196.4; (420 − 215) × 60 × 720 / 660 = 13 418.2.
        #expect(evaluation.criticalPower == 196)
        #expect(evaluation.wPrime == 13_418)
        #expect(Ride().evaluate()?.lastMinutesHeartRate == nil)
    }

    // MARK: - Refuse a test not ridden as planned (SR-c23fa6)

    @Test("An effort shorter than 95 % of its time, also when skipped, is not valid")
    func sr_42c23fa6_ak_vnf3_tooShort() throws {
        var ride = Ride()
        ride.twelveMinutes = Self.steady(215, 680)
        ride.skippedTwelve = true
        let evaluation = try #require(ride.evaluate())
        #expect(evaluation.failure == .tooShort(.twelveMinutes, seconds: 680))
        #expect(evaluation.ftp == nil)

        var justLongEnough = Ride()
        justLongEnough.twelveMinutes = Self.steady(215, 684)
        #expect(justLongEnough.evaluate()?.failure == nil)
    }

    @Test("Power missing in more than 5 % of an effort is not valid")
    func sr_42c23fa6_ak_t0hg_missingPower() {
        var ride = Ride()
        for second in 10..<14 { ride.oneMinute[second] = nil }
        #expect(ride.evaluate()?.failure == .missingPower(.oneMinute))

        var three = Ride()
        for second in 10..<13 { three.oneMinute[second] = nil }
        #expect(three.evaluate()?.failure == nil)
    }

    @Test("One second of ERG in an effort is not valid")
    func sr_42c23fa6_ak_bmjg_ergMode() {
        var ride = Ride()
        // Second 1 600 of the ride is 40 s into "RPO 12" (300 + 60 + 1 200 = 1 560).
        ride.extraErg = [1_600]
        #expect(ride.evaluate()?.failure == .erg(.twelveMinutes))

        // A late tick at the switch to the ERG cool-down fills RPO 12's last seconds as ERG.
        var edge = Ride()
        edge.extraErg = [2_277, 2_278, 2_279]
        #expect(edge.evaluate()?.failure == nil)
    }

    @Test("A pause inside an effort is not valid; one at its edge is")
    func sr_42c23fa6_ak_v0vs_pause() {
        var ride = Ride()
        ride.pauses = [RideResult.Pause(start: 330, seconds: 20)]
        #expect(ride.evaluate()?.failure == .paused(.oneMinute))

        var atEdge = Ride()
        atEdge.pauses = [RideResult.Pause(start: 360, seconds: 20)]
        #expect(atEdge.evaluate()?.failure == nil)
    }

    @Test("More than 10 s at 0 W in RPO 12 is not valid")
    func sr_42c23fa6_ak_wcnh_stopped() {
        var ride = Ride()
        for second in 300..<311 { ride.twelveMinutes[second] = 0 }
        #expect(ride.evaluate()?.failure == .stopped(seconds: 11))

        var ten = Ride()
        for second in 300..<310 { ten.twelveMinutes[second] = 0 }
        #expect(ten.evaluate()?.failure == nil)
    }

    @Test("RPO 1 at most 1.2 × RPO 12 is not all-out")
    func sr_42c23fa6_ak_hy5h_notAllOut() {
        var ride = Ride()
        ride.oneMinute = Self.steady(258, 60)
        #expect(ride.evaluate()?.failure == .notAllOut)
        ride.oneMinute = Self.steady(259, 60)
        #expect(ride.evaluate()?.failure == nil)
    }

    @Test("A recovery above 70 % of the start FTP is not valid; without an FTP it isn't checked")
    func sr_42c23fa6_ak_rrnh_hardRecovery() {
        var ride = Ride()
        ride.recovery = Self.steady(140, 1_200)
        #expect(ride.evaluate(startFTP: 190)?.failure == .hardRecovery(watts: 140, startFTP: 190))
        #expect(ride.evaluate(startFTP: nil)?.failure == nil)
        ride.recovery = Self.steady(133, 1_200)
        #expect(ride.evaluate(startFTP: 190)?.failure == nil)
    }

    // MARK: - Warn about a doubtful test (SR-c81fa2)

    @Test("A fast start that fades gives the started-too-hard hint only")
    func sr_64c81fa2_ak_byfs_startedTooHard() throws {
        var ride = Ride()
        ride.twelveMinutes = Self.steady(260, 120) + Self.steady(220, 360) + Self.steady(195, 240)
        let evaluation = try #require(ride.evaluate())
        #expect(evaluation.ftp != nil)
        #expect(evaluation.hints.contains(.startedTooHard))
        #expect(!evaluation.hints.contains(.powerLeftOver))
    }

    @Test("A strong end gives the power-left-over hint")
    func sr_64c81fa2_ak_h96k_powerLeftOver() {
        var lastTwo = Ride()
        lastTwo.twelveMinutes = Self.steady(205, 600) + Self.steady(260, 120)
        #expect(lastTwo.evaluate()?.hints == [.powerLeftOver])

        var lastMinute = Ride()
        lastMinute.twelveMinutes = Self.steady(215, 660) + Self.steady(226, 60)
        #expect(lastMinute.evaluate()?.hints == [.powerLeftOver])

        var even = Ride()
        even.twelveMinutes = Self.steady(215, 660) + Self.steady(225, 60)
        #expect(even.evaluate()?.hints.isEmpty == true)
    }

    @Test("A minute stronger at its end than its start gives a hint")
    func sr_64c81fa2_ak_s7tb_minuteNotFromStart() {
        var ride = Ride()
        ride.oneMinute = Self.steady(400, 15) + Self.steady(420, 30) + Self.steady(450, 15)
        #expect(ride.evaluate()?.hints == [.minuteNotFromStart])
    }

    @Test("More than 8 % from the start FTP gives a hint")
    func sr_64c81fa2_ak_h4s4_farFromFTP() {
        var higher = Ride()
        higher.twelveMinutes = Self.steady(227, 720)
        #expect(higher.evaluate(startFTP: 190)?.ftp == 206)
        #expect(higher.evaluate(startFTP: 190)?.hints == [.farFromFTP(percent: 8, startFTP: 190)])

        var lower = Ride()
        lower.twelveMinutes = Self.steady(195, 720)
        #expect(lower.evaluate(startFTP: 190)?.hints == [.farFromFTP(percent: -8, startFTP: 190)])

        var close = Ride()
        close.twelveMinutes = Self.steady(226, 720)
        #expect(close.evaluate(startFTP: 190)?.ftp == 205)
        #expect(close.evaluate(startFTP: 190)?.hints.isEmpty == true)
    }

    @Test("Efforts outside 1.4–3.0 of each other give a hint")
    func sr_64c81fa2_ak_dtwg_effortsDontFit() {
        var close = Ride()
        close.oneMinute = Self.steady(280, 60)
        #expect(close.evaluate()?.hints == [.effortsDontFit])

        var far = Ride()
        far.oneMinute = Self.steady(667, 60)
        #expect(far.evaluate(startFTP: nil)?.hints == [.effortsDontFit])
    }

    @Test("Another power source than usual gives a hint")
    func sr_64c81fa2_ak_gpcy_otherPowerSource() {
        var ride = Ride()
        ride.powerSource = .trainer
        #expect(ride.evaluate(usual: .pedals)?.hints == [.otherPowerSource(.trainer)])
        #expect(ride.evaluate(usual: nil)?.hints.isEmpty == true)

        let day = { (days: Int) in Self.rideStart.addingTimeInterval(-Double(days) * 86_400) }
        let rides: [(date: Date, source: RideSensorSource?)] = [
            (day(3), .pedals), (day(10), .pedals), (day(20), .trainer), (day(100), .trainer), (day(101), .trainer)
        ]
        #expect(RecordPowerTest.usualPowerSource(before: Self.rideStart, rides: rides) == .pedals)
        let tie: [(date: Date, source: RideSensorSource?)] = [(day(3), .pedals), (day(4), .trainer)]
        #expect(RecordPowerTest.usualPowerSource(before: Self.rideStart, rides: tie) == nil)
    }

    // MARK: - Offer the FTP for the profile (SR-11565c)

    @Test("Apply sets the FTP from the ride's start, also a lower one, and records it")
    func sr_fd11565c_ak_z181_applyLowerFTP() throws {
        let evaluation = try #require(Ride().evaluate(startFTP: 200))
        let athlete = AthleteProfile()
        let earlier = Self.rideStart.addingTimeInterval(-30 * 86_400)
        athlete.powerProfile = PowerProfile(thresholdWatts: 200, testedAt: earlier)
        let current = try #require(athlete.powerProfile)
        #expect(RecordPowerTest.canApply(evaluation, isOwnTraining: true, profile: current, riddenAt: Self.rideStart))

        let updated = RecordPowerTest.apply(evaluation, to: current, riddenAt: Self.rideStart)
        athlete.applyPowerProfileValue(.threshold, of: updated, from: Self.rideStart)
        #expect(athlete.powerProfile?.thresholdWatts == 194)
        #expect(athlete.powerProfile?.testedAt == Self.rideStart)
        #expect(athlete.powerProfileHistory.entries.contains {
            $0.validFrom == Self.rideStart && $0.values.thresholdWatts == 194
        })
        #expect(RecordPowerTest.isApplied(evaluation, profile: athlete.powerProfile, riddenAt: Self.rideStart))
        #expect(!RecordPowerTest.canApply(
            evaluation, isOwnTraining: true, profile: athlete.powerProfile, riddenAt: Self.rideStart
        ))
    }

    @Test("A coached athlete's test offers no Apply")
    func sr_fd11565c_ak_f3zg_noApplyForCoachedAthlete() throws {
        let evaluation = try #require(Ride().evaluate())
        let profile = PowerProfile(thresholdWatts: 190, testedAt: Self.rideStart.addingTimeInterval(-86_400))
        #expect(!RecordPowerTest.canApply(evaluation, isOwnTraining: false, profile: profile, riddenAt: Self.rideStart))
    }

    @Test("A profile newer than the test offers no Apply")
    func sr_fd11565c_ak_r89p_noApplyOverNewerProfile() throws {
        let evaluation = try #require(Ride().evaluate())
        let newer = PowerProfile(thresholdWatts: 190, testedAt: Self.rideStart.addingTimeInterval(86_400))
        #expect(!RecordPowerTest.canApply(evaluation, isOwnTraining: true, profile: newer, riddenAt: Self.rideStart))
        var invalid = Ride()
        invalid.oneMinute = Self.steady(250, 60)
        let refused = try #require(invalid.evaluate())
        let older = PowerProfile(thresholdWatts: 190, testedAt: Self.rideStart.addingTimeInterval(-86_400))
        #expect(!RecordPowerTest.canApply(refused, isOwnTraining: true, profile: older, riddenAt: Self.rideStart))
    }

    @Test("A test ride suggests no FTP from its 20 minutes, the other bests as usual")
    func sr_fd11565c_ak_ytjb_noTwentyMinuteFTPOnTestRide() {
        let bests = RideBests.Bests(oneMinute: 420, twentyMinutes: 240)
        let profile = PowerProfile(anaerobicWatts: 400, thresholdWatts: 200, testedAt: Self.rideStart.addingTimeInterval(-86_400))
        let usual = RideBests.suggestions(bests, profile: profile, riddenAt: Self.rideStart)
        #expect(usual.contains { $0.value == .power(.threshold) })
        let test = RideBests.suggestions(bests, profile: profile, riddenAt: Self.rideStart, isThresholdTest: true)
        #expect(!test.contains { $0.value == .power(.threshold) })
        #expect(test.contains { $0.value == .power(.anaerobic) && $0.suggested == 420 })
    }

    @Test("After Apply the checks still compare against the FTP the ride started with")
    func sr_fd11565c_ak_wzsy_checksKeepStartFTP() throws {
        var ride = Ride()
        ride.twelveMinutes = Self.steady(195, 720)
        let day = ride.day(startFTP: 190)
        let athlete = AthleteProfile()
        athlete.powerProfile = PowerProfile(thresholdWatts: 190, testedAt: Self.rideStart.addingTimeInterval(-86_400))
        let before = try #require(RecordPowerTest.evaluate(day, history: athlete.powerProfileHistory, days: []))
        let current = try #require(athlete.powerProfile)
        athlete.applyPowerProfileValue(
            .threshold, of: RecordPowerTest.apply(before, to: current, riddenAt: Self.rideStart), from: Self.rideStart
        )
        #expect(athlete.powerProfile?.thresholdWatts == 174)

        let after = try #require(RecordPowerTest.evaluate(day, history: athlete.powerProfileHistory, days: []))
        #expect(after.startFTP == 190)
        #expect(after.hints == [.farFromFTP(percent: -8, startFTP: 190)])

        // A ride without a start profile of its own reads the FTP before the ride's day from the
        // history, also when Apply merged into an entry of that day which began before the ride.
        day.rideScaling = nil
        let fromHistory = try #require(RecordPowerTest.evaluate(day, history: athlete.powerProfileHistory, days: []))
        #expect(fromHistory.startFTP == 190)

        let morning = AthleteProfile()
        morning.powerProfile = PowerProfile(thresholdWatts: 190, testedAt: Self.rideStart.addingTimeInterval(-86_400))
        morning.addEarlierPowerProfileValues(PowerProfile(maxHeartRate: 185), on: Self.rideStart)
        let morningCurrent = try #require(morning.powerProfile)
        morning.applyPowerProfileValue(
            .threshold, of: RecordPowerTest.apply(before, to: morningCurrent, riddenAt: Self.rideStart),
            from: Self.rideStart
        )
        let merged = try #require(RecordPowerTest.evaluate(day, history: morning.powerProfileHistory, days: []))
        #expect(merged.startFTP == 190)
    }
}
