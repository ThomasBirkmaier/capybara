import Testing
import Foundation
@testable import CapybaraTraining

/// `AppTabRouting`: the initial-tab resolution (DEBUG override vs. restored/defaulted storage)
/// and the persistence gate behind `AppRouter`.
@Suite("AppTabRouting")
struct AppTabRoutingTests {

    @Test("A DEBUG override wins over stored state and does not persist")
    func sr_c1f657a0_ak_dp3m_overrideWinsAndDoesNotPersist() {
        let result = AppTabRouting.initialSelection(initialTab: .ride, storedRaw: "planning")
        #expect(result.tab == .ride)
        #expect(result.persists == false)
    }

    @Test("No override restores the stored tab and persists")
    func sr_c1f657a0_ak_hqvb_noOverrideRestoresStoredTab() {
        let result = AppTabRouting.initialSelection(initialTab: nil, storedRaw: "planning")
        #expect(result.tab == .planning)
        #expect(result.persists == true)
    }

    @Test("A stored former History tab restores to the Plan tab, a former Settings tab to Today (#515)")
    func sr_c1f657a0_ak_hqvb_formerTabsRestoreToTheirNewHome() {
        #expect(AppTabRouting.initialSelection(initialTab: nil, storedRaw: "history").tab == .planning)
        #expect(AppTabRouting.initialSelection(initialTab: nil, storedRaw: "settings").tab == .start)
        #expect(AppTab.allCases == [.start, .planning, .ride, .progress])
    }

    @Test("No override and no stored value falls back to .start")
    func sr_c1f657a0_ak_hqvb_noOverrideNoStoredValueFallsBackToStart() {
        let result = AppTabRouting.initialSelection(initialTab: nil, storedRaw: nil)
        #expect(result.tab == .start)
        #expect(result.persists == true)
    }

    @Test("An unrecognized stored value falls back to .start")
    func sr_c1f657a0_ak_hqvb_unrecognizedStoredValueFallsBackToStart() {
        let result = AppTabRouting.initialSelection(initialTab: nil, storedRaw: "garbage")
        #expect(result.tab == .start)
        #expect(result.persists == true)
    }

    @Test("shouldPersist is false when persistence is disabled")
    func sr_c1f657a0_ak_dp3m_shouldPersistFalseWhenDisabled() {
        #expect(AppTabRouting.shouldPersist(persistsSelection: false, newTab: .planning, oldTab: .start) == false)
    }

    @Test("shouldPersist is false when the tab didn't change")
    func sr_c1f657a0_ak_dp3m_shouldPersistFalseWhenUnchanged() {
        #expect(
            AppTabRouting.shouldPersist(persistsSelection: true, newTab: .planning, oldTab: .planning) == false
        )
    }

    @Test("shouldPersist is true when persistence is enabled and the tab changed")
    func sr_c1f657a0_ak_dp3m_shouldPersistTrueWhenEnabledAndChanged() {
        #expect(AppTabRouting.shouldPersist(persistsSelection: true, newTab: .planning, oldTab: .start) == true)
    }

    @Test("selectedTabKey matches the UserDefaults key used by the app")
    func sr_c1f657a0_ak_hqvb_selectedTabKeyMatchesExpectedValue() {
        #expect(AppTabRouting.selectedTabKey == "selectedTab")
    }

    @Test("A widget tap or an import leaves a session with a stopwatch on screen, any other one it leaves (#1114)")
    func sr_89835c18_ak_shb5_startedSessionStays() {
        let ride = UUID()
        func stays(_ day: UUID?, on tab: AppTab?, selected: AppTab, stopwatch: UUID?) -> Bool {
            AppTabRouting.staysOnSession(
                sessionDayID: day, sessionTab: tab, selectedTab: selected, stopwatchDayID: stopwatch
            )
        }
        for tab in AppTab.allCases {
            #expect(stays(ride, on: tab, selected: tab, stopwatch: ride))
        }
        // Not started, another day's stopwatch, or its screen isn't the one in sight.
        #expect(!stays(ride, on: .ride, selected: .ride, stopwatch: nil))
        #expect(!stays(ride, on: .ride, selected: .ride, stopwatch: UUID()))
        #expect(!stays(ride, on: .ride, selected: .planning, stopwatch: ride))
        #expect(!stays(nil, on: nil, selected: .ride, stopwatch: ride))
        #expect(!stays(nil, on: nil, selected: .ride, stopwatch: nil))
    }

    @Test("An import closes the changed block's Plan pages, but never one at or below a started session (#1114)")
    func sr_89835c18_ak_g4m4_importKeepsStartedSessionsPage() {
        // Without a started session: from the block's page up, or all of them.
        #expect(AppTabRouting.planPagesKept(pageCount: 3, blockPages: [1], session: nil) == 1)
        #expect(AppTabRouting.planPagesKept(pageCount: 3, blockPages: [], session: nil) == 0)
        // The session lies on the block's page, or on another block's.
        #expect(AppTabRouting.planPagesKept(pageCount: 2, blockPages: [0], session: 1) == 2)
        #expect(AppTabRouting.planPagesKept(pageCount: 2, blockPages: [], session: 1) == 2)
        // The block's page was opened above the session, also when it lies below it as well.
        #expect(AppTabRouting.planPagesKept(pageCount: 4, blockPages: [2], session: 1) == 2)
        #expect(AppTabRouting.planPagesKept(pageCount: 4, blockPages: [0, 2], session: 1) == 2)
    }
}
