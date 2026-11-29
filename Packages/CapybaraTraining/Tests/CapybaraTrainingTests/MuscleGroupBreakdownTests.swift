import Testing
import Foundation
@testable import CapybaraTraining

/// The per-muscle drill-down (issue #297): which exercises feed a muscle group and each one's
/// share of that group's tonnage, derived from `Result.links` (full cross-group attribution) —
/// pure math over a hand-built `TonnageDistribution.Result`, no container needed.
@Suite("MuscleGroupBreakdown")
@MainActor
struct MuscleGroupBreakdownTests {

    private let squatId = UUID()
    private let benchId = UUID()
    private let legExtId = UUID()

    /// Low-Bar Squat (2000 kg, 75 % quads / 25 % back), Bench (1000 kg, chest) and Leg Extension
    /// (500 kg, quads). Groups: quads 2000, chest 1000, back 500; total 3500. The squat's tonnage
    /// crosses into two groups via two links.
    private var sample: TonnageDistribution.Result {
        TonnageDistribution.Result(
            total: 3500,
            strainTotal: 0,
            groups: [
                TonnageDistribution.GroupSlice(group: .quads, tonnage: 2000, share: 2000 / 3500),
                TonnageDistribution.GroupSlice(group: .chest, tonnage: 1000, share: 1000 / 3500),
                TonnageDistribution.GroupSlice(group: .latsUpperBack, tonnage: 500, share: 500 / 3500)
            ],
            exercises: [
                TonnageDistribution.ExerciseSlice(
                    exerciseId: squatId, name: "Low-Bar Squat", tonnage: 2000, strain: 0, groupIndex: 0
                ),
                TonnageDistribution.ExerciseSlice(
                    exerciseId: benchId, name: "Bench", tonnage: 1000, strain: 0, groupIndex: 1
                ),
                TonnageDistribution.ExerciseSlice(
                    exerciseId: legExtId, name: "Leg Extension", tonnage: 500, strain: 0, groupIndex: 0
                )
            ],
            links: [
                TonnageDistribution.Link(groupIndex: 0, exerciseIndex: 0, tonnage: 1500), // squat → quads
                TonnageDistribution.Link(groupIndex: 2, exerciseIndex: 0, tonnage: 500),  // squat → back
                TonnageDistribution.Link(groupIndex: 1, exerciseIndex: 1, tonnage: 1000), // bench → chest
                TonnageDistribution.Link(groupIndex: 0, exerciseIndex: 2, tonnage: 500)   // legExt → quads
            ]
        )
    }

    @Test("an exercise split across two groups appears in both with its partial tonnage")
    func sr_30bd34a2_ak_t94n_splitExerciseAppearsInBothGroups() throws {
        let quads = MuscleGroupBreakdown.contributions(in: sample, groupIndex: 0)
        let back = MuscleGroupBreakdown.contributions(in: sample, groupIndex: 2)

        let squatInQuads = try #require(quads.first { $0.exerciseId == squatId })
        let squatInBack = try #require(back.first { $0.exerciseId == squatId })
        // The squat's 2000 kg splits 75/25: 1500 kg into quads, 500 kg into back — its partial
        // tonnage in each, never its full total.
        #expect(squatInQuads.tonnage == 1500)
        #expect(squatInBack.tonnage == 500)
        // Back is fed by the squat alone, so its slice is the whole group.
        #expect(back.map(\.exerciseId) == [squatId])
        #expect(squatInBack.share == 1)
    }

    @Test("contributions sort heaviest-first and carry a share of the group total")
    func sr_30bd34a2_ak_t94n_sortOrderAndShare() {
        let quads = MuscleGroupBreakdown.contributions(in: sample, groupIndex: 0)
        // Quads total 2000: squat 1500 (0.75) ahead of leg extension 500 (0.25).
        #expect(quads.map(\.exerciseId) == [squatId, legExtId])
        #expect(quads.map(\.tonnage) == [1500, 500])
        #expect(abs(quads[0].share - 0.75) < 0.0001)
        #expect(abs(quads[1].share - 0.25) < 0.0001)
    }

    @Test("equal tonnages break the tie on name, ascending")
    func sr_30bd34a2_ak_t94n_nameTieBreak() {
        let result = TonnageDistribution.Result(
            total: 1000, strainTotal: 0,
            groups: [TonnageDistribution.GroupSlice(group: .chest, tonnage: 1000, share: 1)],
            exercises: [
                TonnageDistribution.ExerciseSlice(
                    exerciseId: UUID(), name: "Weighted Dip", tonnage: 500, strain: 0, groupIndex: 0
                ),
                TonnageDistribution.ExerciseSlice(
                    exerciseId: UUID(), name: "Bench", tonnage: 500, strain: 0, groupIndex: 0
                )
            ],
            links: [
                TonnageDistribution.Link(groupIndex: 0, exerciseIndex: 0, tonnage: 500),
                TonnageDistribution.Link(groupIndex: 0, exerciseIndex: 1, tonnage: 500)
            ]
        )
        #expect(MuscleGroupBreakdown.contributions(in: result, groupIndex: 0).map(\.name)
            == ["Bench", "Weighted Dip"])
    }

    @Test("the unassigned (group == nil) bucket lists its shares-less exercises")
    func sr_30bd34a2_ak_t94n_unassignedBucket() {
        // Rows feed the lats group; the Farmer's Walk has no shares and lands in the nil bucket.
        let result = TonnageDistribution.Result(
            total: 5000, strainTotal: 0,
            groups: [
                TonnageDistribution.GroupSlice(group: .latsUpperBack, tonnage: 1000, share: 0.2),
                TonnageDistribution.GroupSlice(group: nil, tonnage: 4000, share: 0.8)
            ],
            exercises: [
                TonnageDistribution.ExerciseSlice(
                    exerciseId: UUID(), name: "Rows", tonnage: 1000, strain: 0, groupIndex: 0
                ),
                TonnageDistribution.ExerciseSlice(
                    exerciseId: UUID(), name: "Farmer's Walk", tonnage: 4000, strain: 0, groupIndex: 1
                )
            ],
            links: [
                TonnageDistribution.Link(groupIndex: 0, exerciseIndex: 0, tonnage: 1000),
                TonnageDistribution.Link(groupIndex: 1, exerciseIndex: 1, tonnage: 4000)
            ]
        )
        let unassigned = MuscleGroupBreakdown.contributions(in: result, groupIndex: 1)
        #expect(unassigned.map(\.name) == ["Farmer's Walk"])
        #expect(unassigned.first?.share == 1)
    }

    @Test("a zero-tonnage group (strain-only bucket) yields no contributions")
    func sr_30bd34a2_ak_t94n_zeroTotalGuard() {
        // A strain-only "No group" bucket: tonnage 0, its member reaches the distribution via
        // strain alone and so carries no tonnage link.
        let result = TonnageDistribution.Result(
            total: 1500, strainTotal: 4,
            groups: [
                TonnageDistribution.GroupSlice(group: .quads, tonnage: 1500, share: 1),
                TonnageDistribution.GroupSlice(group: nil, tonnage: 0, share: 0)
            ],
            exercises: [
                TonnageDistribution.ExerciseSlice(
                    exerciseId: UUID(), name: "Squat", tonnage: 1500, strain: 3, groupIndex: 0
                ),
                TonnageDistribution.ExerciseSlice(
                    exerciseId: UUID(), name: "Ab Wheel", tonnage: 0, strain: 1, groupIndex: 1
                )
            ],
            links: [TonnageDistribution.Link(groupIndex: 0, exerciseIndex: 0, tonnage: 1500)]
        )
        #expect(MuscleGroupBreakdown.contributions(in: result, groupIndex: 1).isEmpty)
    }

    @Test("an out-of-range index yields no contributions")
    func sr_30bd34a2_ak_t94n_outOfRangeGuard() {
        #expect(MuscleGroupBreakdown.contributions(in: sample, groupIndex: 99).isEmpty)
        #expect(MuscleGroupBreakdown.contributions(in: .empty, groupIndex: 0).isEmpty)
    }
}
