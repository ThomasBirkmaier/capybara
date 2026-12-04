import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The interval library (issue #463): relative templates, their resolution to watts at the
/// start, the structure strip, saving an own template, and template days in the store.
@Suite("RideTemplate")
@MainActor
struct RideTemplateTests {

    private static let profile = PowerProfile(
        sprintWatts: 900, anaerobicWatts: 480, mapWatts: 330, thresholdWatts: 260, maxHeartRate: 185
    )

    private static func template(_ id: String) throws -> RideTemplate {
        try #require(RideLibrary.template(id: id))
    }

    // MARK: - Library

    @Test("The library is short, has unique ids and Thomas' three must-haves")
    func sr_00f7cc6f_ak_kp2m_libraryContents() throws {
        let ids = RideLibrary.templates.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect((5...10).contains(ids.count))
        #expect(ids.allSatisfy { !$0.hasPrefix("custom-") })
        for required in ["vo2max-2x8-30-15", "threshold-3x8", "subthreshold-2x20"] {
            #expect(ids.contains(required))
        }
        #expect(RideLibrary.ids() == Set(ids))
    }

    @Test("Every built-in template is valid: positive durations, ERG only with a power target")
    func sr_00f7cc6f_ak_kp2m_libraryIsValid() {
        for template in RideLibrary.templates {
            #expect(!template.name.isEmpty)
            #expect(!template.segments.isEmpty)
            #expect(template.segments.allSatisfy { $0.seconds > 0 })
            #expect(template.segments.allSatisfy { $0.mode == .free || $0.power != nil })
        }
    }

    @Test("Structure and durations of the must-haves; 30/15 rides free, 3 × 8 in ERG")
    func sr_00f7cc6f_ak_kp2m_mustHaveStructure() throws {
        let thirtyFifteen = try Self.template("vo2max-2x8-30-15")
        // 10 warm-up + 2 × 8 × 45 s + 3 min between the sets + 10 cool-down = 35 min.
        #expect(thirtyFifteen.totalSeconds == 2_100)
        #expect(thirtyFifteen.segments.count == 1 + 16 * 2 + 1 + 1)
        let work = thirtyFifteen.segments.filter { $0.name.hasPrefix("On") || $0.name.hasPrefix("Off") }
        #expect(work.allSatisfy { $0.mode == .free })

        let threshold = try Self.template("threshold-3x8")
        #expect(threshold.totalSeconds == 3_120)
        #expect(threshold.segments.allSatisfy { $0.mode == .erg })
        #expect(threshold.segments.map(\.name).filter { $0.hasPrefix("Threshold") }.count == 3)

        let subThreshold = try Self.template("subthreshold-2x20")
        #expect(subThreshold.totalSeconds == 600 + 2 * 1_200 + 300 + 600)
    }

    @Test("30/15 aims efforts and the recoveries between them at 90–100 rpm, the rest at 75–85 (issue #856)")
    func sr_00f7cc6f_ak_gvp6_thirtyFifteenCadence() throws {
        let thirtyFifteen = try Self.template("vo2max-2x8-30-15")
        let efforts = thirtyFifteen.segments.filter { $0.name.hasPrefix("On") }
        let recoveries = thirtyFifteen.segments.filter { $0.name.hasPrefix("Off") }
        let others = thirtyFifteen.segments.filter { !$0.name.hasPrefix("On") && !$0.name.hasPrefix("Off") }
        #expect(efforts.count == 16)
        #expect(efforts.allSatisfy { $0.seconds == 30 && $0.cadence == TargetCorridor.Range(90, 100) })
        #expect(recoveries.count == 16)
        #expect(recoveries.allSatisfy { $0.seconds == 15 && $0.cadence == TargetCorridor.Range(90, 100) })
        // Warm-up, the rest between the two sets and cool-down.
        #expect(others.map(\.seconds) == [600, 180, 600])
        #expect(others.allSatisfy { $0.cadence == TargetCorridor.Range(75, 85) })
        // The durations of before, in order, so earlier rides of it still compare.
        let set = Array(repeating: [30, 15], count: 8).flatMap { $0 }
        #expect(thirtyFifteen.segmentSeconds == [600] + set + [180] + set + [600])
    }

    @Test("Endurance 60 and sub-threshold 2 × 20 carry their cadence targets, durations unchanged (issue #856)")
    func sr_00f7cc6f_ak_v96g_enduranceAndSubThresholdCadence() throws {
        let easy = TargetCorridor.Range(75, 85)
        let endurance = try Self.template("endurance-60")
        #expect(endurance.segmentSeconds == [600, 2_400, 600])
        #expect(endurance.segments.map(\.cadence) == [easy, TargetCorridor.Range(85, 90), easy])

        let subThreshold = try Self.template("subthreshold-2x20")
        #expect(subThreshold.segmentSeconds == [600, 1_200, 300, 1_200, 600])
        let work = TargetCorridor.Range(85, 95)
        #expect(subThreshold.segments.map(\.cadence) == [easy, work, easy, work, easy])

        // The other built-ins keep their warm-up and cool-down without a cadence target.
        let threshold = try Self.template("threshold-3x8")
        #expect(threshold.segments.first?.cadence == nil)
        #expect(threshold.segments.last?.cadence == nil)
    }

    @Test("Lookup: built-in first, then the athlete's own")
    func sr_00f7cc6f_ak_fvd3_lookup() throws {
        let own = RideTemplate(
            id: "custom-tempo", name: "Tempo", category: .custom,
            segments: [.init("Tempo", seconds: 1_200, power: RelativePowerTarget(.threshold, 80, 85))]
        )
        #expect(RideLibrary.template(id: "custom-tempo") == nil)
        #expect(RideLibrary.template(id: "custom-tempo", custom: [own]) == own)
        #expect(RideLibrary.ids(custom: [own]).contains("custom-tempo"))
        // An own template can't shadow a built-in one.
        var shadow = own
        shadow.id = "threshold-3x8"
        #expect(RideLibrary.template(id: "threshold-3x8", custom: [shadow])?.name == "Threshold 3 × 8")
    }

    // MARK: - Main reference

    @Test("The main reference is the value the hard work is written against")
    func sr_1955e85b_ak_nx92_mainReference() throws {
        #expect(try Self.template("vo2max-2x8-30-15").mainReference == .map)
        #expect(try Self.template("vo2max-5x3").mainReference == .map)
        #expect(try Self.template("threshold-3x8").mainReference == .threshold)
        #expect(try Self.template("sprint-8x10").mainReference == .sprint)
        // Only easy riding below 80 % FTP: still FTP.
        #expect(try Self.template("endurance-60").mainReference == .threshold)
        let noPower = RideTemplate(
            id: "x", name: "x", category: .custom, segments: [.init("Free", seconds: 60, mode: .free)]
        )
        #expect(noPower.mainReference == nil)
    }

    // MARK: - Resolution

    @Test("Resolution: profile × plan percentage × form, rounded to 5 W, ERG as planned")
    func sr_1955e85b_ak_nx92_resolve() throws {
        let threshold = try Self.template("threshold-3x8")
        let plain = threshold.resolve(profile: Self.profile)
        #expect(plain.unresolved.isEmpty)
        #expect(plain.segments.count == threshold.segments.count)
        #expect(plain.segments[0].power == TargetCorridor.Range(130, 170)) // 50–65 % of 260
        #expect(plain.segments[1].power == TargetCorridor.Range(245, 260)) // 247 → 245
        #expect(plain.segments[1].cadence == TargetCorridor.Range(88, 95))
        #expect(plain.segments.allSatisfy { $0.mode == .erg })
        #expect(plain.segments.map(\.seconds) == threshold.segments.map(\.seconds))

        let easier = threshold.resolve(profile: Self.profile, planPercent: -10)
        #expect(easier.segments[1].power == TargetCorridor.Range(220, 235)) // 222.3, 234

        let fresh = threshold.resolve(profile: Self.profile, scaling: DailyScaling(overallPercent: 10))
        #expect(fresh.segments[1].power == TargetCorridor.Range(270, 285)) // 271.7, 286

        let thirtyFifteen = try Self.template("vo2max-2x8-30-15").resolve(profile: Self.profile)
        #expect(thirtyFifteen.segments[1].power == TargetCorridor.Range(330, 365)) // 100–110 % MAP 330
        #expect(thirtyFifteen.segments[1].mode == .free)
    }

    @Test("A missing reference value leaves its segments free without a target")
    func sr_1955e85b_ak_fx09_unresolvedSegments() throws {
        let vo2max = try Self.template("vo2max-5x3")
        let ftpOnly = vo2max.resolve(profile: PowerProfile(thresholdWatts: 260))
        #expect(ftpOnly.unresolved == [1, 3, 5, 7, 9])
        #expect(ftpOnly.segments[1].power == nil)
        #expect(ftpOnly.segments[1].mode == .free)
        #expect(ftpOnly.segments[2].power != nil)
        #expect(ftpOnly.segments[2].mode == .erg)

        let none = vo2max.resolve(profile: nil)
        #expect(none.unresolved.count == vo2max.segments.count)
        #expect(none.segments.allSatisfy { $0.mode == .free && $0.power == nil })
    }

    @Test("Heart rate in % of the maximum resolves to bpm")
    func sr_1955e85b_ak_fx09_heartRate() {
        let template = RideTemplate(
            id: "custom-hr", name: "HR", category: .custom,
            segments: [.init("Z2", seconds: 600, mode: .free, heartRatePercent: TargetCorridor.Range(65, 75))]
        )
        #expect(template.resolve(profile: Self.profile).segments[0].heartRate == TargetCorridor.Range(120, 139))
        #expect(template.resolve(profile: PowerProfile(thresholdWatts: 260)).segments[0].heartRate == nil)
    }

    @Test("Heart rate in % of the LTHR resolves from the LTHR, without one there is no target")
    func sr_1955e85b_ak_fx09_heartRateOfThreshold() throws {
        let template = RideTemplate(
            id: "custom-map", name: "MAP", category: .custom,
            segments: [
                .init(
                    "MAP", seconds: 180, power: RelativePowerTarget(.map, 95, 100),
                    heartRatePercent: TargetCorridor.Range(95, 102), heartRateReference: .thresholdHeartRate
                ),
                .init("Z2", seconds: 600, mode: .free, heartRatePercent: TargetCorridor.Range(65, 75))
            ]
        )
        var withThreshold = Self.profile
        withThreshold.thresholdHeartRate = 170
        let resolved = template.resolve(profile: withThreshold).segments
        #expect(resolved[0].heartRate == TargetCorridor.Range(162, 173))   // 161.5, 173.4
        #expect(resolved[1].heartRate == TargetCorridor.Range(120, 139))   // still % of 185
        let without = template.resolve(profile: Self.profile).segments
        #expect(without[0].heartRate == nil)
        #expect(without[0].power != nil)

        let data = try JSONEncoder().encode(template)
        #expect(try JSONDecoder().decode(RideTemplate.self, from: data) == template)
        let misspelt = #"{"name": "MAP", "seconds": 180, "heartRateReference": "lactate"}"#
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(RideTemplate.Segment.self, from: Data(misspelt.utf8))
        }
    }

    // MARK: - Strip

    @Test("The strip spans the full width, keeps sprints visible and colours by zone")
    func sr_00f7cc6f_ak_hk11_strip() throws {
        let sprintTemplate = try Self.template("sprint-8x10")
        let sprints = sprintTemplate.strip()
        #expect(sprints.count == sprintTemplate.segments.count)
        #expect(abs(sprints.reduce(0) { $0 + $1.width } - 1) < 1e-9)
        let sprintBar = sprints[1]
        #expect(sprintBar.width > 0.01)
        #expect(sprintBar.height == 1)
        #expect(sprintBar.zone == 6)

        let threshold = try Self.template("threshold-3x8").strip()
        #expect(threshold[0].zone == 2)  // warm-up, 57.5 % FTP
        #expect(threshold[1].zone == 4)  // 97.5 % FTP
        #expect(threshold[1].height > threshold[0].height)
        #expect(threshold.allSatisfy { $0.height >= 0.12 && $0.height <= 1 })

        let empty = RideTemplate(id: "x", name: "x", category: .custom, segments: [])
        #expect(empty.strip().isEmpty)
    }

    // MARK: - Own templates

    @Test("Saving a ridden day turns watts into % FTP and bpm into % HRmax")
    func sr_6304d2f9_ak_xfqj_customFromSegments() throws {
        let segments = [
            RideSegment(name: "Warm-up", seconds: 600, mode: .free, power: .init(130, 156)),
            RideSegment(
                name: "Threshold", seconds: 480, mode: .erg, power: .init(247, 260),
                cadence: .init(88, 95), heartRate: .init(157, 167)
            )
        ]
        let own = try #require(
            RideTemplate.custom(id: "custom-1", name: "My threshold", from: segments, profile: Self.profile)
        )
        #expect(own.category == .custom)
        #expect(own.segments[0].power == RelativePowerTarget(.threshold, 50, 60))
        #expect(own.segments[0].mode == .free)
        #expect(own.segments[1].power == RelativePowerTarget(.threshold, 95, 100))
        #expect(own.segments[1].cadence == TargetCorridor.Range(88, 95))
        #expect(own.segments[1].heartRatePercent == TargetCorridor.Range(85, 90))
        // Back to the same watts with the same profile.
        #expect(own.resolve(profile: Self.profile).segments[1].power == TargetCorridor.Range(245, 260))

        #expect(RideTemplate.custom(id: "c", name: "c", from: segments, profile: PowerProfile(mapWatts: 300)) == nil)

        // With an LTHR the heart rate is kept relative to it, as the zones are.
        var withThreshold = Self.profile
        withThreshold.thresholdHeartRate = 170
        let onThreshold = try #require(
            RideTemplate.custom(id: "custom-2", name: "LTHR", from: segments, profile: withThreshold)
        )
        #expect(onThreshold.segments[1].heartRatePercent == TargetCorridor.Range(92, 98))  // 157, 167 of 170
        #expect(onThreshold.segments[1].heartRateReference == .thresholdHeartRate)
        #expect(onThreshold.segments[0].heartRateReference == nil)
        #expect(onThreshold.resolve(profile: withThreshold).segments[1].heartRate == TargetCorridor.Range(156, 167))
        #expect(RideTemplate.custom(id: "c", name: "c", from: [], profile: Self.profile) == nil)
    }

    @Test("Templates round-trip as JSON and decode tolerantly")
    func sr_6304d2f9_ak_h7yx_codable() throws {
        let threshold = try Self.template("threshold-3x8")
        let data = try JSONEncoder().encode(threshold)
        #expect(try JSONDecoder().decode(RideTemplate.self, from: data) == threshold)

        let written = #"""
        {"id": "custom-tempo", "name": "Tempo", "category": "somethingNew",
         "segments": [{"name": "Tempo", "seconds": 1200,
                       "power": {"reference": "threshold", "lowerPercent": 85, "upperPercent": 80}}]}
        """#
        let decoded = try JSONDecoder().decode(RideTemplate.self, from: Data(written.utf8))
        #expect(decoded.category == .custom)
        #expect(decoded.segments[0].mode == .erg)
        #expect(decoded.segments[0].power == RelativePowerTarget(.threshold, 80, 85))
    }

    @Test("Own templates are stored on the profile; saving the same id replaces")
    func sr_6304d2f9_ak_h7yx_ownTemplatesOnProfile() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let athlete = AthleteProfile(); context.insert(athlete)
        #expect(athlete.customRideTemplates.isEmpty)
        var own = RideTemplate(
            id: "custom-tempo", name: "Tempo", category: .custom,
            segments: [.init("Tempo", seconds: 1_200, power: RelativePowerTarget(.threshold, 80, 85))]
        )
        athlete.saveCustomRideTemplate(own)
        own.name = "Tempo 20"
        athlete.saveCustomRideTemplate(own)
        #expect(athlete.customRideTemplates == [own])
        context.saveChanges()

        let fresh = ModelContext(container)
        let fetched = try #require(try fresh.fetch(FetchDescriptor<AthleteProfile>()).first)
        #expect(fetched.customRideTemplates.map(\.name) == ["Tempo 20"])
    }

    // MARK: - Template days

    @Test("A template day previews live and is written out in watts at the start, once")
    func sr_1955e85b_ak_k1t9_templateDay() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let ride = TrainingDay(); context.insert(ride)
        ride.sessionType = .cycling
        ride.rideTemplateId = "threshold-3x8"
        ride.ridePlanPercent = -10
        #expect(ride.hasRidePlan)
        #expect(ride.rideSegments.isEmpty)
        #expect(ride.plannedRideSeconds == 3_120)
        #expect(ride.previewRideSegments(profile: Self.profile)[1].power == TargetCorridor.Range(220, 235))

        // The form multiplies on top of the plan: 260 × 0.9 × 1.05 = 245.7.
        RideDayActions.setForm(DailyScaling(overallPercent: 5), on: ride, context: context)
        let preview = ride.previewRideSegments(profile: Self.profile)
        #expect(preview[1].power == TargetCorridor.Range(235, 245)) // 233.4, 245.7

        let start = Date(timeIntervalSince1970: 1_790_000_000)
        RideDayActions.stampStart(ride, at: start, profile: Self.profile, context: context)
        #expect(ride.rideSegments == preview)
        // The form isn't applied a second time on top of the resolved watts.
        #expect(ride.effectiveRideSegments == preview)
        #expect(ride.previewRideSegments(profile: PowerProfile(thresholdWatts: 300)) == preview)
        #expect(ride.plannedRideSeconds == 3_120)

        // Thrown away before saving: back to the template, resolved anew on the next start.
        RideDayActions.discardStart(ride, context: context)
        #expect(ride.rideSegments.isEmpty)
        #expect(ride.previewRideSegments(profile: PowerProfile(thresholdWatts: 300))[1].power != preview[1].power)
    }

    @Test("Logging a library day by hand writes out its watts; reopening a ridden one keeps them")
    func sr_1955e85b_ak_k1t9_templateDayLoggedAndReopened() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let ride = TrainingDay(); context.insert(ride)
        ride.sessionType = .cycling
        ride.rideTemplateId = "threshold-3x8"
        RideDayActions.materializeTemplate(ride, profile: Self.profile)
        let written = ride.rideSegments
        #expect(written[1].power == TargetCorridor.Range(245, 260))
        // Only once: a second call leaves the segments alone.
        RideDayActions.materializeTemplate(ride, profile: PowerProfile(thresholdWatts: 300))
        #expect(ride.rideSegments == written)

        let entry = RideDayActions.Entry(durationSeconds: 3_120)
        let result = RideDayActions.result(
            planned: ride.effectiveRideSegments, origin: .logged(previous: nil), entry: entry, now: Date()
        )
        #expect(RideDayActions.finish(ride, result: result, context: context))
        RideDayActions.reopen(ride, context: context)
        #expect(ride.rideSegments == written)
    }

    @Test("An unknown template id has nothing to ride")
    func sr_00f7cc6f_ak_fvd3_unknownTemplateDay() {
        let ride = TrainingDay()
        ride.sessionType = .cycling
        ride.rideTemplateId = "retired-template"
        #expect(ride.rideTemplate == nil)
        #expect(!ride.hasRidePlan)
        #expect(ride.plannedRideSeconds == 0)
    }
}
