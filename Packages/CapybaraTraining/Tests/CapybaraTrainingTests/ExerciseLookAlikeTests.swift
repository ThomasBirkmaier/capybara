import Testing
import Foundation
@testable import CapybaraTraining

/// Issue #862: a plan's new exercise that may already be in the library, and a new lifting
/// exercise without muscle shares, get a warning — never an error.
@Suite("New exercises that look like library exercises")
struct ExerciseLookAlikeTests {

    static let lateralRaiseID = UUID(uuidString: "C0FFEE00-0000-4000-8000-0000000000A1") ?? UUID()
    static let leanAwayID = UUID(uuidString: "C0FFEE00-0000-4000-8000-0000000000A2") ?? UUID()
    static let frontRaiseID = UUID(uuidString: "C0FFEE00-0000-4000-8000-0000000000A3") ?? UUID()
    static let uprightRowID = UUID(uuidString: "C0FFEE00-0000-4000-8000-0000000000A4") ?? UUID()
    static let rearDeltID = UUID(uuidString: "C0FFEE00-0000-4000-8000-0000000000A5") ?? UUID()
    static let rotationID = UUID(uuidString: "C0FFEE00-0000-4000-8000-0000000000A6") ?? UUID()
    static let hackSquatID = UUID(uuidString: "C0FFEE00-0000-4000-8000-0000000000A7") ?? UUID()

    static func accessory(
        _ id: UUID, _ name: String, _ shares: [String: Double]
    ) -> InterchangePlanLibrary.ExerciseInfo {
        .init(id: id, name: name, kind: .accessory, target: .reps, load: .loaded, muscleShares: shares)
    }

    /// The validator tests' library plus shoulder work, a rehab drill and a leg machine.
    static var library: InterchangePlanLibrary {
        var library = InterchangePlanValidatorTests.library
        library.exercises += [
            accessory(lateralRaiseID, "Lateral Raise", ["shoulders": 0.95, "traps_neck": 0.05]),
            accessory(leanAwayID, "Lean-Away Cable Lateral Raise", ["shoulders": 0.9, "traps_neck": 0.1]),
            accessory(frontRaiseID, "Front Raise", ["shoulders": 1]),
            accessory(uprightRowID, "Upright Row", ["shoulders": 1]),
            accessory(rearDeltID, "Rear Delt Fly", ["shoulders": 0.8, "lats_upper_back": 0.2]),
            .init(
                id: rotationID, name: "Shoulder External Rotation", kind: .rehab, target: .reps, load: .bodyweight,
                muscleShares: ["shoulders": 0.6, "traps_neck": 0.4]
            ),
            accessory(hackSquatID, "Hack Squat", ["quads": 0.45, "glutes": 0.4, "hamstrings": 0.15])
        ]
        return library
    }

    /// The documented example with one more new exercise.
    static func plan(adding exercise: InterchangePlan.NewExercise) throws -> InterchangePlan {
        var plan = try InterchangePlanValidatorTests.fixture()
        plan.newExercises?.append(exercise)
        return plan
    }

    static func validate(
        _ plan: InterchangePlan, library: InterchangePlanLibrary = library
    ) -> InterchangePlanValidation {
        InterchangePlanValidatorTests.validate(plan, library: library)
    }

    static func lookAlikeWarnings(_ validation: InterchangePlanValidation) -> [InterchangePlanIssue] {
        validation.warnings.filter { $0.code == .similarExercise }
    }

    @Test("A name sharing most of its words names the library exercise and its id; the plan stays importable")
    func sr_e58c4672_ak_vchx_similarName() throws {
        let plan = try Self.plan(adding: .init(
            key: "db-raise", name: "Dumbbell Lateral Raises", kind: .accessory, muscleShares: ["chest": 1]
        ))
        let validation = Self.validate(plan)
        #expect(validation.errors.isEmpty)
        #expect(validation.validatedPlan != nil)
        let warning = try #require(Self.lookAlikeWarnings(validation).first)
        #expect(warning.severity == .warning)
        #expect(warning.message.contains("\"Lateral Raise\" (\(Self.lateralRaiseID.uuidString))"))
        #expect(warning.path.contains("Dumbbell Lateral Raises"))
    }

    @Test("English plurals count as the singular when names are compared")
    func sr_e58c4672_ak_vchx_plurals() throws {
        #expect(ExerciseSimilarity.words("Push-Ups") == ["push", "up"])
        #expect(ExerciseSimilarity.words("Bench Presses") == ExerciseSimilarity.words("Bench Press"))
        #expect(ExerciseSimilarity.words("Cable Crunches") == ["cable", "crunch"])
        #expect(ExerciseSimilarity.words("Reverse Flies") == ["reverse", "fly"])
        #expect(ExerciseSimilarity.words("The Lateral Raises with a Band") == ["lateral", "raise", "band"])
        let plan = try Self.plan(adding: .init(
            key: "push-ups", name: "Push-Ups", kind: .accessory, load: .bodyweight, muscleShares: ["chest": 1]
        ))
        let warning = try #require(Self.lookAlikeWarnings(Self.validate(plan)).first)
        #expect(warning.message.contains("\"Push-Up\""))
    }

    @Test("A name in another language is caught by a nearly equal muscle profile")
    func sr_e58c4672_ak_d6pn_similarProfile() throws {
        let plan = try Self.plan(adding: .init(
            key: "seitheben", name: "Seitheben", kind: .accessory, muscleShares: ["shoulders": 1]
        ))
        let warning = try #require(Self.lookAlikeWarnings(Self.validate(plan)).first)
        #expect(warning.message.contains("Lateral Raise"))
    }

    @Test("A new variation is no look-alike of its own base lift")
    func sr_e58c4672_ak_gd38_notTheBaseLift() throws {
        var library = Self.library
        // The base Squat gets exactly the new Paused Squat's profile.
        let squatIndex = try #require(library.exercises.firstIndex { $0.name == "Squat" })
        library.exercises[squatIndex].muscleShares = ["quads": 0.5, "glutes": 0.3, "lower_back_erectors": 0.2]
        let validation = Self.validate(try InterchangePlanValidatorTests.fixture(), library: library)
        #expect(Self.lookAlikeWarnings(validation).isEmpty)
        #expect(validation.warnings.isEmpty)
    }

    @Test("A new variation is no look-alike of a sibling variation by an inherited muscle split alone")
    func sr_e58c4672_ak_ghfc_notASiblingByProfile() throws {
        var library = Self.library
        let squatID = UUID(uuidString: InterchangePlanFixture.squatID) ?? UUID()
        let shares = ["quads": 0.5, "glutes": 0.3, "lower_back_erectors": 0.2]
        library.exercises.append(.init(
            id: UUID(), name: "Pin Squat", kind: .variation, target: .reps, load: .loaded,
            oneRepMaxBaseExerciseId: squatID, oneRepMaxFactor: 0.85, muscleShares: shares
        ))
        // The example's new Paused Squat has exactly these shares.
        #expect(Self.lookAlikeWarnings(Self.validate(try InterchangePlanValidatorTests.fixture(), library: library))
            .isEmpty)
        // An accessory with the same split is no sibling: Pin Squat is named.
        let plan = try Self.plan(adding: .init(
            key: "machine", name: "Pendulum Machine", kind: .accessory, muscleShares: shares
        ))
        let warning = try #require(Self.lookAlikeWarnings(Self.validate(plan, library: library)).first)
        #expect(warning.message.contains("Pin Squat"))
    }

    @Test("Movement work, other words and merely similar profiles raise no look-alike warning")
    func sr_e58c4672_ak_smnz_noFalseAlarm() throws {
        // Exactly the rehab drill's profile; the lifting raises lean elsewhere (cosine ≤ 0.89) and
        // share at most one word in six: nothing is named, the rehab drill least of all.
        let rotation = try Self.plan(adding: .init(
            key: "cable-rotation", name: "Cable Rotation", kind: .accessory,
            muscleShares: ["shoulders": 0.6, "traps_neck": 0.4]
        ))
        let rotationWarnings = Self.lookAlikeWarnings(Self.validate(rotation))
        #expect(!rotationWarnings.contains { $0.message.contains("Shoulder External Rotation") })
        #expect(rotationWarnings.isEmpty)
        // A leg press leans like the hack squat (cosine ≈ 0.98) but isn't one.
        let legPress = try Self.plan(adding: .init(
            key: "leg-press", name: "Leg Press", kind: .accessory,
            muscleShares: ["quads": 0.55, "glutes": 0.3, "hamstrings": 0.15]
        ))
        #expect(Self.lookAlikeWarnings(Self.validate(legPress)).isEmpty)
    }

    @Test("Of many look-alikes the three closest are named: words first, then the profile")
    func sr_e58c4672_ak_j84x_threeClosest() throws {
        let plan = try Self.plan(adding: .init(
            key: "cable-raise", name: "Cable Lateral Raise", kind: .accessory, muscleShares: ["shoulders": 1]
        ))
        let warning = try #require(Self.lookAlikeWarnings(Self.validate(plan)).first)
        let message = warning.message
        // Lateral Raise (2 of 3 words), Lean-Away Cable Lateral Raise (3 of 5), Front Raise (1 of 4,
        // same profile); Upright Row (no word, same profile) is fourth and left out, Rear Delt Fly
        // (profile 0.97) isn't alike.
        let order = ["\"Lateral Raise\"", "\"Lean-Away Cable Lateral Raise\"", "\"Front Raise\""]
        let positions = order.compactMap { message.range(of: $0)?.lowerBound }
        #expect(positions.count == 3)
        #expect(positions == positions.sorted())
        #expect(!message.contains("Upright Row"))
        #expect(!message.contains("Rear Delt Fly"))
    }

    @Test("A new accessory without muscle shares gets a warning; the plan stays importable")
    func sr_85e44eb1_ak_fmhy_missingShares() throws {
        let plan = try Self.plan(adding: .init(key: "landmine", name: "Landmine Press", kind: .accessory))
        let validation = Self.validate(plan)
        #expect(validation.errors.isEmpty)
        #expect(validation.validatedPlan != nil)
        let warning = try #require(validation.warnings.first { $0.code == .missingMuscleShares })
        #expect(warning.message.contains("counts for no muscle group"))
    }

    @Test("Movement work without muscle shares gets no such warning")
    func sr_85e44eb1_ak_p0z1_movementWithoutShares() throws {
        for kind in [ExerciseKind.warmUp, .mobility, .stretch, .rehab] {
            let plan = try Self.plan(adding: .init(key: "drill", name: "Ankle Drill", kind: kind))
            #expect(!Self.validate(plan).warnings.contains { $0.code == .missingMuscleShares }, "\(kind)")
        }
    }
}
