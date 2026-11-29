import Testing
@testable import CapybaraTraining

/// Performance review N7: the one-pass held maximum agrees with the obvious window scan.
struct RideBestsHeldMaximumTests {
    private func scan(_ series: [Int?], seconds: Int) -> Int? {
        guard seconds > 0, series.count >= seconds else { return nil }
        var best: Int?
        for start in 0...(series.count - seconds) {
            let window = series[start..<(start + seconds)]
            guard window.allSatisfy({ $0 != nil }), let low = window.compactMap({ $0 }).min() else { continue }
            best = max(best ?? low, low)
        }
        return best
    }

    @Test func sr_39fe776e_ak_cc3v_examples() {
        #expect(RideBests.heldMaximum([150, 160, 170, 165, 120], seconds: 3) == 160)
        #expect(RideBests.heldMaximum([150, nil, 170, 175, 120], seconds: 3) == 120)
        #expect(RideBests.heldMaximum([150, nil, 170, nil, 120], seconds: 2) == nil)
        #expect(RideBests.heldMaximum([150], seconds: 2) == nil)
        #expect(RideBests.heldMaximum([150, 140], seconds: 0) == nil)
    }

    @Test func sr_39fe776e_ak_cc3v_agreesWithTheWindowScan() {
        var generator = SplitMix(seed: 42)
        for _ in 0..<2_000 {
            let count = Int(generator.next() % 60)
            let series: [Int?] = (0..<count).map { _ in
                generator.next() % 10 == 0 ? nil : Int(generator.next() % 20)
            }
            let seconds = Int(generator.next() % 8)
            #expect(RideBests.heldMaximum(series, seconds: seconds) == scan(series, seconds: seconds))
        }
    }
}

/// A tiny seeded generator, so a failure repeats.
private struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
