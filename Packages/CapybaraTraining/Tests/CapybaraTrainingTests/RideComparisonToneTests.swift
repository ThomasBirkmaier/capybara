import Foundation
import Testing
@testable import CapybaraTraining

/// Issue #1094: the comparison with the last ride colours only a change beyond the noise.
@Suite("RideComparisonTone")
struct RideComparisonToneTests {

    private func delta(_ current: Double, _ previous: Double) throws -> RideAnalysis.Delta {
        try #require(RideAnalysis.Delta(current, previous))
    }

    @Test("Decoupling 0.1 points higher stays grey")
    func sr_1bfe14_ak_mmgf_smallChangeIsGrey() throws {
        #expect(try RideComparisonTone.tone(of: delta(3.0, 2.9), .decoupling) == .steady)
        #expect(try RideComparisonTone.tone(of: delta(142, 144), .heartRate) == .steady)
        #expect(try RideComparisonTone.tone(of: delta(1.50, 1.50), .efficiency) == .steady)
    }

    @Test("Decoupling 1 point higher is worse, heart rate 3 bpm lower is better")
    func sr_1bfe14_ak_kq19_clearChangesAreColoured() throws {
        #expect(try RideComparisonTone.tone(of: delta(3.9, 2.9), .decoupling) == .worse)
        #expect(try RideComparisonTone.tone(of: delta(1.9, 2.9), .decoupling) == .better)
        #expect(try RideComparisonTone.tone(of: delta(141, 144), .heartRate) == .better)
        #expect(try RideComparisonTone.tone(of: delta(147, 144), .heartRate) == .worse)
    }

    @Test("Efficiency colours from 3 % of the last ride's")
    func sr_1bfe14_ak_v4pc_efficiencyFromThreePercent() throws {
        #expect(try RideComparisonTone.tone(of: delta(1.545, 1.5), .efficiency) == .better)
        #expect(try RideComparisonTone.tone(of: delta(1.5435, 1.5), .efficiency) == .steady)
        #expect(try RideComparisonTone.tone(of: delta(1.455, 1.5), .efficiency) == .worse)
    }
}
