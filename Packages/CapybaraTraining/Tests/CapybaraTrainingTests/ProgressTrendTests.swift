import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The Progress tab's traffic light (issue #520): the bike's trend rule, the lifts' rule on the
/// running 1RM estimate (issue #745), the deload weeks, and the first-set RPE at the same weight.
@Suite("ProgressTrend")
@MainActor
struct ProgressTrendTests {

    private func date(_ day: Int) -> Date {
        Date(timeIntervalSince1970: Double(day) * 86_400 + 12 * 3_600)
    }

    private func samples(_ values: [(day: Int, value: Double)]) -> [ProgressTrend.Sample] {
        values.map { ProgressTrend.Sample(date: date($0.day), value: $0.value) }
    }

    // MARK: - Trend rule

    @Test("a rise of 2 % or more over the window is rising, a fall falling, less stagnating")
    func sr_106bceb4_ak_r2f8_directions() {
        let now = date(100)
        let rising = ProgressTrend.trend(samples([(70, 100), (80, 101), (90, 102), (100, 103)]), now: now)
        #expect(rising.direction == .rising)
        // Slope 0.1 kg/day over the six-week window: 4.2 kg on a mean of 101.5.
        #expect(abs((rising.relativeChange ?? 0) - 4.2 / 101.5) < 0.0001)
        #expect(rising.latest?.value == 103)

        let falling = ProgressTrend.trend(samples([(70, 103), (80, 102), (90, 101), (100, 100)]), now: now)
        #expect(falling.direction == .falling)

        let flat = ProgressTrend.trend(samples([(70, 100), (80, 101), (90, 100), (100, 101)]), now: now)
        #expect(flat.direction == .stagnating)
    }

    @Test("too few values, too short a span or only old values give no verdict")
    func sr_106bceb4_ak_xzth_tooFew() {
        let now = date(100)
        #expect(ProgressTrend.trend(samples([(90, 100), (100, 110)]), now: now).direction == .tooFew)
        // Three values, but only 10 days apart.
        #expect(ProgressTrend.trend(samples([(90, 100), (95, 105), (100, 110)]), now: now).direction == .tooFew)
        // Values outside the six-week window don't count; the newest one is still shown.
        let old = ProgressTrend.trend(samples([(10, 100), (20, 105), (30, 110)]), now: now)
        #expect(old.direction == .tooFew)
        #expect(old.latest?.value == 110)
    }

    @Test("one outlier doesn't flip the fitted trend")
    func sr_106bceb4_ak_r2f8_outlier() {
        let now = date(100)
        let trend = ProgressTrend.trend(
            samples([(60, 100), (67, 101), (74, 102), (81, 103), (88, 95), (95, 104), (100, 105)]), now: now
        )
        #expect(trend.direction == .rising)
    }

    // MARK: - Lift rule (issue #745)

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }

    /// Estimate states as the filter would leave them, at the start of each UTC day.
    private func states(
        _ values: [(day: Int, kilograms: Double)], deviation: Double = 0.01
    ) -> [OneRepMaxEstimate.State] {
        values.map {
            OneRepMaxEstimate.State(
                date: utc.startOfDay(for: date($0.day)), kilograms: $0.kilograms,
                relativeDeviation: deviation, dayReading: $0.kilograms
            )
        }
    }

    private func liftTrend(_ states: [OneRepMaxEstimate.State], now: Int) -> ProgressTrend.Trend {
        ProgressTrend.liftTrend(states, now: date(now), calendar: utc)
    }

    @Test("a lift compares the estimate now with the one six weeks ago, not with its first state")
    func sr_b7ddee87_ak_hfyt_liftReference() {
        // The window is days 39…80: day 30 is the reference, not the much lower day 0.
        let trend = liftTrend(
            states([(0, 100), (30, 110), (45, 101), (60, 102), (80, 104)]), now: 80
        )
        #expect(trend.direction == .falling)
        #expect(abs((trend.relativeChange ?? 0) - (104.0 / 110 - 1)) < 1e-9)
        #expect(trend.latest == .init(date: utc.startOfDay(for: date(80)), value: 104))
        #expect(trend.sampleCount == 3)
        // A state exactly six weeks ago is the reference and no longer in the window.
        let edge = liftTrend(states([(38, 100), (45, 101), (60, 102), (80, 104)]), now: 80)
        #expect(edge.sampleCount == 3)
        #expect(abs((edge.relativeChange ?? 0) - 0.04) < 1e-9)
        // A lift younger than the window starts from its first state in it.
        let young = liftTrend(states([(50, 100), (60, 101), (80, 104)]), now: 80)
        #expect(young.direction == .rising)
        #expect(abs((young.relativeChange ?? 0) - 0.04) < 1e-9)
    }

    @Test("a lift's change must reach 2 % and the estimate's own deviation")
    func sr_b7ddee87_ak_hfyt_liftThresholds() {
        let days: [(day: Int, kilograms: Double)] = [(50, 100), (60, 101), (80, 104)]
        #expect(liftTrend(states(days, deviation: 0.039), now: 80).direction == .rising)
        // +4 % inside a spread of 5 % says nothing.
        #expect(liftTrend(states(days, deviation: 0.05), now: 80).direction == .stagnating)
        // +1.5 % is below the threshold, however sure the estimate is.
        let small: [(day: Int, kilograms: Double)] = [(50, 100), (60, 100.5), (80, 101.5)]
        #expect(liftTrend(states(small, deviation: 0.001), now: 80).direction == .stagnating)
        let down: [(day: Int, kilograms: Double)] = [(50, 104), (60, 103), (80, 100)]
        #expect(liftTrend(states(down, deviation: 0.02), now: 80).direction == .falling)
        #expect(liftTrend(states(down, deviation: 0.05), now: 80).direction == .stagnating)
    }

    @Test("a lift needs three measured days over two weeks in the window")
    func sr_b7ddee87_ak_b3ny_liftTooFew() {
        #expect(liftTrend(states([(70, 100), (80, 110)]), now: 80).direction == .tooFew)
        // Three days, but only 10 apart.
        #expect(liftTrend(states([(70, 100), (75, 105), (80, 110)]), now: 80).direction == .tooFew)
        #expect(liftTrend([], now: 80).latest == nil)
    }

    @Test("a lift not trained for more than six weeks has no verdict, but shows its estimate")
    func sr_b7ddee87_ak_b3ny_liftNotTrainedForSixWeeks() {
        let weekly = states((0...5).map { (day: $0 * 7, kilograms: 100 + Double($0)) })
        // Rising while trained …
        #expect(liftTrend(weekly, now: 35).direction == .rising)
        // … and 43 days after the last session nothing is left in the window.
        let later = liftTrend(weekly, now: 35 + 43)
        #expect(later.direction == .tooFew)
        #expect(later.sampleCount == 0)
        #expect(later.relativeChange == nil)
        #expect(later.latest?.value == 105)
    }

    // MARK: - Lifts and deloads

    private struct Store {
        var container: ModelContainer
        var profile: AthleteProfile
        var context: ModelContext { container.mainContext }
    }

    private func makeStore() throws -> Store {
        let container = try TestSchema.makeContainer()
        let profile = AthleteProfile(); profile.name = "Lifter"
        container.mainContext.insert(profile)
        return Store(container: container, profile: profile)
    }

    /// A block with one cycle per entry of `weeks`, each one completed squat day on `day` with
    /// three planned sets of 5 at `rpe` and three logged sets at `weight` × 5 @ `rpe`.
    private func makeBlock(
        _ store: Store, squat: Exercise, weeks: [(name: String, day: Int, weight: Double, sets: Int)]
    ) -> TrainingBlock {
        let block = TrainingBlock(); block.profile = store.profile
        store.context.insert(block)
        for (index, week) in weeks.enumerated() {
            let cycle = TrainingCycle(); cycle.block = block; cycle.isRoot = index == 0
            cycle.name = week.name
            cycle.sortOrder = index
            store.context.insert(cycle)
            let day = TrainingDay(); day.date = date(week.day); day.cycle = cycle; day.status = .completed
            store.context.insert(day)
            let slot = PlannedExercise()
            slot.exercise = squat
            slot.plannedSets = week.sets
            slot.plannedReps = 5
            slot.targetRPE = 8
            slot.day = day
            store.context.insert(slot)
            for setIndex in 0..<week.sets {
                let set = LoggedSet()
                set.setIndex = setIndex
                set.reps = 5
                set.weight = week.weight
                set.rpe = 8
                set.completedAt = date(week.day).addingTimeInterval(Double(setIndex) * 180)
                set.exercise = slot
                store.context.insert(set)
            }
        }
        return block
    }

    private func makeSquat(_ store: Store) -> Exercise {
        let squat = Exercise()
        squat.name = "Squat"
        squat.kind = .mainLift
        squat.target = .reps
        squat.load = .loaded
        squat.profile = store.profile
        store.context.insert(squat)
        return squat
    }

    @Test("the light reads the running estimate; a lighter deload week counts but doesn't turn it falling")
    func sr_b7ddee87_ak_s3wd_deloadCounts() throws {
        let store = try makeStore()
        let squat = makeSquat(store)
        let block = makeBlock(store, squat: squat, weeks: [
            ("W1", 60, 100, 5), ("W2", 67, 102.5, 5), ("W3", 74, 105, 5), ("W4", 81, 107.5, 5),
            ("Deload", 88, 80, 3)
        ])
        func light(_ day: Int) throws -> ProgressTrend.Trend {
            try #require(ProgressTrend.liftTrends(
                lifts: [squat], blocks: [block], allMetrics: [squat], snapshots: [], now: date(day)
            ).first).trend
        }
        let states = OneRepMaxEstimate.states(for: squat)
        #expect(states.count == 5)
        // Before the deload: the estimate rose from the first day's by 3.9 %, but three weeks after
        // that single first reading, what it is less certain than the estimate now (4.8 %) still
        // covers that (issue #750).
        let before = try light(84)
        #expect(before.direction == .stagnating)
        #expect((before.relativeChange ?? 0) > 0.03)
        #expect(before.sampleCount == 4)
        #expect(before.latest?.value == states[3].kilograms)
        // The deload day pulls the estimate down by its share only: within its spread, so no fall.
        let after = try light(90)
        #expect(after.sampleCount == 5)
        #expect(after.latest == .init(date: states[4].date, value: states[4].kilograms))
        #expect(after.direction == .stagnating)
        let change = try #require(after.relativeChange)
        #expect(abs(change - (states[4].kilograms / states[0].kilograms - 1)) < 1e-9)
    }

    @Test("a light week counts as deload even without the name")
    func sr_b7ddee87_ak_s3wd_lightWeekIsDeload() throws {
        let store = try makeStore()
        let squat = makeSquat(store)
        let block = makeBlock(store, squat: squat, weeks: [
            ("W1", 60, 100, 5), ("W2", 67, 102.5, 5), ("W3", 74, 105, 5), ("W4", 81, 80, 2)
        ])
        let deloads = ProgressTrend.deloadDayIDs(in: [block], exercises: [squat], snapshots: [])
        let lightDay = try #require(block.sortedCycles.last?.sortedDays.first)
        #expect(deloads == [lightDay.id])
    }

    @Test("a lift without any logged day has no light, and is still listed for its first 1RM")
    func sr_b7ddee87_ak_b3ny_liftWithoutHistory() throws {
        let store = try makeStore()
        let squat = makeSquat(store)
        #expect(ProgressTrend.liftTrends(lifts: [squat], blocks: [], allMetrics: [squat], snapshots: []).isEmpty)
        // Issue #978: the Progress tab lists it anyway, without a value or a verdict.
        let listed = ProgressTrend.liftTrends(
            lifts: [squat], samples: [:], states: [:], includingUntracked: true, now: date(100)
        )
        let only = try #require(listed.first)
        #expect(listed.count == 1)
        #expect(only.id == squat.id)
        #expect(only.trend.direction == .tooFew)
        #expect(only.trend.latest == nil)
    }

    // MARK: - First-set RPE at the same weight

    @Test("the weight trained most often wins; ties go to the one used last")
    func sr_b7ddee87_ak_v0kk_firstSetRPESeries() {
        func point(_ day: Int, _ weight: Double, _ rpe: Double?) -> ExerciseHistory.Point {
            ExerciseHistory.Point(
                date: date(day), dayIDs: [UUID()], topWeight: weight, topReps: 5, firstWorkingSetRPE: rpe
            )
        }
        let points = [point(1, 100, 8.5), point(8, 100, 8), point(15, 105, 9), point(22, 100, 7.5), point(29, 105, nil)]
        let series = ExerciseHistory.firstSetRPESeries(points)
        #expect(series?.weightKg == 100)
        #expect(series?.points.map(\.firstWorkingSetRPE) == [8.5, 8, 7.5])

        let tie = [point(1, 100, 8), point(8, 100, 8), point(15, 105, 9), point(22, 105, 8.5)]
        #expect(ExerciseHistory.firstSetRPESeries(tie)?.weightKg == 105)

        #expect(ExerciseHistory.firstSetRPESeries([point(1, 100, 8), point(8, 105, 8)]) == nil)
    }
}
