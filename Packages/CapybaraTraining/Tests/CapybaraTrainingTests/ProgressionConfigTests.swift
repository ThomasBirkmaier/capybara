import Testing
import Foundation
@testable import CapybaraTraining

/// `ProgressionConfig.init(from:)` legacy decode: older `progressionData` blobs may lack newer
/// keys entirely, so every field falls back through `decodeIfPresent ?? 0` (compare
/// `SetPlanTests`' "Old JSON without the durationSeconds key decodes as nil", which pins the same
/// class of compat for `SetPlan`).
@Suite("ProgressionConfig legacy decode")
struct ProgressionConfigTests {

    @Test("Empty JSON decodes to all-zero defaults")
    func sr_091e5274_ak_d63q_emptyJSONDecodesDefaults() throws {
        let decoded = try JSONDecoder().decode(ProgressionConfig.self, from: Data("{}".utf8))
        #expect(decoded == ProgressionConfig())
        #expect(decoded.weightDeltaAbsolute == 0)
        #expect(decoded.rirDelta == 0)
        #expect(decoded.setsDelta == 0)
        #expect(decoded.repsDelta == 0)
    }

    @Test("Partial JSON decodes present keys and defaults the rest")
    func sr_091e5274_ak_d63q_partialJSONDecodesPresentKeysDefaultsRest() throws {
        let json = #"{"rirDelta":-1.5,"setsDelta":2}"#
        let decoded = try JSONDecoder().decode(ProgressionConfig.self, from: Data(json.utf8))
        #expect(decoded.rirDelta == -1.5)
        #expect(decoded.setsDelta == 2)
        // Missing keys fall back to the defaults, not garbage/crash.
        #expect(decoded.weightDeltaAbsolute == 0)
        #expect(decoded.repsDelta == 0)
    }

    @Test("Full round-trip through encode/decode stays lossless")
    func sr_091e5274_ak_d63q_fullRoundTripIsLossless() throws {
        var config = ProgressionConfig()
        config.weightDeltaAbsolute = 2.5
        config.rirDelta = -0.5
        config.setsDelta = 1
        config.repsDelta = 3

        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(ProgressionConfig.self, from: data)
        #expect(decoded == config)
    }
}
