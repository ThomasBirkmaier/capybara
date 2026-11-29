import Testing
import Foundation
@testable import CapybaraTraining

@Suite("SetWheelOptions — rows of the log sheet's wheels (issue #606)")
struct SetWheelOptionsTests {

    @Test("Weights run from 0 on the step grid up to the floor")
    func sr_ad78b3c0_ak_kwsc_weightsOnGrid() {
        let values = SetWheelOptions.weights(current: 100, stepKg: 2.5)
        #expect(values.first == 0)
        #expect(values[1] == 2.5)
        #expect(values.last == 300)
        #expect(values.contains(100))
        #expect(values == values.sorted())
    }

    @Test("An off-grid current weight stays selectable as its own row")
    func sr_ad78b3c0_ak_kwsc_weightsKeepOffGridValue() {
        let values = SetWheelOptions.weights(current: 101.25, stepKg: 2.5)
        #expect(values.contains(101.25))
        #expect(values.filter { $0 == 101.25 }.count == 1)
        #expect(values == values.sorted())
    }

    @Test("A heavy weight extends the list 40 steps above it")
    func sr_ad78b3c0_ak_kwsc_weightsExtendAboveHeavyLoads() {
        let values = SetWheelOptions.weights(current: 290, stepKg: 2.5)
        #expect(values.last == 390)
    }

    @Test("Fine steps avoid floating drift on the grid")
    func sr_ad78b3c0_ak_kwsc_weightsNoFloatingDrift() {
        let values = SetWheelOptions.weights(current: 0.3, stepKg: 0.1, floorKg: 1)
        #expect(values.contains(0.3))
        #expect(values.filter { $0 == 0.3 }.count == 1)
    }

    @Test("A missing weight or zero step still gives a finite list")
    func sr_ad78b3c0_ak_kwsc_weightsFallbacks() {
        let values = SetWheelOptions.weights(current: nil, stepKg: 0, floorKg: 10)
        #expect(values.first == 0)
        #expect(values.last == 10)
    }

    @Test("Reps reach at least 30 and 10 above the current count")
    func sr_ad78b3c0_ak_tjg1_repsRange() {
        #expect(SetWheelOptions.reps(current: 5).last == 30)
        #expect(SetWheelOptions.reps(current: 25).last == 35)
        #expect(SetWheelOptions.reps(current: -3).first == 0)
    }

    @Test("RPE runs 6 to 10 in halves and keeps an off-list current value")
    func sr_ad78b3c0_ak_tjg1_rpeRange() {
        let plain = SetWheelOptions.rpes(current: 8)
        #expect(plain.count == 9)
        #expect(plain.first == 6)
        #expect(plain.last == 10)
        let none = SetWheelOptions.rpes(current: 0)
        #expect(none.first == 0)
        #expect(none.count == 10)
    }

    // MARK: - Live review K-9

    @Test("Save needs a weight on a weighted set and at least one rep on every reps set")
    func sr_ad78b3c0_ak_zy67_canSaveRequirements() {
        #expect(SetWheelOptions.canSave(target: .reps, load: .loaded, weight: 100, reps: 5))
        #expect(!SetWheelOptions.canSave(target: .reps, load: .loaded, weight: 100, reps: 0))
        #expect(!SetWheelOptions.canSave(target: .reps, load: .loaded, weight: 0, reps: 5))
        #expect(!SetWheelOptions.canSave(target: .reps, load: .loaded, weight: nil, reps: 5))
        // Bodyweight + weight: +0 is a valid set, 0 reps is not.
        #expect(SetWheelOptions.canSave(target: .reps, load: .bodyweightPlus, weight: 0, reps: 8))
        #expect(!SetWheelOptions.canSave(target: .reps, load: .bodyweightPlus, weight: 10, reps: 0))
        #expect(!SetWheelOptions.canSave(target: .reps, load: .bodyweight, weight: nil, reps: 0))
        #expect(SetWheelOptions.canSave(target: .time, load: .bodyweight, weight: nil, reps: 0))
    }

    @Test("A typed weight accepts a comma, a plus and spaces; anything else is nil")
    func sr_ad78b3c0_ak_pw8v_typedWeightParsing() {
        #expect(SetWheelOptions.typedWeight("102,5") == 102.5)
        #expect(SetWheelOptions.typedWeight(" +10 ") == 10)
        #expect(SetWheelOptions.typedWeight("0") == 0)
        #expect(SetWheelOptions.typedWeight("") == nil)
        #expect(SetWheelOptions.typedWeight("abc") == nil)
        #expect(SetWheelOptions.typedWeight("-5") == nil)
        #expect(SetWheelOptions.typedWeight("inf") == nil)
    }
}
