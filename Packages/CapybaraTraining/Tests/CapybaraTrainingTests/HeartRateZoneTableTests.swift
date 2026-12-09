import Testing
import Foundation
@testable import CapybaraTraining

/// Issue #847: the heart-rate zones the power profile lists, and the heart-rate share on the
/// ride screen, both against the value the zones come from.
@Suite("HeartRateZoneTable")
struct HeartRateZoneTableTests {

    private static func rows(_ table: TrainingZones.HeartRateZoneTable) -> [String] {
        table.rows.map { "Z\($0.zone.number) \($0.firstBPM)–\($0.lastBPM.map(String.init) ?? "")" }
    }

    @Test("With an LTHR the zones come from it, after Coggan, with their whole bpm")
    func sr_4c6c3f6f_ak_f5pr_zonesFromThreshold() throws {
        // LTHR 165 (#849): zone 2 starts at 69 % = 113.85 bpm, so 113 is still zone 1 and 114 the
        // first bpm of zone 2; 84 % = 138.6, 95 % = 156.75, 106 % = 174.9.
        let profile = PowerProfile(maxHeartRate: 187, thresholdHeartRate: 165)
        let table = try #require(TrainingZones.heartRateZoneTable(profile: profile))
        #expect(table.basis == .threshold)
        #expect(table.reference == 165)
        #expect(Self.rows(table) == ["Z1 0–113", "Z2 114–138", "Z3 139–156", "Z4 157–174", "Z5 175–"])
        #expect(table.rows.map(\.lowerPercent) == [0, 69, 84, 95, 106])
        #expect(table.rows.map(\.upperPercent) == [69, 84, 95, 106, nil])
        // Each listed bpm lies in its zone, as the ride screen judges it.
        for row in table.rows {
            #expect(TrainingZones.heartRateZone(for: Double(row.firstBPM), profile: profile)?.number == row.zone.number)
            if let last = row.lastBPM {
                #expect(TrainingZones.heartRateZone(for: Double(last), profile: profile)?.number == row.zone.number)
            }
        }
    }

    @Test("With only a maximum heart rate the zones come from it; without either there are none")
    func sr_4c6c3f6f_ak_dnsk_zonesFromMaximum() throws {
        let table = try #require(TrainingZones.heartRateZoneTable(profile: PowerProfile(maxHeartRate: 187)))
        #expect(table.basis == .maximum)
        #expect(table.reference == 187)
        // 60 % = 112.2, 70 % = 130.9, 80 % = 149.6, 90 % = 168.3.
        #expect(Self.rows(table) == ["Z1 0–112", "Z2 113–130", "Z3 131–149", "Z4 150–168", "Z5 169–"])
        #expect(table.rows.map(\.lowerPercent) == [0, 60, 70, 80, 90])
        #expect(TrainingZones.heartRateZoneTable(profile: nil) == nil)
        #expect(TrainingZones.heartRateZoneTable(profile: PowerProfile(thresholdWatts: 190)) == nil)
        // A typed value out of range counts as not entered.
        #expect(TrainingZones.heartRateZoneTable(
            profile: TrainingZones.typedHeartRates(maximum: "300", threshold: "40")
        ) == nil)
        let maximumOnly = TrainingZones.typedHeartRates(maximum: "187", threshold: "40")
        #expect(TrainingZones.heartRateZoneTable(profile: maximumOnly)?.basis == .maximum)
    }

    @Test("The list follows the heart rates as typed, before Save")
    func sr_4c6c3f6f_ak_nvnj_followsTypedValues() throws {
        // No watts entered, nothing saved: the typed heart rates alone give the zones.
        let typed = TrainingZones.typedHeartRates(maximum: " 187 ", threshold: "165")
        #expect(typed == PowerProfile(maxHeartRate: 187, thresholdHeartRate: 165))
        let table = try #require(TrainingZones.heartRateZoneTable(profile: typed))
        #expect(table.basis == .threshold)
        #expect(table.rows[1].firstBPM == 114)
        // Typing another LTHR moves the zones at once.
        let retyped = TrainingZones.typedHeartRates(maximum: "187", threshold: "170")
        #expect(TrainingZones.heartRateZoneTable(profile: retyped)?.rows[1].firstBPM == 118) // 117.3
        // An emptied LTHR falls back to the maximum.
        let cleared = TrainingZones.typedHeartRates(maximum: "187", threshold: "")
        #expect(TrainingZones.heartRateZoneTable(profile: cleared)?.basis == .maximum)
    }

    @Test("The heart-rate share is of the value the zones come from")
    func sr_9d61dc2a_ak_g0mk_heartRateShare() throws {
        let both = PowerProfile(maxHeartRate: 187, thresholdHeartRate: 165)
        let share = try #require(TrainingZones.heartRateShare(134, profile: both))
        #expect(share.percent == 81)
        #expect(share.basis == .threshold)
        #expect(TrainingZones.heartRateZone(for: 134, profile: both)?.number == 2)

        let maximum = try #require(TrainingZones.heartRateShare(134, profile: PowerProfile(maxHeartRate: 187)))
        #expect(maximum.percent == 72)
        #expect(maximum.basis == .maximum)

        #expect(TrainingZones.heartRateShare(134, profile: PowerProfile(thresholdWatts: 190)) == nil)
        #expect(TrainingZones.heartRateShare(134, profile: nil) == nil)
    }
}
