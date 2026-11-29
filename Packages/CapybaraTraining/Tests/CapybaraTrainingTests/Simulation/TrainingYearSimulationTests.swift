import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #660: a year of training in time lapse. The run itself records every broken expectation
/// with the week it broke in; the tests here add what must have happened by the end.
@MainActor
@Suite("Training year simulation")
struct TrainingYearSimulationTests {
    /// Prints the report and leaves it as a file, so a run on the Mac can hand it on.
    private func publish(_ simulation: TrainingYearSimulation, as name: String) {
        let report = simulation.report
        print(report)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try report.write(to: file, atomically: true, encoding: .utf8)
            print("Simulation report: \(file.path)")
        } catch {
            print("The simulation report could not be written: \(error)")
        }
    }

    /// The paths every run must have walked at least once.
    private static let expectedEvents = [
        "Block from the form", "Block from a Claude plan", "Block repeated from week 1",
        "Block repeated week by week", "Day moved by a week plan", "1RM record adopted",
        "Ride imported", "Free ride started", "Library ride started", "Strength day finished",
        "Ride finished"
    ]

    private func expectEveryPath(of simulation: TrainingYearSimulation) {
        for event in Self.expectedEvents {
            #expect(simulation.ledger.events[event, default: 0] > 0, "“\(event)” never happened")
        }
    }

    /// The run in every `swift test`: half a year from 13 October 2025, across the clock change
    /// of 26 October, New Year and the clock change of 29 March 2026 on its last Sunday. One pass
    /// of the block rotation (every way of creating a block), a backup and restore every week,
    /// the whole-history checks every eighth week and in the last (every fourth took about
    /// two minutes of CPU, most of it building exports).
    @Test("24 weeks: plan, train, back up and restore every week")
    func sr_25549315_ak_mzvp_halfYear() throws {
        var options = TrainingYearSimulation.Options()
        options.weeks = 24
        options.start = SimulationCalendar.day(2025, 10, 13)
        options.analyticsEvery = 8
        let simulation = try TrainingYearSimulation(options)
        try simulation.run()
        publish(simulation, as: "capybara-simulation-24-weeks.md")

        #expect(simulation.restoreCount == 24)
        #expect(simulation.ledger.sets.count > 500)
        #expect(simulation.ledger.blockIDs.count == 6)
        expectEveryPath(of: simulation)
    }

    /// The full year, everything every week: `CAPYBARA_SIM_YEARS=1 swift test --filter
    /// TrainingYearSimulationTests/sr_25549315_ak_mzvp_oneYear` (about 25 minutes on a Mac).
    @Test(
        "52 weeks: plan, train, back up and restore every week",
        .enabled(if: ProcessInfo.processInfo.environment["CAPYBARA_SIM_YEARS"] != nil)
    )
    func sr_25549315_ak_mzvp_oneYear() throws {
        let simulation = try TrainingYearSimulation()
        try simulation.run()
        publish(simulation, as: "capybara-simulation-52-weeks.md")

        #expect(simulation.restoreCount == 52)
        #expect(simulation.ledger.sets.count > 1_000)
        #expect(simulation.ledger.blockIDs.count == 13)
        expectEveryPath(of: simulation)
    }

    /// The long run for the performance table: `CAPYBARA_SIM_YEARS=5 swift test --filter
    /// TrainingYearSimulationTests/sr_25549315_ak_mzvp_severalYears` (2 to 5 years). It restores and runs the whole-history checks every fourth week only.
    @Test(
        "Several years: how the work grows with the data",
        .enabled(if: (Int(ProcessInfo.processInfo.environment["CAPYBARA_SIM_YEARS"] ?? "") ?? 0) >= 2)
    )
    func sr_25549315_ak_mzvp_severalYears() throws {
        let environment = ProcessInfo.processInfo.environment
        let years = min(max(Int(environment["CAPYBARA_SIM_YEARS"] ?? "") ?? 2, 2), 5)
        var options = TrainingYearSimulation.Options()
        options.weeks = 52 * years
        options.start = SimulationCalendar.day(2021, 3, 1)
        options.restoreEvery = 4
        options.analyticsEvery = 4
        if let seed = environment["CAPYBARA_SIM_SEED"].flatMap(UInt64.init) { options.seed = seed }
        let simulation = try TrainingYearSimulation(options)
        try simulation.run()
        publish(simulation, as: "capybara-simulation-\(years)-years.md")

        #expect(simulation.checkpoints.count == years)
        #expect(simulation.restoreCount == 13 * years)
    }

    /// The year walks this path only weeks after an import, when restores have long since
    /// reloaded the store; here the ride starts right after the plan came in through the
    /// importer's own `ModelContext`, before the main context saw the block any other way.
    @Test("A ride from the Ride tab lands in the block a Claude plan just imported")
    func sr_25549315_ak_p3pn_rideRightAfterAClaudeImport() throws {
        let simulation = try TrainingYearSimulation()
        try simulation.prepareAthlete()
        let monday = simulation.options.start
        // The rotation's second block is Claude's.
        simulation.week = TrainingYearSimulation.weeksPerBlock
        simulation.clock = SimulationCalendar.at(7, on: monday)
        try simulation.planNextBlock(startingOn: monday)
        #expect(simulation.ledger.events["Block from a Claude plan"] == 1)
        let imported = try #require(simulation.ledger.blockIDs.last)

        simulation.clock = SimulationCalendar.at(18, on: SimulationCalendar.adding(days: 2, to: monday))
        #expect(simulation.runningBlock?.id == imported)
        try simulation.rideFree(name: "Spin after the import")
        let rideID = try #require(simulation.ledger.rideOrder.last)
        let ride = simulation.all(TrainingDay.self).first { $0.id == rideID }
        #expect(ride?.cycle?.block?.id == imported)
        #expect(simulation.failureCount == 0)
    }

    /// Issue #692 on the app's kind of store, a file; the long runs keep theirs in memory. The
    /// week plan's own checks say whether the store and the main context both show the move.
    @Test("A week plan in a store on disk reaches the day the main context already holds")
    func sr_25549315_ak_p3pn_weekPlanInAStoreOnDisk() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("capybara-simulation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { _ = try? FileManager.default.removeItem(at: folder) }
        var options = TrainingYearSimulation.Options()
        options.store = folder.appendingPathComponent("training.store")
        let simulation = try TrainingYearSimulation(options)
        try simulation.prepareAthlete()
        let monday = simulation.options.start
        simulation.clock = SimulationCalendar.at(7, on: monday)
        try simulation.planNextBlock(startingOn: monday)
        try simulation.moveADayWithAWeekPlan()
        #expect(simulation.ledger.events["Day moved by a week plan"] == 1)
        #expect(simulation.failureCount == 0)
    }

    // MARK: - Clock change (issue #669)

    /// An athlete on the eve of the week of 27 October 2025, the first after the clocks went back.
    private func athleteAfterTheClockChange() throws -> TrainingYearSimulation {
        var options = TrainingYearSimulation.Options()
        options.start = SimulationCalendar.day(2025, 10, 27)
        let simulation = try TrainingYearSimulation(options)
        try simulation.prepareAthlete()
        return simulation
    }

    /// A one-week block plan: squats on Monday the 27th, a ride on Tuesday the 28th, with the
    /// dates exactly as given.
    private func validate(
        monday: String, tuesday: String, for simulation: TrainingYearSimulation
    ) throws -> InterchangePlanValidation {
        let athlete = try #require(simulation.profile)
        let squat = try #require(simulation.exercise("squat"))
        typealias Plan = SimulatedClaude
        let days: [Plan.JSON] = [
            Plan.strengthDay(monday, note: "Squat", [
                Plan.slot(exerciseID: squat.id.uuidString, Plan.sets(3, reps: 5, rpe: 7))
            ]),
            Plan.rideDay(tuesday, Plan.sweetSpotRide())
        ]
        let planWeek: Plan.JSON = ["name": "Week 1", "days": days]
        let block: Plan.JSON = ["name": "After the clock change", "trainingWeekdays": [2]]
        let plan: Plan.JSON = [
            "format": InterchangePlan.formatIdentifier,
            "formatVersion": InterchangePlan.currentFormatVersion,
            "createdAt": SimulationCalendar.iso(simulation.clock),
            "createdBy": "Simulated Claude",
            "basedOnExportAt": SimulationCalendar.iso(simulation.clock),
            "athleteId": athlete.id.uuidString,
            "block": block,
            "weeks": [planWeek]
        ]
        let data = try JSONSerialization.data(withJSONObject: plan, options: [.sortedKeys])
        let library = InterchangePlanLibrary.make(
            profile: athlete, exercises: simulation.exercises,
            categories: simulation.all(ExerciseCategory.self), blocks: simulation.blocks,
            snapshots: simulation.snapshots
        )
        return InterchangePlanValidator.validate(
            data: data, library: library, now: simulation.clock, calendar: SimulationCalendar.local
        )
    }

    /// The local calendar days a valid plan's days fall on, as "month-day".
    private func plannedDays(_ validation: InterchangePlanValidation) -> [String] {
        let days = validation.validatedPlan?.plan.weeks.flatMap(\.days) ?? []
        return days.map { day in
            let parts = SimulationCalendar.local.dateComponents([.month, .day], from: day.date)
            return "\(parts.month ?? 0)-\(parts.day ?? 0)"
        }
    }

    @Test("A plan dated at noon lands on its days across the clock change")
    func sr_25549315_ak_n463_noonDatesSurviveTheClockChange() throws {
        let simulation = try athleteAfterTheClockChange()
        // Summer time's offset on winter-time days: an hour off, still the same day.
        let validation = try validate(
            monday: "2025-10-27T12:00:00+02:00", tuesday: "2025-10-28T12:00:00+02:00", for: simulation
        )
        #expect(validation.errors.isEmpty, "\(validation.errors)")
        #expect(plannedDays(validation) == ["10-27", "10-28"])
    }

    /// Issue #669: a day read as its instant fell on the evening before when the plan carried
    /// last week's offset, so the strength day was rejected and the ride moved silently. Since
    /// the plan decoder of #655 a day's date counts as written.
    @Test("A plan dated at midnight with last week's offset keeps its days (#669)")
    func sr_25549315_ak_n463_midnightDatesKeepTheirDayAtTheClockChange() throws {
        let simulation = try athleteAfterTheClockChange()
        // Midnight +02:00 is 23:00 the evening before once the clocks are back on +01:00.
        let stale = try validate(
            monday: "2025-10-27T00:00:00+02:00", tuesday: "2025-10-28T00:00:00+02:00", for: simulation
        )
        #expect(stale.errors.isEmpty, "\(stale.errors)")
        #expect(plannedDays(stale) == ["10-27", "10-28"])
        let plain = try validate(monday: "2025-10-27", tuesday: "2025-10-28", for: simulation)
        #expect(plain.errors.isEmpty, "\(plain.errors)")
        #expect(plannedDays(plain) == ["10-27", "10-28"])
    }
}
