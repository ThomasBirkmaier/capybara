import Testing
import Foundation
@testable import CapybaraTraining

/// Issue #748: the bike's verdicts judged inside the noise. Watts per beat of the same workout
/// scatter by about 2.4 % per ride even at the same power, so the ride history's sentence, the
/// block review's efficiency change and the bike's light call a change only beyond that; and the
/// bike's "now" in the focus reads the running FTP estimate instead of the best 20 minutes of six
/// weeks, which drop whenever no all-out effort was ridden. Each test plays a rider whose true
/// efficiency or FTP is known through the code the app runs.
@Suite("Ride judgement beyond the noise")
@MainActor
struct RideNoiseJudgementTests {

    /// Noon UTC of the `n`th day after the epoch.
    private func date(_ day: Int) -> Date {
        Date(timeIntervalSince1970: Double(day) * 86_400 + 12 * 3_600)
    }

    /// Uniform in [0, 1) from the simulation's SplitMix64, as the Python replay draws it.
    private func unit(_ random: inout SimulationRandom) -> Double {
        Double(random.next() >> 11) / Double(UInt64(1) << 53)
    }

    /// Standard normal by Box–Muller from two uniforms (the first turned into (0, 1]), as the
    /// Python replay draws it.
    private func normal(_ random: inout SimulationRandom) -> Double {
        let first = 1 - unit(&random)
        let second = unit(&random)
        return (-2 * log(first)).squareRoot() * cos(2 * Double.pi * second)
    }

    private func point(_ day: Int, efficiency: Double) -> RideTrend.Point {
        let start = date(day)
        var summary = RideAnalysis.summarize(
            result: RideResult(source: .manual, startedAt: start, finishedAt: start, durationSeconds: 3_600),
            planned: [], samples: nil, profile: nil
        )
        summary.efficiency = efficiency
        summary.workPower = 200
        summary.workHeartRate = 200 / efficiency
        return RideTrend.Point(
            dayID: UUID(), date: start, formPercent: 0, thresholdWatts: nil, summary: summary, rpe: nil
        )
    }

    /// Ten rides of the same workout five days apart per seed, at a true 1.4 W per beat with normal
    /// noise of 2.4 % per ride (as measured: the change from ride to ride scatters by 3.4 %;
    /// `steady`), and with the same noise on top of a real +8 % over the ten rides (`gaining`).
    private func riders(seeds: ClosedRange<UInt64>) -> [(steady: [RideTrend.Point], gaining: [RideTrend.Point])] {
        seeds.map { seed in
            var random = SimulationRandom(seed: seed)
            var steady: [RideTrend.Point] = []
            var gaining: [RideTrend.Point] = []
            for ride in 0..<10 {
                let noise = 1 + 0.024 * normal(&random)
                let day = 100 + 5 * ride
                steady.append(point(day, efficiency: 1.4 * noise))
                gaining.append(point(day, efficiency: 1.4 * (1 + 0.08 * Double(ride) / 9) * noise))
            }
            return (steady, gaining)
        }
    }

    private func samples(_ points: ArraySlice<RideTrend.Point>) -> [ProgressTrend.Sample] {
        points.compactMap { point in
            point.summary.efficiency.map { ProgressTrend.Sample(date: point.date, value: $0) }
        }
    }

    @Test("2.4 % ride-to-ride noise at constant efficiency rarely says fitter; a real +8 % mostly does")
    func sr_88a8e2ca_ak_dq4f_noiseIsNotFitness() {
        let all = riders(seeds: 1...20)
        var headlinesMoved = 0
        var lightsMoved = 0
        var gainFitter = 0
        var gainRising = 0
        for (steady, gaining) in all {
            // After every ride from the second on: the sentence of the history so far …
            for count in 2...steady.count where RideTrend.headline(Array(steady.prefix(count))) != .same {
                headlinesMoved += 1
            }
            // … and after every ride the light as of that ride.
            for count in 1...steady.count {
                let now = steady[count - 1].date
                let light = ProgressTrend.rideTrend(samples(steady.prefix(count)), now: now)
                if light.direction == .rising || light.direction == .falling { lightsMoved += 1 }
            }
            // The real gain shows at the end, in the sentence and in the light, and never the
            // other way round.
            switch RideTrend.headline(gaining) {
            case .fitter: gainFitter += 1
            case .lessFit: Issue.record("gaining rider called less fit")
            case .same, .tooFew: break
            }
            let now = gaining[gaining.count - 1].date
            switch ProgressTrend.rideTrend(samples(gaining[...]), now: now).direction {
            case .rising: gainRising += 1
            case .falling: Issue.record("gaining rider's light falling")
            case .stagnating, .tooFew: break
            }
        }
        // Replayed in Python with the same generator: 13 of 180 sentences and 12 of 200 lights move
        // (the rules before #748: 86 and 79); 16 of the 20 gaining riders are fitter at the end and
        // 18 rising. Bounds with a little headroom.
        #expect(headlinesMoved <= 20, "\(headlinesMoved) of 180 sentences say fitter or less fit")
        #expect(lightsMoved <= 20, "\(lightsMoved) of 200 lights say rising or falling")
        #expect(gainFitter >= 14, "\(gainFitter) of 20 gaining riders fitter")
        #expect(gainRising >= 16, "\(gainRising) of 20 gaining riders rising")
    }

    @Test("the bike's light needs four rides and a change beyond 1.65 standard errors")
    func sr_88a8e2ca_ak_dq4f_lightNeedsFourRidesAndItsStandardError() {
        let now = date(100)
        func trend(_ values: [(day: Int, value: Double)]) -> ProgressTrend.Trend {
            ProgressTrend.rideTrend(values.map { ProgressTrend.Sample(date: date($0.day), value: $0.value) }, now: now)
        }
        // Three rides over three weeks were enough before; now they aren't.
        #expect(trend([(79, 1.40), (90, 1.45), (100, 1.50)]).direction == .tooFew)
        // Four rides over 21 days: Σ(day − mean)² = 245, so the standard error is
        // 0.025 × 42 ÷ √245 ≈ 6.7 %, and 1.65 of them ≈ 11.1 %. A fitted +9.8 % is above 2 % and
        // one standard error, but inside 1.65 of them.
        let values: [(Int, Double)] = [(79, 1.40), (86, 1.4233), (93, 1.4467), (100, 1.47)]
        let inside = trend(values.map { (day: $0.0, value: $0.1) })
        #expect(abs((inside.relativeChange ?? 0) - 0.0976) < 0.001)
        #expect(inside.direction == .stagnating)
        let oneError = ProgressTrend.trend(
            values.map { ProgressTrend.Sample(date: date($0.0), value: $0.1) }, now: now,
            minimumSamples: ProgressTrend.rideMinimumSamples, noise: ProgressTrend.rideEfficiencyNoise
        )
        #expect(oneError.direction == .rising)
        // A fitted +12.5 % clears it, either way.
        let beyond = trend([(79, 1.40), (86, 1.43), (93, 1.46), (100, 1.49)])
        #expect(beyond.direction == .rising)
        let down = trend([(79, 1.49), (86, 1.46), (93, 1.43), (100, 1.40)])
        #expect(down.direction == .falling)
    }

    // MARK: - Focus: the bike's now

    /// Six rides before day 60 with a light (120 W) and a hard (190 W) ten-minute steady segment on
    /// the heart-rate line 60 + 0.5 × W, every second one 4 beats above it and the others as far
    /// below: the line reads 206 W at an LTHR of 163, ±9 W.
    private func steadyRides() -> [ThresholdEstimate.Ride] {
        (0..<6).map { index in
            let offset = index.isMultiple(of: 2) ? 4.0 : -4.0
            return ThresholdEstimate.Ride(date: date(10 + index * 7), segments: [
                SteadySegment(start: 0, seconds: 600, watts: 120, heartRate: 60 + 0.5 * 120 + offset),
                SteadySegment(start: 900, seconds: 600, watts: 190, heartRate: 60 + 0.5 * 190 + offset)
            ])
        }
    }

    @Test("with a heart-rate line the bike's now is the FTP estimate's 20 minutes, not the low best-20")
    func sr_06d79c86_ak_d8z6_bikeNowReadsTheEstimate() throws {
        let rides = steadyRides()
        let now = date(60)
        // Nothing was ridden all-out: the best 20 minutes of the window are 170 W.
        let marks = rides.map { FocusStanding.RideMark(date: $0.date, twentyMinutes: 170) }
        let focus = AthleteFocus(ride: .init(stance: .build, goal: .init(value: 230), floor: 190))
        func bike(_ estimate: FocusStanding.RideEstimate?) throws -> FocusStanding.Item {
            let standing = FocusStanding.standing(
                focus: focus, appliedAt: now, liftSamples: [:], rides: marks, rideEstimate: estimate, weeks: [],
                now: now, calendar: TrainingLoad.weekCalendar
            )
            return try #require(standing.items.first { $0.subject == .ride })
        }

        let current = try #require(
            ThresholdEstimate.current(rides: rides, floorWatts: 162, thresholdHeartRate: 163, at: now)
        )
        #expect(current.watts == 206 && current.low == 197 && current.high == 215)
        let estimate = try #require(FocusStanding.RideEstimate(current, lastRide: rides.last?.date))
        let item = try bike(estimate)
        let current20 = try #require(item.current)
        #expect(abs(current20.value - 206 / 0.95) < 1e-9)
        #expect(current20.date == date(45))
        #expect(abs((item.currentBand ?? 0) - 9 / 0.95) < 1e-9)
        #expect(item.currentSessions == 6)
        #expect(item.currentIsRecent)
        #expect(!item.isBelowFloor)
        // What was ridden stays "recent" and "best".
        #expect(item.recent?.value == 170)
        #expect(item.best?.value == 170)

        // Without a line (no LTHR) only the floor is left: the old value, and it is below the floor.
        let floorOnly = ThresholdEstimate.current(rides: rides, floorWatts: 162, thresholdHeartRate: nil, at: now)
        #expect(floorOnly?.fromHeartRate == nil)
        #expect(FocusStanding.RideEstimate(floorOnly, lastRide: rides.last?.date) == nil)
        let old = try bike(nil)
        #expect(old.current?.value == 170)
        #expect(old.currentBand == nil)
        #expect(old.isBelowFloor)
    }

    @Test("an estimate carried over a gap is dated to its ride day and not recent")
    func sr_06d79c86_ak_d8z6_carriedEstimateIsNotRecent() throws {
        let rides = steadyRides()
        let later = date(45 + 70)
        let current = try #require(
            ThresholdEstimate.current(rides: rides, floorWatts: 180, thresholdHeartRate: 163, at: later)
        )
        let carriedFrom = try #require(current.carriedFrom)
        let estimate = try #require(FocusStanding.RideEstimate(current, lastRide: rides.last?.date))
        #expect(estimate.date == carriedFrom)
        #expect(!estimate.isRecent)
        #expect(abs(estimate.band - Double(current.high - current.low) / 2 / 0.95) < 1e-9)
    }
}
