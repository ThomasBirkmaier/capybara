import Foundation
import Testing
@testable import CapybaraTraining

/// Issue #896: paired devices found again under a new identifier, or reported not found.
struct MissingSensorSearchTests {
    private static let trainer = UUID()
    private static let strap = UUID()

    private static var paired: PairedSensors {
        PairedSensors(devices: [
            .trainer: .init(id: trainer, name: "KICKR CORE 1A2B"),
            .heartRate: .init(id: strap, name: "Polar H10 9C8D7E6F")
        ])
    }

    @Test("A paired device under a new identifier is recognised by name and service, nothing else is")
    func sr_fed1c86e_ak_mn20_recognisedByName() {
        let paired = Self.paired
        let found = UUID()
        let all = Set(PairedSensors.Role.allCases)
        #expect(paired.recognized(id: found, name: "KICKR CORE 1A2B", offering: [.trainer, .powerMeter], notConnected: all)
            == .trainer)
        #expect(paired.recognized(id: found, name: " Polar H10 9C8D7E6F ", offering: [.heartRate], notConnected: all)
            == .heartRate)
        // No name, another name, without the role's service.
        #expect(paired.recognized(id: found, name: nil, offering: [.trainer], notConnected: all) == nil)
        #expect(paired.recognized(id: found, name: "  ", offering: [.trainer], notConnected: all) == nil)
        #expect(paired.recognized(id: found, name: "KICKR CORE 9Z9Z", offering: [.trainer], notConnected: all) == nil)
        #expect(paired.recognized(id: found, name: "KICKR CORE 1A2B", offering: [.heartRate], notConnected: all) == nil)
        // The paired trainer is connected: a namesake isn't taken for it.
        #expect(paired.recognized(id: found, name: "KICKR CORE 1A2B", offering: [.trainer], notConnected: [.heartRate])
            == nil)
        // A device paired under its own identifier is never taken for another role.
        #expect(paired.recognized(id: Self.strap, name: "KICKR CORE 1A2B", offering: [.trainer], notConnected: all)
            == nil)
        #expect(paired.recognized(id: Self.trainer, name: "KICKR CORE 1A2B", offering: [.trainer], notConnected: all)
            == nil)
        // Nothing paired for the role.
        #expect(paired.recognized(id: found, name: "ASSIOMA 123", offering: [.powerMeter], notConnected: all) == nil)
    }

    @Test("The search for missing devices ends after 30 seconds and names those it didn't find")
    func sr_fed1c86e_ak_tnyc_notFoundAfterTimeout() {
        #expect(MissingSensorSearch.timeout == 30)
        var search = MissingSensorSearch()
        #expect(!search.isSearching)
        #expect(search.expired(at: 1_000).isEmpty)

        search.look(for: [Self.trainer, Self.strap], at: 100)
        #expect(search.isSearching)
        #expect(search.endsAt == 130)
        // Asking again later keeps the first start.
        search.look(for: [Self.trainer, Self.strap], at: 120)
        #expect(search.endsAt == 130)
        search.found(Self.strap)
        #expect(search.expired(at: 129.9).isEmpty)
        #expect(search.isSearching)
        #expect(search.expired(at: 130) == [Self.trainer])
        #expect(!search.isSearching)
        #expect(search.endsAt == nil)
        #expect(search.expired(at: 200).isEmpty)

        // Every device found: the search ends, nothing is reported.
        search.look(for: [Self.trainer], at: 300)
        search.found(Self.trainer)
        #expect(!search.isSearching)
        #expect(search.expired(at: 400).isEmpty)

        // Nothing to look for ends a running search; a new one starts afresh.
        search.look(for: [Self.trainer], at: 500)
        search.look(for: [], at: 510)
        #expect(!search.isSearching)
        #expect(search.endsAt == nil)
        search.look(for: [Self.strap], at: 600)
        #expect(search.endsAt == 630)
        search.stop()
        #expect(search.expired(at: 700).isEmpty)
    }
}
