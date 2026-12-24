import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #1062: the one-time pass that moves a week's ride percentage into the week's rides.
@Suite("RideWeekScaleFold")
@MainActor
struct RideWeekScaleFoldTests {

    private struct Graph {
        let container: ModelContainer
        let context: ModelContext
        let week: TrainingCycle
    }

    /// A block of Alex with one week of `percent`.
    private func makeGraph(weekPercent percent: Int?) throws -> Graph {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        profile.name = "Alex"
        profile.powerProfile = PowerProfile(mapWatts: 250, thresholdWatts: 190)
        context.insert(profile)
        let block = TrainingBlock()
        block.profile = profile
        context.insert(block)
        let week = TrainingCycle()
        week.name = "W4"
        week.isRoot = true
        week.rideScalePercent = percent
        week.block = block
        context.insert(week)
        context.saveChanges()
        return Graph(container: container, context: context, week: week)
    }

    /// A planned library ride in `graph`'s week with its own `percent`.
    private func libraryRide(_ graph: Graph, percent: Int?, days: Int = 0) -> TrainingDay {
        let day = TrainingDay()
        day.sessionType = .cycling
        day.rideTemplateId = "threshold-3x8"
        day.rideName = "Threshold 3 × 8"
        day.ridePlanPercent = percent
        day.date = Date(timeIntervalSince1970: 1_766_000_000 + Double(days) * 86_400)
        day.cycle = graph.week
        graph.context.insert(day)
        return day
    }

    @Test("A week's percentage adds to a planned ride's own, the week holds none, the watts stay")
    func sr_08b738bd_ak_wggm_foldsIntoPlannedRide() throws {
        let graph = try makeGraph(weekPercent: 6)
        let ride = libraryRide(graph, percent: -2)
        graph.context.saveChanges()
        let before = ride.previewRideSegments(profile: ride.ownerPowerProfile)
        #expect(ride.effectiveRidePlanPercent == 4)

        #expect(RideWeekScaleFold.run(context: graph.context))
        #expect(ride.ridePlanPercent == 4)
        #expect(graph.week.rideScalePercent == nil)
        #expect(ride.previewRideSegments(profile: ride.ownerPowerProfile) == before)
        #expect(!before.isEmpty)
    }

    @Test("The sum stays within −20 … +10 as the app always limited it")
    func sr_08b738bd_ak_w0zg_sumLimited() throws {
        let graph = try makeGraph(weekPercent: 6)
        let ride = libraryRide(graph, percent: 6)
        let low = libraryRide(graph, percent: -18, days: 1)
        graph.context.saveChanges()
        #expect(ride.effectiveRidePlanPercent == 10)

        #expect(RideWeekScaleFold.run(context: graph.context))
        #expect(ride.ridePlanPercent == 10)
        #expect(low.ridePlanPercent == -12)
        #expect(ride.effectiveRidePlanPercent == 10)
    }

    @Test("A ridden ride keeps its watts and takes the sum like a started one, a ride in watts stays; the week holds none")
    func sr_08b738bd_ak_rq4j_riddenAndWattsUntouched() throws {
        let graph = try makeGraph(weekPercent: 4)
        let ridden = libraryRide(graph, percent: nil)
        ridden.rideSegments = [RideSegment(name: "Work", seconds: 480, mode: .erg, power: TargetCorridor.Range(195, 205))]
        ridden.startedAt = ridden.date
        ridden.status = .completed
        let watts = TrainingDay()
        watts.sessionType = .cycling
        watts.rideName = "Tempo"
        watts.rideSegments = [RideSegment(name: "Tempo", seconds: 1_200, mode: .erg, power: TargetCorridor.Range(170, 180))]
        watts.cycle = graph.week
        graph.context.insert(watts)
        // Started, not finished: its watts stay, and a discarded start resolves at the same sum.
        let started = libraryRide(graph, percent: 2, days: 1)
        started.rideSegments = [RideSegment(name: "Work", seconds: 480, mode: .erg, power: TargetCorridor.Range(200, 210))]
        started.startedAt = started.date
        graph.context.saveChanges()

        #expect(RideWeekScaleFold.run(context: graph.context))
        #expect(started.ridePlanPercent == 6)
        #expect(started.rideSegments.first?.power == TargetCorridor.Range(200, 210))
        #expect(started.effectiveRidePlanPercent == 6)
        #expect(ridden.ridePlanPercent == 4)
        #expect(ridden.rideSegments.map(\.power) == [TargetCorridor.Range(195, 205)])
        #expect(watts.ridePlanPercent == nil)
        #expect(watts.rideSegments.first?.power == TargetCorridor.Range(170, 180))
        #expect(graph.week.rideScalePercent == nil)
    }

    @Test("Running the fix again changes nothing")
    func sr_08b738bd_ak_n88w_safeToRepeat() throws {
        let graph = try makeGraph(weekPercent: -10)
        let ride = libraryRide(graph, percent: nil)
        graph.context.saveChanges()
        #expect(RideWeekScaleFold.run(context: graph.context))
        #expect(ride.ridePlanPercent == -10)

        #expect(RideWeekScaleFold.run(context: graph.context))
        #expect(ride.ridePlanPercent == -10)
        #expect(graph.week.rideScalePercent == nil)
        #expect(ride.effectiveRidePlanPercent == -10)

        let empty = try makeGraph(weekPercent: nil)
        let plain = libraryRide(empty, percent: 3)
        #expect(RideWeekScaleFold.run(context: empty.context))
        #expect(plain.ridePlanPercent == 3)
    }

    @Test("A ridden block of 0, +2 and +4 % keeps its build-up through the fix and in a repeat")
    func sr_08b738bd_ak_rj1y_repeatKeepsBuildUp() throws {
        let graph = try makeGraph(weekPercent: nil)
        let block = try #require(graph.week.block)
        let start = Date(timeIntervalSince1970: 1_766_000_000)
        block.startDate = start
        for (index, percent) in [0, 2, 4].enumerated() {
            let week = index == 0 ? graph.week : TrainingCycle()
            week.sortOrder = index
            week.rideScalePercent = percent == 0 ? nil : percent
            if index > 0 {
                week.block = block
                graph.context.insert(week)
            }
            let ride = libraryRide(graph, percent: nil, days: index * 7)
            ride.cycle = week
            ride.status = .completed
        }
        block.isClosed = true
        graph.context.saveChanges()

        #expect(RideWeekScaleFold.run(context: graph.context))
        #expect(block.sortedCycles.map { $0.sortedDays.first?.effectiveRidePlanPercent } == [0, 2, 4])

        let copy = BlockRepeater.repeatBlock(
            block,
            spec: BlockPlanner.NewBlockSpec(
                name: "Again", startDate: start.addingTimeInterval(28 * 86_400), weekdays: [2], iterations: 3
            ),
            profile: try #require(block.profile), context: graph.context, snapshots: [], calendar: .current
        )
        let rides = copy.sortedCycles.map { $0.sortedDays.first(where: \.isCycling)?.effectiveRidePlanPercent }
        #expect(rides == [0, 2, 4])
    }
}
