import Foundation
import Testing
@testable import CapybaraTraining

/// `UnitSystem` — the display/entry-boundary conversion between canonical kg storage and the
/// athlete's preferred unit. Storage and engines never see this type; it exists purely to
/// convert at format/entry time (see `IOSFormatTests` for the formatting side).
@Suite("UnitSystem")
struct UnitSystemTests {

    @Test("kg is the identity conversion both ways")
    func sr_3357b654_ak_z4tf_kgIsIdentity() {
        #expect(UnitSystem.kg.fromKg(100) == 100)
        #expect(UnitSystem.kg.toKg(100) == 100)
    }

    @Test("lb round-trips through the exact conversion factor")
    func sr_3357b654_ak_z4tf_lbRoundTrips() {
        let kg = 100.0
        let lb = UnitSystem.lb.fromKg(kg)
        #expect(abs(lb - kg / 0.45359237) < 0.0000001)
        #expect(abs(UnitSystem.lb.toKg(lb) - kg) < 0.0000001)
    }

    @Test("fromKg/toKg use the documented exact factor: 1 lb = 0.45359237 kg")
    func sr_3357b654_ak_z4tf_exactFactor() {
        // 1 lb in kg.
        #expect(abs(UnitSystem.lb.toKg(1) - 0.45359237) < 0.00000001)
        // 1 kg in lb.
        #expect(abs(UnitSystem.lb.fromKg(1) - (1 / 0.45359237)) < 0.00000001)
    }

    @Test("unitLabel is the short unit string")
    func sr_3357b654_ak_b6ct_unitLabels() {
        #expect(UnitSystem.kg.unitLabel == "kg")
        #expect(UnitSystem.lb.unitLabel == "lb")
    }

    @Test("weightStepOptions differ per unit, values in the unit itself")
    func sr_3357b654_ak_b6ct_stepOptionsPerUnit() {
        #expect(UnitSystem.kg.weightStepOptions == [1, 1.25, 2.5, 5])
        #expect(UnitSystem.lb.weightStepOptions == [1.25, 2.5, 5, 10])
    }

    @Test("defaultWeightStep is 2.5 kg / 5 lb")
    func sr_3357b654_ak_b6ct_defaultStepPerUnit() {
        #expect(UnitSystem.kg.defaultWeightStep == 2.5)
        #expect(UnitSystem.lb.defaultWeightStep == 5)
    }

    @Test("oneRMIncrementKg is 0.5 for kg and 2.5 lb expressed in kg for lb")
    func sr_3357b654_ak_b6ct_oneRMIncrementValues() {
        #expect(UnitSystem.kg.oneRMIncrementKg == 0.5)
        #expect(abs(UnitSystem.lb.oneRMIncrementKg - 2.5 * 0.45359237) < 0.00000001)
    }

    @Test("A new install starts in pounds only where the region measures in US customary units")
    func sr_3357b654_ak_s24c_startingUnitFromRegion() {
        #expect(UnitSystem.startingUnit(for: .us) == .lb)
        #expect(UnitSystem.startingUnit(for: .metric) == .kg)
        #expect(UnitSystem.startingUnit(for: .uk) == .kg)
        #expect(UnitSystem.startingUnit(for: Locale(identifier: "en_US").measurementSystem) == .lb)
        #expect(UnitSystem.startingUnit(for: Locale(identifier: "de_DE").measurementSystem) == .kg)
    }
}
