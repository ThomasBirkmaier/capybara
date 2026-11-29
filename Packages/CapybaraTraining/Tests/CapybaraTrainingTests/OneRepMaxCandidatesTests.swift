import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `OneRepMaxCandidates.promotable(from:)`: which exercises are offered by the **Track another
/// exercise** action (issue #353) — loaded, not already a main lift, not a variation that already
/// derives its max from a base — sorted case-insensitively by name like the 1RM list itself.
@Suite("OneRepMaxCandidates")
@MainActor
struct OneRepMaxCandidatesTests {

    private func makeExercise(
        _ name: String,
        kind: ExerciseKind = .accessory,
        load: SetLoad? = nil,
        target: SetTarget? = nil,
        baseId: UUID? = nil,
        context: ModelContext
    ) -> Exercise {
        let exercise = Exercise()
        exercise.name = name
        exercise.kind = kind
        if let load { exercise.loadModeRaw = load.rawValue }
        if let target { exercise.measurementTargetRaw = target.rawValue }
        exercise.oneRMBaseExerciseId = baseId
        context.insert(exercise)
        return exercise
    }

    @Test("A loaded accessory is promotable")
    func sr_1f6bfab4_ak_f9ng_loadedAccessoryIsPromotable() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let exercise = makeExercise("Leg Press", kind: .accessory, load: .loaded, context: context)

        #expect(OneRepMaxCandidates.promotable(from: [exercise]).map(\.id) == [exercise.id])
    }

    @Test("An exercise already a main lift is not promotable")
    func sr_1f6bfab4_ak_f9ng_existingMainLiftIsNotPromotable() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let exercise = makeExercise("Back Squat", kind: .mainLift, load: .loaded, context: context)

        #expect(OneRepMaxCandidates.promotable(from: [exercise]).isEmpty)
    }

    @Test("A variation with a base already set is not promotable")
    func sr_1f6bfab4_ak_f9ng_variationWithBaseIsNotPromotable() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        // A sibling accessory stays in the result — proves the variation is excluded on its own
        // merits (`oneRMBaseExerciseId`), not because the whole list came back empty.
        let sibling = makeExercise("Leg Press", kind: .accessory, load: .loaded, context: context)
        let base = makeExercise("Low-Bar Squat", kind: .mainLift, load: .loaded, context: context)
        let variation = makeExercise(
            "High-Bar Squat", kind: .variation, load: .loaded, baseId: base.id, context: context
        )

        #expect(OneRepMaxCandidates.promotable(from: [sibling, base, variation]).map(\.id) == [sibling.id])
    }

    @Test("A bodyweight exercise is not promotable")
    func sr_1f6bfab4_ak_f9ng_bodyweightExerciseIsNotPromotable() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let exercise = makeExercise("Push-Up", kind: .accessory, load: .bodyweight, context: context)

        #expect(OneRepMaxCandidates.promotable(from: [exercise]).isEmpty)
    }

    @Test("A time-held bodyweight exercise is not promotable")
    func sr_1f6bfab4_ak_f9ng_timeHeldExerciseIsNotPromotable() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let exercise = makeExercise(
            "Hamstring Stretch", kind: .stretch, load: .bodyweight, target: .time, context: context
        )

        #expect(OneRepMaxCandidates.promotable(from: [exercise]).isEmpty)
    }

    @Test("Ordering is case-insensitive by name")
    func sr_1f6bfab4_ak_f9ng_orderingIsCaseInsensitiveByName() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let zebra = makeExercise("zebra press", kind: .accessory, load: .loaded, context: context)
        let apple = makeExercise("Apple Curl", kind: .accessory, load: .loaded, context: context)
        let mango = makeExercise("mango row", kind: .accessory, load: .loaded, context: context)

        let result = OneRepMaxCandidates.promotable(from: [zebra, apple, mango])
        #expect(result.map(\.id) == [apple.id, mango.id, zebra.id])
    }

    @Test("An empty library yields an empty list")
    func sr_1f6bfab4_ak_f9ng_emptyLibraryYieldsEmptyList() {
        #expect(OneRepMaxCandidates.promotable(from: []).isEmpty)
    }
}
