import Testing
@testable import CapybaraTraining

/// Issue #1147: Back from the page a tab-switching link opened leads to the tab it was tapped on.
@Suite("TabReturnTrip")
struct TabReturnTripTests {

    @Test("One step back from the page a link opened on another tab returns to the link's tab")
    func sr_d5791d91_ak_n813_oneStepBackReturns() throws {
        // A week on Progress › Block › Done opens the block as the only page in Plan.
        let trip = try #require(TabReturnTrip(origin: .progress, destination: .planning, depth: 1))
        #expect(trip.outcome(tab: .planning, oldCount: 1, newCount: 0) == .returns)
        // On top of a coached athlete's page: Back from the block returns, too.
        let onAthlete = try #require(TabReturnTrip(origin: .progress, destination: .planning, depth: 2))
        #expect(onAthlete.outcome(tab: .planning, oldCount: 2, newCount: 1) == .returns)
        #expect(onAthlete.stands(whileShowing: .planning))
    }

    @Test("Deeper and back to the landing page stays; one more step returns")
    func sr_d5791d91_ak_cbj1_deeperAndBackStays() throws {
        let trip = try #require(TabReturnTrip(origin: .start, destination: .planning, depth: 1))
        #expect(trip.outcome(tab: .planning, oldCount: 1, newCount: 2) == .stays)
        #expect(trip.outcome(tab: .planning, oldCount: 2, newCount: 1) == .stays)
        // Another tab's path changing doesn't touch the trip.
        #expect(trip.outcome(tab: .start, oldCount: 3, newCount: 0) == .stays)
        #expect(trip.outcome(tab: .planning, oldCount: 1, newCount: 0) == .returns)
    }

    @Test("Another tab, a jump to the root or a replaced path ends the trip")
    func sr_d5791d91_ak_fgsk_otherWaysEndTheTrip() throws {
        let trip = try #require(TabReturnTrip(origin: .progress, destination: .planning, depth: 1))
        #expect(!trip.stands(whileShowing: .progress))
        #expect(!trip.stands(whileShowing: .ride))
        // A tap on the Plan tab's symbol from three pages deep pops them all at once.
        #expect(trip.outcome(tab: .planning, oldCount: 3, newCount: 0) == .ends)
        let deeper = try #require(TabReturnTrip(origin: .progress, destination: .planning, depth: 2))
        #expect(deeper.outcome(tab: .planning, oldCount: 2, newCount: 0) == .ends)
    }

    @Test("A link that stays on its tab or opens no page has no way back to return")
    func sr_d5791d91_ak_mdc0_noTripWithoutTabSwitchOrPage() {
        #expect(TabReturnTrip(origin: .planning, destination: .planning, depth: 1) == nil)
        // "Progress" on a coached athlete's page opens Progress at its root.
        #expect(TabReturnTrip(origin: .planning, destination: .progress, depth: 0) == nil)
    }
}
