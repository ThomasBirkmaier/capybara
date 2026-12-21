import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #1026: Progress › Exercises lists the trained exercises or the whole library, and a
/// search always looks through the whole library.
@Suite("ExerciseListing")
@MainActor
struct ExerciseListingTests {

    private func exercise(
        _ name: String, kind: ExerciseKind = .accessory, shares: [MuscleGroup: Double] = [:],
        in context: ModelContext
    ) -> Exercise {
        let exercise = Exercise()
        exercise.name = name
        exercise.kind = kind
        exercise.muscleShares = shares
        context.insert(exercise)
        return exercise
    }

    @Test("Trained lists the main lifts and the exercises with history, by name")
    func sr_b1423408_ak_ryd6_trainedListsMainLiftsAndHistory() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let squat = exercise("Squat", kind: .mainLift, in: context)
        let row = exercise("Barbell Row", in: context)
        let curl = exercise("Curl", in: context)
        let library = [squat, row, curl]

        let listed = ExerciseListing.listed(
            library, scope: .trained, query: "", group: nil, withHistory: [row.id]
        )
        #expect(listed.map(\.name) == ["Barbell Row", "Squat"])
        #expect(!ExerciseListing.listsLibrary(scope: .trained, query: ""))
        #expect(!ExerciseListing.listsLibrary(scope: .trained, query: "   "))
    }

    @Test("All lists the whole library, filtered by the muscle-group chip")
    func sr_b1423408_ak_c3qh_allFiltersByChip() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let squat = exercise("Squat", kind: .mainLift, shares: [.quads: 0.6, .glutes: 0.4], in: context)
        let legPress = exercise("Leg Press", shares: [.quads: 1.0], in: context)
        let bench = exercise("Bench Press", kind: .mainLift, shares: [.chest: 1.0], in: context)
        let plank = exercise("Plank", in: context)
        let library = [squat, legPress, bench, plank]

        let quads = ExerciseListing.listed(
            library, scope: .all, query: "", group: .quads, withHistory: []
        )
        #expect(quads.map(\.name) == ["Leg Press", "Squat"])
        let every = ExerciseListing.listed(
            library, scope: .all, query: "", group: nil, withHistory: []
        )
        #expect(every.map(\.name) == ["Bench Press", "Leg Press", "Plank", "Squat"])
        #expect(ExerciseListing.listsLibrary(scope: .all, query: ""))
    }

    @Test("a search on Trained finds an untrained exercise, whatever chip is left picked")
    func sr_b1423408_ak_b5jr_searchCoversWholeLibrary() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let squat = exercise("Squat", kind: .mainLift, shares: [.quads: 1.0], in: context)
        let beltSquat = exercise("Belt Squat", shares: [.quads: 1.0], in: context)
        let facePull = exercise("Face Pull", shares: [.shoulders: 1.0], in: context)
        let library = [squat, beltSquat, facePull]

        let hits = ExerciseListing.listed(
            library, scope: .trained, query: "face", group: .quads, withHistory: []
        )
        #expect(hits.map(\.name) == ["Face Pull"])
        #expect(ExerciseListing.listsLibrary(scope: .trained, query: "face"))
        // The same chip under All still filters the search there.
        let filtered = ExerciseListing.listed(
            library, scope: .all, query: "squat", group: .quads, withHistory: []
        )
        #expect(filtered.map(\.name) == ["Belt Squat", "Squat"])
        #expect(ExerciseListing.listed(
            library, scope: .all, query: "face", group: .quads, withHistory: []
        ).isEmpty)
    }
}
