import Foundation
import Testing
@testable import CapybaraTraining

/// Issue #978: the bike's six-week light on the Progress tab reads the running FTP estimate from
/// the heart rate (`ThresholdEstimate`), now against six weeks ago, like a lift's running 1RM.
@Suite("Bike trend")
struct BikeTrendTests {

    /// Noon UTC of the `n`th day after the epoch.
    private func date(_ day: Int) -> Date {
        Date(timeIntervalSince1970: Double(day) * 86_400 + 12 * 3_600)
    }

    /// An estimate from the heart rate of `watts` ± `band` (the 80 % band) from `rides` rides,
    /// narrowed to `floor` when given, carried from `carriedFrom` when given.
    private func estimate(
        _ watts: Double, band: Double, floor: Int? = nil, rides: Int = 8, carriedFrom: Date? = nil
    ) -> ThresholdEstimate.Current {
        let fromHeartRate = ThresholdEstimate.FromHeartRate(
            watts: watts, band: band, rides: rides, thresholdHeartRate: 165
        )
        let low = max(Double(floor ?? 0), watts - band)
        let high = max(low, watts + band)
        return ThresholdEstimate.Current(
            watts: Int(min(max(watts, low), high).rounded()), low: Int(low.rounded()), high: Int(high.rounded()),
            floorWatts: floor, fromHeartRate: fromHeartRate, carriedFrom: carriedFrom
        )
    }

    @Test("now against six weeks ago: 2 % and the estimates' spread decide, before the floor narrows them")
    func sr_8b70e1eb_ak_wzx7_comparesNowWithSixWeeksAgo() {
        let now = date(100)
        // +5 % with a band of ±6 W (a deviation of 2.3 %): rising, with today's value as latest.
        let rising = ProgressTrend.ftpTrend(now: estimate(210, band: 6), sixWeeksAgo: estimate(200, band: 6), at: now)
        #expect(rising.direction == .rising)
        #expect(abs((rising.relativeChange ?? 0) - 0.05) < 1e-9)
        #expect(rising.latest == ProgressTrend.Sample(date: now, value: 210))
        #expect(rising.sampleCount == 8)
        // −5 %: falling.
        let falling = ProgressTrend.ftpTrend(now: estimate(190, band: 6), sixWeeksAgo: estimate(200, band: 6), at: now)
        #expect(falling.direction == .falling)
        // +1.5 %: below 2 %.
        let small = ProgressTrend.ftpTrend(now: estimate(203, band: 4), sixWeeksAgo: estimate(200, band: 4), at: now)
        #expect(small.direction == .stagnating)
        // +5 % inside a band of ±20 W (a deviation of 7.4 %): stagnating.
        let wide = ProgressTrend.ftpTrend(now: estimate(210, band: 20), sixWeeksAgo: estimate(200, band: 6), at: now)
        #expect(wide.direction == .stagnating)
        // +5 % against an earlier estimate far less sure than today's: √(dev₀² − dev₁²) ≈ 10 % decides.
        let unsure = ProgressTrend.ftpTrend(now: estimate(210, band: 6), sixWeeksAgo: estimate(200, band: 28), at: now)
        #expect(unsure.direction == .stagnating)
        // A floor above the estimate from the heart rate narrows the shown value to the floor, and
        // the row shows it as the bike's pages do; the light still compares the heart rate's 200 W
        // with 200 W.
        let floored = estimate(200, band: 6, floor: 215)
        #expect(floored.watts == 215)
        let held = ProgressTrend.ftpTrend(now: floored, sixWeeksAgo: estimate(200, band: 6), at: now)
        #expect(held.direction == .stagnating)
        #expect(held.relativeChange == 0)
        #expect(held.latest?.value == 215)
    }

    @Test("no estimate from the heart rate now or then, or a carried one, gives no verdict but a value")
    func sr_8b70e1eb_ak_zbtg_noVerdictWithoutHeartRateEstimate() {
        let now = date(100)
        let floorOnly = ThresholdEstimate.Current(watts: 180, low: 180, high: 180, floorWatts: 180)
        let fromFloor = ProgressTrend.ftpTrend(now: floorOnly, sixWeeksAgo: estimate(200, band: 6), at: now)
        #expect(fromFloor.direction == .tooFew)
        #expect(fromFloor.latest?.value == 180)
        let noEarlier = ProgressTrend.ftpTrend(now: estimate(220, band: 6), sixWeeksAgo: nil, at: now)
        #expect(noEarlier.direction == .tooFew)
        #expect(noEarlier.latest?.value == 220)
        let earlierFloor = ProgressTrend.ftpTrend(now: estimate(220, band: 6), sixWeeksAgo: floorOnly, at: now)
        #expect(earlierFloor.direction == .tooFew)
        let carried = ProgressTrend.ftpTrend(
            now: estimate(220, band: 8, carriedFrom: date(40)), sixWeeksAgo: estimate(200, band: 6), at: now
        )
        #expect(carried.direction == .tooFew)
        #expect(carried.latest?.value == 220)
        // Six weeks ago only carried over a gap (and faded with it): no verdict either.
        let carriedEarlier = ProgressTrend.ftpTrend(
            now: estimate(220, band: 6), sixWeeksAgo: estimate(200, band: 8, carriedFrom: date(20)), at: now
        )
        #expect(carriedEarlier.direction == .tooFew)
        #expect(carriedEarlier.latest?.value == 220)
        let nothing = ProgressTrend.ftpTrend(now: nil, sixWeeksAgo: nil, at: now)
        #expect(nothing.direction == .tooFew)
        #expect(nothing.latest == nil)
    }

    // MARK: - Simulated riders

    /// Uniform in [0, 1) from the simulation's SplitMix64, as the Python replay draws it.
    private func unit(_ random: inout SimulationRandom) -> Double {
        Double(random.next() >> 11) / Double(UInt64(1) << 53)
    }

    /// Standard normal by Box–Muller, as the Python replay draws it.
    private func normal(_ random: inout SimulationRandom) -> Double {
        let first = 1 - unit(&random)
        let second = unit(&random)
        return (-2 * log(first)).squareRoot() * cos(2 * Double.pi * second)
    }

    /// A rider every third day from day 0 to day 219, each ride with a light (120 W) and a hard
    /// (190 W) ten-minute steady segment on the heart-rate line `a + 0.5 × W`: a day's form moves
    /// the whole ride by 3 beats (standard deviation) and each segment by one more. `a` is 62 (an
    /// FTP of 206 W at an LTHR of 165) and, with `gain`, falls from day 120 to day 162 so the FTP
    /// rises by that share of 206 W.
    private func rider(seed: UInt64, gain: Double) -> [ThresholdEstimate.Ride] {
        var random = SimulationRandom(seed: seed)
        return (0..<74).map { index in
            let day = 3 * index
            let shift = day > 120 ? min(1, Double(day - 120) / 42) * gain * 103 : 0
            let intercept = 62 - shift
            let form = 3 * normal(&random)
            let segments = [120.0, 190.0].enumerated().map { position, watts in
                SteadySegment(
                    start: position * 900, seconds: 600, watts: watts,
                    heartRate: intercept + 0.5 * watts + form + normal(&random)
                )
            }
            return ThresholdEstimate.Ride(date: date(day), segments: segments)
        }
    }

    private func light(_ rides: [ThresholdEstimate.Ride], day: Int) -> ProgressTrend.Direction {
        func estimate(_ day: Int) -> ThresholdEstimate.Current? {
            ThresholdEstimate.current(rides: rides, floorWatts: nil, thresholdHeartRate: 165, at: date(day))
        }
        return ProgressTrend.ftpTrend(
            now: estimate(day), sixWeeksAgo: estimate(day - ProgressTrend.windowDays), at: date(day)
        ).direction
    }

    @Test("at equal fitness the light rarely moves; a real +8 % reads rising once the estimate caught up")
    func sr_8b70e1eb_ak_c63q_noiseIsNotFitness() {
        var moved = 0
        var judged = 0
        var gainRising = 0
        for seed in UInt64(1)...40 {
            let steady = rider(seed: seed, gain: 0)
            for day in stride(from: 100, through: 220, by: 7) {
                let direction = light(steady, day: day)
                judged += 1
                if direction == .rising || direction == .falling { moved += 1 }
            }
            // The estimate's line spans 84 days, so three weeks after the gain it shows.
            switch light(rider(seed: seed, gain: 0.08), day: 183) {
            case .rising: gainRising += 1
            case .falling: Issue.record("gaining rider's light falling")
            case .stagnating, .tooFew: break
            }
        }
        // Replayed in Python with the same generator: 0 of 720 weekly lights move, and 39 of the 40
        // gaining riders read rising at day 183. Bounds with headroom.
        #expect(judged == 720)
        #expect(moved <= 15, "\(moved) of 720 lights say rising or falling")
        #expect(gainRising >= 34, "\(gainRising) of 40 gaining riders rising")
    }
}
