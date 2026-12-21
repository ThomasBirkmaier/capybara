import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Wave 0a smoke: the standalone schema builds a container and the Block→Cycle→Day→Exercise→Set
/// tree persists with cascade delete. Real engine coverage is forked in by Wave 0b.
@MainActor
struct SchemaSmokeTests {
    @Test func sr_6851ece1_ak_pd0y_containerBuildsAndTreePersists() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = AthleteProfile()
        profile.name = "Athlete"
        context.insert(profile)

        let squat = Exercise()
        squat.name = "Low-Bar Squat"
        squat.kind = .mainLift
        squat.profile = profile
        context.insert(squat)

        let block = TrainingBlock()
        block.name = "Hypertrophy"
        block.profile = profile
        let cycle = TrainingCycle()
        cycle.block = block
        let day = TrainingDay()
        day.cycle = cycle
        let planned = PlannedExercise()
        planned.exercise = squat
        planned.plannedSets = 3
        planned.day = day
        let set = LoggedSet()
        set.setIndex = 0
        set.reps = 5
        set.weight = 100
        set.exercise = planned
        context.insert(block)
        context.insert(cycle)
        context.insert(day)
        context.insert(planned)
        context.insert(set)
        try context.save()

        #expect(planned.tonnage == 500)
        #expect(planned.heaviestWeight == 100)
        #expect(planned.isLogged)

        // Deleting the block cascades to cycle → day → exercise → set.
        context.delete(block)
        try context.save()
        #expect(try context.fetchCount(FetchDescriptor<LoggedSet>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<TrainingDay>()) == 0)
        // The library exercise survives (owned by the profile, not the block).
        #expect(try context.fetchCount(FetchDescriptor<Exercise>()) == 1)
    }

    @Test func sr_6851ece1_ak_ph7h_deletingPlannedExerciseNullifiesSlotAndFallsBackToSnapshot() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = AthleteProfile()
        profile.name = "Athlete"
        context.insert(profile)

        let squat = Exercise()
        squat.name = "Low-Bar Squat"
        squat.kind = .mainLift
        squat.profile = profile
        context.insert(squat)

        let block = TrainingBlock()
        block.name = "Hypertrophy"
        block.profile = profile
        let cycle = TrainingCycle()
        cycle.block = block
        let day = TrainingDay()
        day.cycle = cycle
        let planned = PlannedExercise()
        planned.exercise = squat
        planned.plannedSets = 3
        planned.day = day
        context.insert(block)
        context.insert(cycle)
        context.insert(day)
        context.insert(planned)
        try context.save()

        // Mirror the real delete flow (ProgressExercisesScreen): stamp the snapshot before
        // deleting the referenced exercise.
        planned.exerciseNameSnapshot = planned.effectiveExercise?.name ?? ""
        context.delete(squat)
        try context.save()

        let plannedId = planned.id
        let fetched = try #require(
            try context.fetch(FetchDescriptor<PlannedExercise>(predicate: #Predicate { $0.id == plannedId })).first
        )
        #expect(fetched.exercise == nil)
        #expect(fetched.effectiveExercise == nil)
        #expect(fetched.displayName == "Low-Bar Squat")
        #expect(try context.fetchCount(FetchDescriptor<Exercise>()) == 0)
    }

    @Test func sr_6851ece1_ak_ph7h_deletingLoggedSubstituteNullifiesLoggedExerciseAndRevertsToPlan() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = AthleteProfile()
        profile.name = "Athlete"
        context.insert(profile)

        let squat = Exercise()
        squat.name = "Low-Bar Squat"
        squat.kind = .mainLift
        squat.profile = profile
        context.insert(squat)

        let legPress = Exercise()
        legPress.name = "Leg Press"
        legPress.kind = .accessory
        legPress.profile = profile
        context.insert(legPress)

        let block = TrainingBlock()
        block.name = "Hypertrophy"
        block.profile = profile
        let cycle = TrainingCycle()
        cycle.block = block
        let day = TrainingDay()
        day.cycle = cycle
        let planned = PlannedExercise()
        planned.exercise = squat
        planned.loggedExercise = legPress
        planned.plannedSets = 3
        planned.day = day
        context.insert(block)
        context.insert(cycle)
        context.insert(day)
        context.insert(planned)
        try context.save()

        context.delete(legPress)
        try context.save()

        let plannedId = planned.id
        let fetched = try #require(
            try context.fetch(FetchDescriptor<PlannedExercise>(predicate: #Predicate { $0.id == plannedId })).first
        )
        #expect(fetched.loggedExercise == nil)
        #expect(fetched.effectiveExercise?.id == squat.id)
        #expect(fetched.displayName == "Low-Bar Squat")
    }

    @Test func sr_6851ece1_ak_ph7h_deletingProfileCascadeDeletesItsBlocks() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = AthleteProfile()
        profile.name = "Athlete"
        context.insert(profile)

        let block = TrainingBlock()
        block.name = "Hypertrophy"
        block.profile = profile
        let cycle = TrainingCycle()
        cycle.block = block
        let day = TrainingDay()
        day.cycle = cycle
        context.insert(block)
        context.insert(cycle)
        context.insert(day)
        try context.save()

        // Inverse is maintained: the profile now owns the block.
        #expect(profile.blocks.count == 1)

        // Deleting the profile cascades to its blocks (and their cycle/day tree), so no
        // TrainingBlock.profile is left dangling for the list screens to render.
        context.delete(profile)
        try context.save()

        #expect(try context.fetchCount(FetchDescriptor<AthleteProfile>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<TrainingBlock>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<TrainingCycle>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<TrainingDay>()) == 0)
    }
}
