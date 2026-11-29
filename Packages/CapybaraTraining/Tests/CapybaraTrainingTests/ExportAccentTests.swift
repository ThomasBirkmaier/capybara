import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

@Suite("ExportAccent (issue #751)")
@MainActor
struct ExportAccentTests {

    @Test("A profile from before #751 prints in purple")
    func sr_0b267af4_ak_k3q9_defaultIsPurple() {
        let profile = AthleteProfile()
        #expect(profile.exportAccentRaw.isEmpty)
        #expect(profile.exportAccent == .purple)
    }

    @Test("An unknown stored value reads as purple")
    func sr_0b267af4_ak_k3q9_unknownIsPurple() {
        let profile = AthleteProfile()
        profile.exportAccentRaw = "magenta"
        #expect(profile.exportAccent == .purple)
    }

    @Test("The picked color is stored by its raw value and read back")
    func sr_0b267af4_ak_k3q9_storesRawValue() {
        let profile = AthleteProfile()
        profile.exportAccent = .teal
        #expect(profile.exportAccentRaw == "teal")
        #expect(profile.exportAccent == .teal)
    }

    @Test("Purple stays the brand color the sheets always used")
    func sr_0b267af4_ak_k3q9_purpleIsBrandColor() {
        #expect(ExportAccent.purple.rgb == 0x7B6CF6)
        let parts = ExportAccent.purple.components
        #expect(abs(parts.red - 0x7B / 255.0) < 0.0001)
        #expect(abs(parts.green - 0x6C / 255.0) < 0.0001)
        #expect(abs(parts.blue - 0xF6 / 255.0) < 0.0001)
    }

    @Test("Every color is dark enough for small text on white paper (contrast at least 3:1)")
    func sr_0b267af4_ak_k3q9_readableOnPaper() {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        for accent in ExportAccent.allCases {
            let parts = accent.components
            let luminance = 0.2126 * linear(parts.red) + 0.7152 * linear(parts.green)
                + 0.0722 * linear(parts.blue)
            let contrast = 1.05 / (luminance + 0.05)
            #expect(contrast >= 3, "\(accent) has contrast \(contrast)")
        }
    }

    @Test("A backup keeps each athlete's color; one from before #751 restores purple")
    func sr_0b267af4_ak_k3q9_backupRoundTrip() throws {
        let source = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(source.mainContext)
        try source.mainContext.save()
        let backup = try TrainingBackupBuilder.build(context: source.mainContext, appVersion: "test")

        let target = try TestSchema.makeContainer()
        try TrainingBackupRestorer.restore(TrainingBackup.decode(backup.encoded()), into: target.mainContext)
        let restored = try target.mainContext.fetch(FetchDescriptor<AthleteProfile>())
        #expect(restored.ownProfile?.exportAccent == .teal)

        var object = try #require(try JSONSerialization.jsonObject(with: backup.encoded()) as? [String: Any])
        let profiles = try #require(object["profiles"] as? [[String: Any]])
        object["profiles"] = profiles.map { profile in profile.filter { $0.key != "exportAccentRaw" } }
        let old = try JSONSerialization.data(withJSONObject: object)
        let olderTarget = try TestSchema.makeContainer()
        try TrainingBackupRestorer.restore(TrainingBackup.decode(old), into: olderTarget.mainContext)
        let fromOld = try olderTarget.mainContext.fetch(FetchDescriptor<AthleteProfile>())
        #expect(fromOld.ownProfile?.exportAccent == .purple)
    }
}
