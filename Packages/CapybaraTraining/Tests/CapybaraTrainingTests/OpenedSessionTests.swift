import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #919: opening a session lays out one empty `LoggedSet` row per planned set
/// (`SessionLogStore.materializeSets`). A mere look at a day is no training, so those rows must
/// not change the day's checksum, start its block or block a move in the plan; only a row with a
/// recorded value does.
@Suite("Opened session")
@MainActor
struct OpenedSessionTests {

    private struct Fixture {
        let container: ModelContainer
        let context: ModelContext
        let squat: Exercise
        let block: TrainingBlock
        let day: TrainingDay
        let squatExercise: PlannedExercise
        let snapshot: StrengthSnapshot

        func makeContext() -> SessionContext {
            SessionContext(context: context, allMetrics: [squat], snapshots: [snapshot], increment: 2.5)
        }
    }

    /// One block, one planned day today with a main-lift squat 3x5 @ RPE 8, no rows yet.
    private func makeFixture() throws -> Fixture {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = "Alex"; context.insert(profile)
        let squat = Exercise(); squat.name = "Squat"; squat.kind = .mainLift
        squat.profile = profile; context.insert(squat)
        let snapshot = StrengthSnapshot()
        snapshot.oneRepMaxes = [squat.id: 100]
        snapshot.profile = profile
        context.insert(snapshot)
        let block = TrainingBlock(); block.profile = profile; context.insert(block)
        let cycle = TrainingCycle(); cycle.block = block; context.insert(cycle)
        let day = TrainingDay(); day.cycle = cycle; day.date = Date(); context.insert(day)
        let squatExercise = PlannedExercise()
        squatExercise.exercise = squat
        squatExercise.plannedSets = 3
        squatExercise.plannedReps = 5
        squatExercise.targetRPE = 8
        squatExercise.day = day
        context.insert(squatExercise)
        try context.save()
        return Fixture(
            container: container, context: context, squat: squat, block: block, day: day,
            squatExercise: squatExercise, snapshot: snapshot
        )
    }

    @Test("Opening a session leaves the day's checksum alone; a logged weight changes it")
    func sr_70600e98_ak_knf7_openingKeepsTheChecksum() throws {
        let fixture = try makeFixture()
        let before = InterchangeDayChecksum.checksum(of: fixture.day)

        SessionLogStore().materializeSets(for: fixture.day, in: fixture.makeContext())
        #expect(fixture.squatExercise.loggedSets.count == 3)
        #expect(InterchangeDayChecksum.checksum(of: fixture.day) == before)

        let set = try #require(fixture.squatExercise.sortedLoggedSets.first)
        set.weight = 80
        #expect(InterchangeDayChecksum.checksum(of: fixture.day) != before)
    }

    @Test("A plan from an export written before this change still matches an opened day")
    func sr_70600e98_ak_knf7_olderExportStillMatches() throws {
        let fixture = try makeFixture()
        SessionLogStore().materializeSets(for: fixture.day, in: fixture.makeContext())
        let record = InterchangeExportBuilder.dayRecord(fixture.day)
        // What an older app wrote, with the empty rows.
        let older = InterchangeDayChecksum.legacyChecksum(of: record)
        #expect(older != InterchangeDayChecksum.checksum(of: record))

        let state = InterchangeWeekPlanImporter.dayState(fixture.day)
        #expect(state.matches(checksum: state.checksum))
        #expect(state.matches(checksum: older))
        #expect(!state.matches(checksum: nil))
        #expect(!state.matches(checksum: "0000000000000000"))

        // Once a weight is logged, neither matches any more.
        let set = try #require(fixture.squatExercise.sortedLoggedSets.first)
        set.weight = 80
        let logged = InterchangeWeekPlanImporter.dayState(fixture.day)
        #expect(!logged.matches(checksum: older))
        #expect(!logged.matches(checksum: state.checksum))
    }

    @Test("A block whose session was only opened may be replaced and go back to draft; a logged set ends both")
    func sr_70600e98_ak_pbc4_openedBlockStaysReplaceable() throws {
        let fixture = try makeFixture()
        SessionLogStore().materializeSets(for: fixture.day, in: fixture.makeContext())

        #expect(!fixture.block.hasTrainingRecord)
        #expect(fixture.block.planReplaceability == .replaceable)

        let set = try #require(fixture.squatExercise.sortedLoggedSets.first)
        set.weight = 80
        #expect(fixture.block.hasTrainingRecord)
        #expect(fixture.block.planReplaceability == .started)
    }

    @Test("A session that was only opened can still be moved in the plan")
    func sr_70600e98_ak_ndvy_openedSessionMoves() throws {
        let fixture = try makeFixture()
        #expect(fixture.day.canMoveInPlan)

        SessionLogStore().materializeSets(for: fixture.day, in: fixture.makeContext())
        #expect(fixture.day.canMoveInPlan)

        let set = try #require(fixture.squatExercise.sortedLoggedSets.first)
        set.weight = 80
        #expect(!fixture.day.canMoveInPlan)
    }
}
