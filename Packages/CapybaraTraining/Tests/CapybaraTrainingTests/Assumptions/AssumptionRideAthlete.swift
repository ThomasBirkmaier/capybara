import Foundation
@testable import CapybaraTraining

/// Issue #750: a rider whose FTP, MAP, LTHR and maximum heart rate never change. The heart rate
/// follows the power on a straight line through the LTHR at the FTP (`beatsPerWatt`), shifted per
/// ride by up to ±2 bpm and per steady segment by up to ±1.5 bpm more.
/// - An **easy** ride holds its best 20 minutes at 65–75 % of the FTP with the heart rate of the
///   line, its best 5 minutes at 80–88 % of the FTP, a held maximum of the line at 92 % of the FTP
///   plus 0–4 bpm, and steady segments at 50, 60 and 70 % of the FTP.
/// - A **hard** ride holds 100–105 % of the FTP ÷ 0.95 for 20 minutes at about LTHR ÷ 0.95, 96–100 %
///   of the MAP for 5 minutes and 97–100 % of the maximum heart rate; steady segments at 60, 75 and
///   90 % of the FTP, then the 20 minutes themselves.
enum RideAthlete {
    static let ftp = 250.0
    static let map = 310.0
    static let thresholdHeartRate = 170.0
    static let maxHeartRate = 190.0
    static let beatsPerWatt = 0.43

    struct Ride {
        var evidence: PowerProfileTimeline.Evidence
        /// Its counted steady segments.
        var steady: ThresholdEstimate.Ride
    }

    /// The heart rate of the line at `watts`.
    static func heartRate(atWatts watts: Double) -> Double {
        thresholdHeartRate + beatsPerWatt * (watts - ftp)
    }

    private static func tenths(_ value: Double) -> Double { (value * 10).rounded() / 10 }

    /// One ride at `date`. The draws, in this order: the ride's shift, the 20 minutes, the 5 minutes,
    /// the held maximum, then one per steady segment.
    static func ride(at date: Date, hard: Bool, random: inout SimulationRandom) -> Ride {
        let shift = random.uniform(-2, 2)
        let twenty: Double
        let twentyHeartRate: Double
        let five: Double
        let held: Double
        let shares: [Double]
        if hard {
            twenty = random.uniform(1.00, 1.05) * ftp / 0.95
            twentyHeartRate = thresholdHeartRate / 0.95 + shift
            five = random.uniform(0.96, 1.00) * map
            held = random.uniform(0.97, 1.00) * maxHeartRate
            shares = [0.60, 0.75, 0.90]
        } else {
            twenty = random.uniform(0.65, 0.75) * ftp
            twentyHeartRate = heartRate(atWatts: twenty) + shift
            five = random.uniform(0.80, 0.88) * ftp
            held = heartRate(atWatts: 0.92 * ftp) + shift + random.uniform(0, 4)
            shares = [0.50, 0.60, 0.70]
        }
        var segments: [SteadySegment] = []
        var before = 0.0
        for (index, share) in shares.enumerated() {
            let watts = share * ftp
            segments.append(SteadySegment(
                start: 900 * index, seconds: 600, watts: tenths(watts),
                heartRate: tenths(heartRate(atWatts: watts) + shift + random.uniform(-1.5, 1.5)),
                wattsBefore: tenths(before)
            ))
            before = watts
        }
        if hard {
            segments.append(SteadySegment(
                start: 2_700, seconds: 1_200, watts: tenths(twenty),
                heartRate: tenths(heartRate(atWatts: twenty) + shift + random.uniform(-1.5, 1.5)),
                wattsBefore: tenths(before)
            ))
        }
        return Ride(
            evidence: PowerProfileTimeline.Evidence(
                date: date, twentyMinutePower: Int(twenty.rounded()),
                twentyMinuteHeartRate: Int(twentyHeartRate.rounded()), maxHeartRate: Int(held.rounded()),
                fiveMinutePower: Int(five.rounded())
            ),
            steady: ThresholdEstimate.Ride(date: date, segments: SteadySegments.counted(segments))
        )
    }
}

/// A ride scenario: three rides a week (or two for a new athlete), each easy or hard.
struct RideScenario {
    var name: String
    /// Midnight UTC of the Monday of week 0.
    var start: Date
    var weeks: Int
    /// Day (from `start`) and whether the ride is hard.
    var rides: [(day: Int, hard: Bool)]

    /// A ride at 17:00 UTC of its day.
    func date(ofDay day: Int) -> Date { start.addingTimeInterval(Double(day) * 86_400 + 17 * 3_600) }

    /// 20:00 UTC on the Sunday of `week`: when the invariants are read.
    func endOfWeek(_ week: Int) -> Date { start.addingTimeInterval(Double(7 * week + 6) * 86_400 + 20 * 3_600) }

    /// Rides on Tuesday, Thursday and Saturday; Thursday's is hard in the first `hardWeeks` weeks.
    static func hardThenEasy(_ name: String, start: TimeInterval, hardWeeks: Int, easyWeeks: Int) -> RideScenario {
        let weeks = hardWeeks + easyWeeks
        let rides = (0..<weeks).flatMap { week in
            [1, 3, 5].map { (day: 7 * week + $0, hard: $0 == 3 && week < hardWeeks) }
        }
        return RideScenario(name: name, start: Date(timeIntervalSince1970: start), weeks: weeks, rides: rides)
    }

    /// Phase 1: eight hard weeks from 2025-03-03, then fourteen weeks of only easy rides: the
    /// twelve of #750 and two more, since the old 90-day rule only loses the hard phase in the
    /// thirteenth easy week.
    static let easyAfterHard = hardThenEasy("easy after hard", start: 1_740_960_000, hardWeeks: 8, easyWeeks: 14)

    /// Phase 5: hard weeks from 2025-09-01 through November, then only easy rides from December
    /// through March, across the year change.
    static let yearChange = hardThenEasy("year change", start: 1_756_684_800, hardWeeks: 13, easyWeeks: 17)

    /// Phase 6: a new athlete from 2025-09-01, two rides a week for three weeks; with `hard`, the
    /// second ride of the first and the third week is hard.
    static func newAthlete(hard: Bool) -> RideScenario {
        let rides = (0..<3).flatMap { week in
            [1, 4].map { (day: 7 * week + $0, hard: hard && $0 == 4 && week != 1) }
        }
        return RideScenario(
            name: hard ? "new athlete" : "new athlete, easy rides only",
            start: Date(timeIntervalSince1970: 1_756_684_800), weeks: 3, rides: rides
        )
    }

    func play(seed: UInt64) -> [RideAthlete.Ride] {
        var random = SimulationRandom(seed: seed)
        return rides.map { RideAthlete.ride(at: date(ofDay: $0.day), hard: $0.hard, random: &random) }
    }
}

/// What the bike's estimators show at the end of one week, from the rides up to then.
struct RideWeek {
    var week: Int
    /// The timeline's profile of the moment (`PowerProfileTimeline.profile(at:)`).
    var profile: PowerProfileTimeline.Resolved
    /// The LTHR the running FTP estimate reads without an entered profile (`ThresholdEstimate`'s
    /// `thresholdHeartRate(_:learned:)`, learned from the hard rides).
    var learned: Int?
    var running: ThresholdEstimate.Current?
    /// The old rules, re-implemented here: 95 % of the best 20 minutes of the last 90 days (from at
    /// least three rides), and the highest held heart rate of the calendar year (from 150).
    var oldThreshold: Int?
    var oldMaxHeartRate: Int?

    /// Long after every scenario: the profile's own values (only an LTHR, so the timeline estimates
    /// one) never apply, and nothing is known, only estimated or borrowed.
    static let profileSince = Date(timeIntervalSince1970: 4_102_444_800)

    static func read(_ rides: [RideAthlete.Ride], at now: Date) -> RideWeek {
        let calendar = AssumptionCalendar.utc
        let known = rides.filter { $0.evidence.date <= now }
        let timeline = PowerProfileTimeline(
            history: PowerProfileHistory(), rideStarts: [], evidence: known.map(\.evidence),
            current: PowerProfile(thresholdHeartRate: Int(RideAthlete.thresholdHeartRate)),
            currentSince: profileSince, calendar: calendar
        )
        let learned = ThresholdEstimate.thresholdHeartRate(nil, learned: timeline.hardRideThresholdHeartRate(at: now))
        let steady = known.map(\.steady).filter { !$0.segments.isEmpty }
        let running = ThresholdEstimate.current(
            rides: steady, floorWatts: timeline.recentThresholdEstimate(at: now),
            thresholdHeartRate: learned?.heartRate, at: now
        )
        let recent = known.filter { $0.evidence.date > now.addingTimeInterval(-90 * 86_400) }
            .compactMap(\.evidence.twentyMinutePower)
        let year = calendar.dateInterval(of: .year, for: now)
        let thisYear = known.filter { year?.contains($0.evidence.date) ?? false }.compactMap(\.evidence.maxHeartRate)
        return RideWeek(
            week: 0, profile: timeline.profile(at: now), learned: learned?.heartRate, running: running,
            oldThreshold: recent.count >= 3 ? recent.max().map { Int((Double($0) * 0.95).rounded()) } : nil,
            oldMaxHeartRate: thisYear.max().flatMap { $0 >= 150 ? $0 : nil }
        )
    }

    /// Every week of `scenario` for the athlete of `seed`.
    static func read(_ scenario: RideScenario, seed: UInt64) -> [RideWeek] {
        let rides = scenario.play(seed: seed)
        return (0..<scenario.weeks).map { week in
            var reading = Self.read(rides, at: scenario.endOfWeek(week))
            reading.week = week
            return reading
        }
    }
}
