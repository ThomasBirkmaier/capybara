import Testing
import Foundation
@testable import CapybaraTraining

/// `HoldCountdown` — pure countdown math, no container needed (a value type over `Date`/
/// `TimeInterval`). A fixed base `Date` plus offsets keeps every assertion an exact
/// `TimeInterval` comparison.
@Suite("HoldCountdown")
struct HoldCountdownTests {
    private let startedAt = Date(timeIntervalSince1970: 1_000_000)
    private let target: TimeInterval = 60

    @Test("At start, elapsed is 0, remaining is the full target, not finished")
    func sr_9941218f_ak_v8r1_atStart() {
        let countdown = HoldCountdown(target: target, startedAt: startedAt)

        #expect(countdown.elapsed(at: startedAt) == 0)
        #expect(countdown.remaining(at: startedAt) == 60)
        #expect(!countdown.isFinished(at: startedAt))
    }

    @Test("Midway, elapsed and remaining split the target evenly, not finished")
    func sr_9941218f_ak_v8r1_midway() {
        let countdown = HoldCountdown(target: target, startedAt: startedAt)
        let now = startedAt.addingTimeInterval(30)

        #expect(countdown.elapsed(at: now) == 30)
        #expect(countdown.remaining(at: now) == 30)
        #expect(!countdown.isFinished(at: now))
    }

    @Test("At the exact boundary, elapsed reaches the target, remaining hits 0, finished")
    func sr_9941218f_ak_v8r1_atBoundary() {
        let countdown = HoldCountdown(target: target, startedAt: startedAt)
        let now = startedAt.addingTimeInterval(60)

        #expect(countdown.elapsed(at: now) == 60)
        #expect(countdown.remaining(at: now) == 0)
        #expect(countdown.isFinished(at: now))
    }

    @Test("Past the end, elapsed clamps to the target, remaining stays 0, finished")
    func sr_9941218f_ak_v8r1_pastTheEnd() {
        let countdown = HoldCountdown(target: target, startedAt: startedAt)
        let now = startedAt.addingTimeInterval(70)

        #expect(countdown.elapsed(at: now) == 60)
        #expect(countdown.remaining(at: now) == 0)
        #expect(countdown.isFinished(at: now))
    }

    @Test("Before start, elapsed floors at 0, remaining is the full target, not finished")
    func sr_9941218f_ak_v8r1_beforeStart() {
        let countdown = HoldCountdown(target: target, startedAt: startedAt)
        let now = startedAt.addingTimeInterval(-5)

        #expect(countdown.elapsed(at: now) == 0)
        #expect(countdown.remaining(at: now) == 60)
        #expect(!countdown.isFinished(at: now))
    }
}
