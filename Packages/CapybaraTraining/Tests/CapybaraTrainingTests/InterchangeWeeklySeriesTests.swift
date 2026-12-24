import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The context file's weekly series (issue #540): one row per week per main lift, computed by the
/// same statistics the app shows, and the deload flag.
@Suite("InterchangeWeeklySeries")
@MainActor
struct InterchangeWeeklySeriesTests {

    private static func date(_ day: Int, hour: Int = 0) -> Date {
        Date(timeIntervalSince1970: Double(20_000 + day) * 86_400 + Double(hour * 3_600))
    }

    /// One week of the fixture: its name, and per set the logged reps, weight and RPE (planned
    /// RPE = logged RPE).
    private struct WeekSpec {
        let name: String
        let sets: [(reps: Int, weight: Double, rpe: Double)]
    }

    private struct Graph {
        let container: ModelContainer
        let squat: Exercise
        let block: TrainingBlock
        let exercises: [Exercise]
        let snapshots: [StrengthSnapshot]
    }

    private func makeGraph(_ weeks: [WeekSpec]) throws -> Graph {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        context.insert(profile)
        let squat = Exercise()
        squat.name = "Squat"
        squat.kind = .mainLift
        squat.target = .reps
        squat.load = .loaded
        squat.profile = profile
        context.insert(squat)
        let snapshot = StrengthSnapshot()
        snapshot.effectiveDate = Self.date(0)
        snapshot.oneRepMaxes = [squat.id: 150]
        snapshot.profile = profile
        context.insert(snapshot)

        let block = TrainingBlock()
        block.name = "Block"
        block.startDate = Self.date(1)
        block.profile = profile
        context.insert(block)
        for (index, spec) in weeks.enumerated() {
            let cycle = TrainingCycle()
            cycle.name = spec.name
            cycle.sortOrder = index
            cycle.isRoot = index == 0
            cycle.block = block
            context.insert(cycle)
            let day = TrainingDay()
            day.date = Self.date(1 + index * 7)
            day.status = .completed
            day.cycle = cycle
            context.insert(day)
            let slot = PlannedExercise()
            slot.exercise = squat
            slot.day = day
            context.insert(slot)
            slot.updateSetPlans(spec.sets.map { SetPlan(reps: $0.reps, rpe: $0.rpe) })
            for (setIndex, set) in spec.sets.enumerated() {
                let logged = LoggedSet()
                logged.setIndex = setIndex
                logged.reps = set.reps
                logged.weight = set.weight
                logged.rpe = set.rpe
                logged.completedAt = Self.date(1 + index * 7, hour: 18)
                logged.exercise = slot
                context.insert(logged)
            }
        }
        context.saveChanges()
        return Graph(container: container, squat: squat, block: block, exercises: [squat], snapshots: [snapshot])
    }

    private func series(_ graph: Graph) -> InterchangeWeeklySeries {
        InterchangeWeeklySeries.build(blocks: [graph.block], exercises: graph.exercises, snapshots: graph.snapshots)
    }

    private func column(_ name: String, of row: [InterchangeCompactExport.Cell]) -> InterchangeCompactExport.Cell? {
        guard let index = InterchangeWeeklySeries.Columns().lifts.firstIndex(of: name), index < row.count else {
            return nil
        }
        return row[index]
    }

    private let fullWeek = [(reps: 5, weight: 120.0, rpe: 8.0), (5, 125.0, 8.5), (5, 130.0, 9.0)]

    @Test func sr_c88d9f6b_ak_s5gx_rowsEqualTheStatisticsValues() throws {
        let graph = try makeGraph([
            WeekSpec(name: "Week 1", sets: fullWeek),
            WeekSpec(name: "Week 2", sets: [(3, 135, 8), (3, 140, 9), (12, 80, 9)])
        ])
        let rows = try #require(series(graph).lifts[graph.squat.id.uuidString])
        #expect(rows.count == 2)

        let points = LiftProgression.points(
            in: graph.block, exerciseID: graph.squat.id, allMetrics: graph.exercises, snapshots: graph.snapshots
        )
        for (row, cycle) in zip(rows, graph.block.sortedCycles) {
            let days = cycle.sortedDays
            let weekPoints = points.filter { $0.cycleID == cycle.id }
            let expectedE1RM = weekPoints.compactMap(\.estimatedOneRM).max()
            #expect(expectedE1RM != nil)
            #expect(column("e1rmKg", of: row) == .number(expectedE1RM))

            for (name, values) in [("hardSets", TonnageDistribution.Values.actual), ("plannedHardSets", .planned)] {
                let view = TonnageDistribution.distribution(
                    days: days, allMetrics: graph.exercises, snapshots: graph.snapshots,
                    values: values, measure: .hardSets
                )
                let expected = view.exercises.first { $0.exerciseId == graph.squat.id }?.tonnage
                #expect(column(name, of: row) == .number(expected))
            }
            #expect(column("cycleId", of: row) == .string(cycle.id.uuidString))
            #expect(column("blockId", of: row) == .string(graph.block.id.uuidString))
        }
        // The 12-rep set gives no reliable e1RM but still counts as a hard set (RPE 9).
        #expect(column("hardSets", of: rows[1]) == .int(3))
        #expect(series(graph).rides.isEmpty)
        #expect(series(graph).rulesVersion == InterchangeWeeklySeries.currentRulesVersion)
    }

    /// Issue #702: a week's hard sets are counted once for all its lifts. Each lift still gets
    /// its own count, and only the weeks it was trained in.
    @Test func sr_c88d9f6b_ak_s5gx_twoLiftsInAWeekKeepTheirOwnHardSets() throws {
        let graph = try makeGraph([
            WeekSpec(name: "Week 1", sets: fullWeek),
            WeekSpec(name: "Week 2", sets: fullWeek)
        ])
        let context = graph.container.mainContext
        let bench = Exercise()
        bench.name = "Bench"
        bench.kind = .mainLift
        bench.target = .reps
        bench.load = .loaded
        bench.profile = graph.squat.profile
        context.insert(bench)
        graph.snapshots[0].oneRepMaxes = [graph.squat.id: 150, bench.id: 100]
        // Bench only in week 1: one hard set (RPE 8) and one easy one (RPE 6).
        let day = try #require(graph.block.sortedCycles.first?.sortedDays.first)
        let slot = PlannedExercise()
        slot.exercise = bench
        slot.day = day
        slot.sortOrder = 1
        context.insert(slot)
        let benchSets: [(reps: Int, weight: Double, rpe: Double)] = [(5, 80, 8), (5, 80, 6)]
        slot.updateSetPlans(benchSets.map { SetPlan(reps: $0.reps, rpe: $0.rpe) })
        for (setIndex, set) in benchSets.enumerated() {
            let logged = LoggedSet()
            logged.setIndex = setIndex
            logged.reps = set.reps
            logged.weight = set.weight
            logged.rpe = set.rpe
            logged.completedAt = Self.date(1, hour: 19)
            logged.exercise = slot
            context.insert(logged)
        }
        context.saveChanges()

        let exercises = [graph.squat, bench]
        let series = InterchangeWeeklySeries.build(
            blocks: [graph.block], exercises: exercises, snapshots: graph.snapshots
        )
        let squatRows = try #require(series.lifts[graph.squat.id.uuidString])
        let benchRows = try #require(series.lifts[bench.id.uuidString])
        #expect(squatRows.count == 2)
        #expect(benchRows.count == 1)
        for row in squatRows {
            #expect(column("hardSets", of: row) == .int(3))
            #expect(column("plannedHardSets", of: row) == .int(3))
        }
        #expect(column("hardSets", of: benchRows[0]) == .int(1))
        #expect(column("plannedHardSets", of: benchRows[0]) == .int(1))
        #expect(column("cycleId", of: benchRows[0]) == column("cycleId", of: squatRows[0]))
    }

    /// A ridden day in `cycle`: `minutes` at `watts`, and whether it still counts as ridden.
    private func addRide(
        to cycle: TrainingCycle, day offset: Int, minutes: Double, watts: Double?, kilojoules: Double?,
        status: TrainingDayStatus = .completed, context: ModelContext
    ) -> TrainingDay {
        let day = TrainingDay()
        day.date = Self.date(offset)
        day.sessionType = .cycling
        day.status = status
        day.cycle = cycle
        context.insert(day)
        let start = Self.date(offset, hour: 18)
        var result = RideResult(
            source: .manual, startedAt: start, finishedAt: start.addingTimeInterval(minutes * 60),
            durationSeconds: minutes * 60, avgPower: watts, avgHeartRate: nil, segments: []
        )
        result.kilojoules = kilojoules
        day.rideResult = result
        return day
    }

    /// Review import 5: the free rides from the Bike tab share one container cycle over any dates;
    /// they count one row per calendar week, not one row for all of them.
    @Test func sr_c88d9f6b_ak_kywm_freeRidesCountPerCalendarWeek() throws {
        let graph = try makeGraph([])
        let context = graph.container.mainContext
        graph.block.holdsFreeRides = true
        let cycle = TrainingCycle()
        cycle.block = graph.block
        context.insert(cycle)
        _ = addRide(to: cycle, day: 2, minutes: 30, watts: 200, kilojoules: 360, context: context)
        _ = addRide(to: cycle, day: 30, minutes: 60, watts: 100, kilojoules: 360, context: context)
        _ = addRide(to: cycle, day: 30, minutes: 20, watts: nil, kilojoules: nil, context: context)
        context.saveChanges()

        let rows = series(graph).rides
        let columns = InterchangeWeeklySeries.Columns().rides
        let counts = rows.map { row in columns.firstIndex(of: "rides").map { row[$0] } }
        #expect(counts == [.int(1), .int(2)])
        let starts = rows.map { row in columns.firstIndex(of: "weekStart").map { row[$0] } }
        #expect(starts.first == .string(InterchangeExportEncoder.formatDate(Self.date(2))))
    }

    /// Issue #678: the ride row is read from the stored results, not from a second analysis of
    /// every ride. It has to say what the exported results say.
    @Test func sr_c88d9f6b_ak_s5gx_rideRowEqualsTheExportedResults() throws {
        let graph = try makeGraph([WeekSpec(name: "Week 1", sets: fullWeek)])
        let context = graph.container.mainContext
        let cycle = try #require(graph.block.sortedCycles.first)
        let ridden = [
            addRide(to: cycle, day: 2, minutes: 30, watts: 200, kilojoules: 360, context: context),
            addRide(to: cycle, day: 4, minutes: 60, watts: 100, kilojoules: 360, context: context),
            // Logged by hand without power: counts with its time only.
            addRide(to: cycle, day: 5, minutes: 20, watts: nil, kilojoules: nil, context: context)
        ]
        // Reopened: the result is kept, but the day no longer counts as ridden.
        _ = addRide(
            to: cycle, day: 6, minutes: 45, watts: 300, kilojoules: 810, status: .planned, context: context
        )
        context.saveChanges()

        let rows = series(graph).rides
        #expect(rows.count == 1)
        let row = try #require(rows.first)
        let columns = InterchangeWeeklySeries.Columns().rides
        func cell(_ name: String) -> InterchangeCompactExport.Cell? {
            columns.firstIndex(of: name).flatMap { $0 < row.count ? row[$0] : nil }
        }
        #expect(cell("rides") == .int(3))
        #expect(cell("minutes") == .number(110))
        #expect(cell("kilojoules") == .number(720))
        // (200 W × 30 min + 100 W × 60 min) / 90 min
        #expect(cell("avgPower") == .number(133))

        let exported = ridden.compactMap { InterchangeRidePlan.plan(of: $0)?.result }
        #expect(exported.count == 3)
        #expect(cell("minutes") == .number((exported.reduce(0) { $0 + $1.durationSeconds } / 60).rounded()))
        #expect(cell("kilojoules") == .number(exported.compactMap(\.kilojoules).reduce(0, +).rounded()))
    }

    @Test func sr_c88d9f6b_ak_s5gx_deloadByNameAndByVolume() throws {
        let graph = try makeGraph([
            WeekSpec(name: "Week 1", sets: fullWeek),
            WeekSpec(name: "Week 2", sets: fullWeek),
            WeekSpec(name: "Week 3", sets: [(5, 100, 7)]),
            WeekSpec(name: "Deload week", sets: fullWeek)
        ])
        let rows = try #require(series(graph).lifts[graph.squat.id.uuidString])
        #expect(rows.map { column("deload", of: $0) } == [.int(0), .int(0), .int(1), .int(1)])
    }

    @Test("a block whose plan marks its weeks isn't guessed by volume, and the marks are exported (review 56)")
    func sr_c88d9f6b_ak_fwtj_markedWeeksAreNotGuessed() throws {
        let graph = try makeGraph([
            WeekSpec(name: "Week 1", sets: [(5, 100, 7)]),
            WeekSpec(name: "Week 2", sets: fullWeek),
            WeekSpec(name: "Week 3", sets: fullWeek),
            WeekSpec(name: "Week 4", sets: [(5, 100, 7)])
        ])
        let cycles = graph.block.sortedCycles
        cycles[0].isDeload = false
        cycles[3].isDeload = true
        let rows = try #require(series(graph).lifts[graph.squat.id.uuidString])
        #expect(rows.map { column("deload", of: $0) } == [.int(0), .int(0), .int(0), .int(1)])

        cycles[0].isDeload = nil
        let onlyOneMarked = try #require(series(graph).lifts[graph.squat.id.uuidString])
        #expect(onlyOneMarked.map { column("deload", of: $0) } == [.int(0), .int(0), .int(0), .int(1)])

        cycles[0].isDeload = false
        let export = InterchangeExportBuilder.build(
            profile: try #require(graph.squat.profile), exercises: graph.exercises, snapshots: graph.snapshots, blocks: [graph.block],
            metadata: .init(exportedAt: Self.date(40), appVersion: "1", unitPreference: .kg)
        )
        #expect(export.blocks.first?.cycles.map(\.deload) == [false, nil, nil, true])
    }

    @Test("with an even number of weeks the median lies between the two middle ones")
    func sr_c88d9f6b_ak_s5gx_deloadAgainstTheTrueMedian() throws {
        let hard = (reps: 5, weight: 120.0, rpe: 8.0)
        // Planned hard sets 8, 8, 4, 2: the median is 6, so a deload has fewer than 3.6.
        let graph = try makeGraph([8, 8, 4, 2].enumerated().map { index, count in
            WeekSpec(name: "Week \(index + 1)", sets: Array(repeating: hard, count: count))
        })
        let rows = try #require(series(graph).lifts[graph.squat.id.uuidString])
        #expect(rows.map { column("deload", of: $0) } == [.int(0), .int(0), .int(0), .int(1)])
        #expect(InterchangeWeeklySeries.median([]) == 0)
        #expect(InterchangeWeeklySeries.median([3, 1, 2]) == 2)
    }

    @Test func sr_c88d9f6b_ak_s5gx_roundTripsThroughTheContextFile() throws {
        let graph = try makeGraph([WeekSpec(name: "Week 1", sets: fullWeek)])
        let original = series(graph)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(InterchangeWeeklySeries.self, from: data)
        #expect(decoded == original)
    }
}
