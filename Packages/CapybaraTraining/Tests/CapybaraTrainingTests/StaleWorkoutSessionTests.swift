import Testing
import Foundation
@testable import CapybaraTraining

/// `StaleWorkoutSession`: the pure staleness gate that lets a stranded minimized session self-heal
/// (issue #254) when its `dayId` no longer resolves to a live `TrainingDay`.
@Suite("StaleWorkoutSession")
struct StaleWorkoutSessionTests {

    @Test("A nil state is never stale (no session at all)")
    func sr_8951dff8_ak_jsr5_nilStateNotStale() {
        #expect(!StaleWorkoutSession.isStale(state: nil, liveDayIDs: [UUID()]))
    }

    @Test("A state whose day is still live is not stale")
    func sr_8951dff8_ak_jsr5_liveDayNotStale() {
        let day = UUID()
        let state = ActiveWorkoutState.running(dayId: day, startedAt: Date())
        #expect(!StaleWorkoutSession.isStale(state: state, liveDayIDs: [day, UUID()]))
    }

    @Test("A state whose day was deleted is stale")
    func sr_8951dff8_ak_jsr5_missingDayStale() {
        let state = ActiveWorkoutState.running(dayId: UUID(), startedAt: Date())
        #expect(StaleWorkoutSession.isStale(state: state, liveDayIDs: [UUID(), UUID()]))
    }

    @Test("A present state against no live days is stale")
    func sr_8951dff8_ak_jsr5_emptyLiveDaysStale() {
        let state = ActiveWorkoutState.running(dayId: UUID(), startedAt: Date())
        #expect(StaleWorkoutSession.isStale(state: state, liveDayIDs: []))
    }
}
