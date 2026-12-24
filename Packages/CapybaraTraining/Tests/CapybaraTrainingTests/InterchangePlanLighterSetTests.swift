import Foundation
import Testing
@testable import CapybaraTraining

/// Issue #1117: a plan row may leave its RPE out — a lighter set, such as a ramp-up before the
/// work sets, that the app doesn't count among the sets before.
@Suite("Plan rows without RPE (#1117)")
struct InterchangePlanLighterSetTests {

    /// The documented example with `rows` before week 1's first squat sets (by default two
    /// lighter rows of 60 and 100 kg without RPE).
    static func withRows(
        _ rows: [InterchangePlan.PlannedSet] = [.init(reps: 5, rpe: 0, weight: 60), .init(reps: 3, rpe: 0, weight: 100)],
        atEnd: Bool = false
    ) throws -> InterchangePlan {
        var plan = try InterchangePlanValidatorTests.fixture()
        var slots = try #require(plan.weeks[0].days[0].exercises)
        if atEnd {
            slots[0].sets.append(contentsOf: rows)
        } else {
            slots[0].sets.insert(contentsOf: rows, at: 0)
        }
        plan.weeks[0].days[0].exercises = slots
        return plan
    }

    @Test("A row reads without \"rpe\" and is written without one")
    func sr_e849ed8e_ak_k4m2_decodesAndEncodesWithoutRPE() throws {
        let row = try JSONDecoder().decode(InterchangePlan.PlannedSet.self, from: Data(#"{"reps":5,"weight":60}"#.utf8))
        #expect(row == InterchangePlan.PlannedSet(reps: 5, rpe: 0, weight: 60))
        let written = String(decoding: try JSONEncoder().encode(row), as: UTF8.self)
        #expect(!written.contains("rpe"))
        let rated = String(decoding: try JSONEncoder().encode(InterchangePlan.PlannedSet(reps: 5, rpe: 8)), as: UTF8.self)
        #expect(rated.contains(#""rpe":8"#))
    }

    @Test("A main-lift row without RPE is valid with its kg before the work sets")
    func sr_e849ed8e_ak_k4m2_lighterRowsBeforeTheWorkSetsAreValid() throws {
        let validation = InterchangePlanValidatorTests.validate(try Self.withRows())
        #expect(validation.errors.isEmpty, "\(validation.errors)")
        #expect(validation.validatedPlan != nil)
    }

    @Test("A main-lift row without RPE needs kg, comes before the work sets, and isn't an AMRAP")
    func sr_e849ed8e_ak_q3rh_lighterRowRules() throws {
        let withoutKg = try Self.withRows([.init(reps: 5, rpe: 0)])
        #expect(InterchangePlanValidatorTests.errorCodes(withoutKg) == [.weightMissing])

        let afterWork = try Self.withRows([.init(reps: 5, rpe: 0, weight: 60)], atEnd: true)
        let errors = InterchangePlanValidatorTests.validate(afterWork).errors
        #expect(errors.map(\.code) == [.rpeOutOfRange])
        #expect(errors.first?.message.contains("before the work sets") == true)

        let amrap = try Self.withRows([.init(reps: 5, rpe: 0, weight: 60, isAMRAP: true)])
        #expect(InterchangePlanValidatorTests.errorCodes(amrap) == [.rpeOutOfRange])

        // A row with an RPE still derives its weight from the block 1RM.
        let rated = try Self.withRows([.init(reps: 5, rpe: 7, weight: 60)])
        #expect(InterchangePlanValidatorTests.errorCodes(rated) == [.weightNotAllowed])
    }

    @Test("The stored row keeps its kg without RPE, and only rows with an RPE drop theirs")
    func sr_e849ed8e_ak_wsqs_storedRow() {
        let lighter = InterchangePlan.PlannedSet(reps: 5, rpe: 0, weight: 60)
            .setPlan(target: .reps, load: .loaded, plansAgainstOneRepMax: true)
        #expect(lighter == SetPlan(reps: 5, rpe: 0, weight: 60))
        let work = InterchangePlan.PlannedSet(reps: 5, rpe: 8, weight: 60)
            .setPlan(target: .reps, load: .loaded, plansAgainstOneRepMax: true)
        #expect(work == SetPlan(reps: 5, rpe: 8, weight: nil))
    }
}
