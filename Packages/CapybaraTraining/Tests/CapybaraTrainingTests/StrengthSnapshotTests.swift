import Testing
import Foundation
@testable import CapybaraTraining

/// `StrengthSnapshot.oneRepMaxes`/`.oneRMSources`: the typed accessors' empty-write branch
/// (issue #324) — assigning `[:]` after populating must collapse the backing `Data` back to
/// `nil` (the `isEmpty ? nil : encode` branch in each setter), not leave a stale encoded blob
/// behind. Pins the post-#320/post-#344 shape: reads resolve through `DecodeCache`, so a nil
/// blob short-circuits to the `[:]` fallback without a decode.
@MainActor
@Suite("StrengthSnapshot typed accessors")
struct StrengthSnapshotTests {

    @Test("clearing oneRepMaxes to [:] resets the backing Data to nil, not a stale blob")
    func sr_4c87ce8b_ak_npp3_oneRepMaxesEmptyWriteResetsBackingData() {
        let snapshot = StrengthSnapshot()
        let squat = UUID()
        snapshot.oneRepMaxes = [squat: 150]
        #expect(snapshot.oneRepMaxesData != nil)

        snapshot.oneRepMaxes = [:]
        #expect(snapshot.oneRepMaxesData == nil)
        #expect(snapshot.oneRepMaxes == [:])
    }

    @Test("clearing oneRMSources to [:] resets the backing Data to nil, not a stale blob")
    func sr_4c87ce8b_ak_npp3_oneRMSourcesEmptyWriteResetsBackingData() {
        let snapshot = StrengthSnapshot()
        let squat = UUID()
        snapshot.oneRMSources = [squat: .projected]
        #expect(snapshot.oneRMSourcesData != nil)

        snapshot.oneRMSources = [:]
        #expect(snapshot.oneRMSourcesData == nil)
        #expect(snapshot.oneRMSources == [:])
    }

    @Test("both accessors, populated together, clear to nil independently")
    func sr_4c87ce8b_ak_npp3_bothAccessorsClearIndependentlyWhenPopulatedTogether() {
        let snapshot = StrengthSnapshot()
        let squat = UUID()
        snapshot.oneRepMaxes = [squat: 150]
        snapshot.oneRMSources = [squat: .entered]
        #expect(snapshot.oneRepMaxesData != nil)
        #expect(snapshot.oneRMSourcesData != nil)

        snapshot.oneRepMaxes = [:]
        snapshot.oneRMSources = [:]

        #expect(snapshot.oneRepMaxesData == nil)
        #expect(snapshot.oneRMSourcesData == nil)
        #expect(snapshot.oneRepMaxes == [:])
        #expect(snapshot.oneRMSources == [:])
    }
}
