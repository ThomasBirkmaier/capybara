import Testing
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
}
