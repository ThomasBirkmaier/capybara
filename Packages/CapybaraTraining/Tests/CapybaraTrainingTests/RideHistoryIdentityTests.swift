import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #856: when two rides of a template are the same workout. The lineage (`basedOn`) and the
/// segments' count, order and durations count; everything else may change.
@Suite("Ride unit identity")
@MainActor
struct RideHistoryIdentityTests {

    /// A store with the own profile, one block and one week, kept alive with the container.
    struct Store {
        let container: ModelContainer
        let context: ModelContext
        let profile: AthleteProfile
        let cycle: TrainingCycle

        /// A ride of `template` on `day`, ridden with `seconds` (nil: started without stored
        /// segments), or planned when `ridden` is false.
        @discardableResult
        func ride(
            _ day: Int, template: String?, name: String = "Ride", seconds: [Int]?, ridden: Bool = true,
            in cycle: TrainingCycle? = nil
        ) -> TrainingDay {
            let made = TrainingDay()
            context.insert(made)
            made.cycle = cycle ?? self.cycle
            made.sessionType = .cycling
            made.rideTemplateId = template
            made.rideName = name
            made.date = Date(timeIntervalSince1970: Double(day) * 86_400)
            made.rideSegments = (seconds ?? []).map { RideSegment(name: "Part", seconds: $0, mode: .free) }
            if ridden {
                made.status = .completed
                made.rideResult = RideResult(
                    source: .manual, startedAt: made.date, finishedAt: made.date, durationSeconds: 600
                )
            }
            return made
        }

        func extraCycle(of owner: AthleteProfile?) -> TrainingCycle {
            let block = TrainingBlock()
            context.insert(block)
            block.profile = owner
            let cycle = TrainingCycle()
            context.insert(cycle)
            cycle.block = block
            return cycle
        }
    }

    static func makeStore() throws -> Store {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        profile.name = "Alex"
        context.insert(profile)
        let block = TrainingBlock()
        context.insert(block)
        block.profile = profile
        let cycle = TrainingCycle()
        context.insert(cycle)
        cycle.block = block
        return Store(container: container, context: context, profile: profile, cycle: cycle)
    }

    static func tempo(_ seconds: [Int], cadence: Bool = false, basedOn: String? = nil) -> RideTemplate {
        RideTemplate(
            id: "custom-tempo", name: "Tempo", category: .custom,
            segments: seconds.map {
                .init(
                    "Tempo", seconds: $0, power: RelativePowerTarget(.threshold, 80, 85),
                    cadence: cadence ? TargetCorridor.Range(85, 95) : nil
                )
            },
            basedOn: basedOn
        )
    }

    // MARK: - Unknown structure

    @Test("A ridden template day without segments whose template is gone belongs to no workout")
    func sr_f622d742_ak_gy31_unknownStructureHasNoKey() throws {
        let store = try Self.makeStore()
        let lost = store.ride(1, template: "retired-template", seconds: nil)
        let other = store.ride(2, template: "another-retired-one", seconds: nil)
        #expect(RideHistory.key(of: lost) == nil)
        #expect(RideHistory.rides(sameAs: lost, in: [lost, other]).isEmpty)
        #expect(RideHistory.earlierRides(than: other, in: [lost, other]).isEmpty)
        #expect(RideHistory.otherVersions(ofKey: "template:retired-template|60", days: [lost, other]).isEmpty)

        // With the segments it was ridden with, the same day has a workout again.
        lost.rideSegments = [RideSegment(name: "Part", seconds: 60, mode: .free)]
        #expect(RideHistory.key(of: lost) == "template:retired-template|60")
    }

    // MARK: - Replaced own template

    @Test("Replacing an own template splits its rides only when a duration changes")
    func sr_f622d742_ak_rxn5_replacedOwnTemplate() throws {
        let store = try Self.makeStore()
        store.profile.customRideTemplates = [Self.tempo([600, 900])]
        let first = store.ride(1, template: "custom-tempo", seconds: [600, 900])

        // Only a cadence target added: the same workout.
        store.profile.saveCustomRideTemplate(Self.tempo([600, 900], cadence: true))
        let second = store.ride(2, template: "custom-tempo", seconds: [600, 900])
        #expect(RideHistory.key(of: second) == RideHistory.key(of: first))
        // A day not ridden yet reads its durations from the template as it is now.
        let plannedAfterCadence = store.ride(5, template: "custom-tempo", seconds: nil, ridden: false)
        #expect(RideHistory.key(of: plannedAfterCadence) == RideHistory.key(of: first))

        // One duration changed: a new version, apart from the earlier rides.
        store.profile.saveCustomRideTemplate(Self.tempo([600, 1_200]))
        let third = store.ride(3, template: "custom-tempo", seconds: [600, 1_200])
        let planned = store.ride(4, template: "custom-tempo", seconds: nil, ridden: false)
        let all = [first, second, third, planned]
        #expect(RideHistory.key(of: third) != RideHistory.key(of: first))
        #expect(RideHistory.key(of: planned) == RideHistory.key(of: third))
        #expect(RideHistory.key(of: third) == "template:custom-tempo|600,1200")
        #expect(RideHistory.earlierRides(than: third, in: all).isEmpty)
        #expect(RideHistory.rides(sameAs: second, in: all).map(\.id) == [first.id, second.id])
        // The earlier rides keep the durations they were ridden with, not the template's now.
        #expect(RideHistory.key(of: first) == "template:custom-tempo|600,900")
    }

    // MARK: - Lineage

    @Test("A variant with the base's durations joins its workout; a chain leads to its first template")
    func sr_f622d742_ak_ftwt_basedOnJoinsLineage() throws {
        let store = try Self.makeStore()
        let builtIn = try #require(RideLibrary.template(id: "vo2max-2x8-30-15"))
        var variant = builtIn
        variant.id = "custom-30-15-cadence"
        variant.name = "30/15 with cadence"
        variant.category = .custom
        variant.basedOn = builtIn.id
        for index in variant.segments.indices {
            variant.segments[index].cadence = TargetCorridor.Range(100, 110)
        }
        var second = variant
        second.id = "custom-30-15-second"
        second.basedOn = variant.id
        var orphan = Self.tempo([600, 900], basedOn: "retired-base")
        orphan.id = "custom-orphan"
        store.profile.customRideTemplates = [variant, second, orphan]

        let original = store.ride(1, template: builtIn.id, seconds: builtIn.segmentSeconds)
        let withCadence = store.ride(2, template: variant.id, seconds: nil)
        let chained = store.ride(3, template: second.id, seconds: nil)
        let all = [original, withCadence, chained]
        #expect(RideHistory.key(of: withCadence) == RideHistory.key(of: original))
        #expect(RideHistory.key(of: chained) == RideHistory.key(of: original))
        #expect(RideHistory.rides(sameAs: chained, in: all).map(\.id) == [original.id, withCadence.id, chained.id])
        #expect(RideHistory.lineageRoot(ofId: second.id, custom: store.profile.customRideTemplates) == builtIn.id)
        #expect(RideHistory.key(of: second, custom: store.profile.customRideTemplates)
            == RideHistory.key(of: builtIn, custom: []))

        // A base that no longer exists still names the workout.
        let lost = store.ride(4, template: orphan.id, seconds: [600, 900])
        #expect(RideHistory.key(of: lost) == "template:retired-base|600,900")

        // Other durations than the base: same lineage, another version.
        var shorter = variant
        shorter.id = "custom-30-15-short"
        shorter.segments.removeLast()
        #expect(RideHistory.key(of: shorter, custom: [variant])
            != RideHistory.key(of: builtIn, custom: []))
        #expect(RideHistory.key(of: shorter, custom: [variant]).flatMap(RideHistory.lineageRoot(ofKey:))
            == builtIn.id)

        // A circle (refused by the plan check) still ends.
        var circleA = Self.tempo([60], basedOn: "custom-b")
        circleA.id = "custom-a"
        var circleB = Self.tempo([60], basedOn: "custom-a")
        circleB.id = "custom-b"
        #expect(["custom-a", "custom-b"].contains(RideHistory.lineageRoot(of: circleA, custom: [circleA, circleB])))
    }

    @Test("A ride of an own template in a block without an athlete is named by its template id")
    func sr_f622d742_ak_s31z_dayWithoutProfile() throws {
        let store = try Self.makeStore()
        var variant = Self.tempo([600, 900], basedOn: "threshold-3x8")
        variant.id = "custom-variant"
        store.profile.customRideTemplates = [variant]
        let loose = store.ride(1, template: "custom-variant", seconds: [600, 900], in: store.extraCycle(of: nil))
        let owned = store.ride(2, template: "custom-variant", seconds: [600, 900])
        #expect(RideHistory.key(of: loose) == "template:custom-variant|600,900")
        #expect(RideHistory.key(of: owned) == "template:threshold-3x8|600,900")
        // Without the template and without segments the structure is unknown.
        let bare = store.ride(3, template: "custom-variant", seconds: nil, in: store.extraCycle(of: nil))
        #expect(RideHistory.key(of: bare) == nil)
    }

    // MARK: - Other versions

    @Test("A history charts one version; the lineage's other versions are listed with count and last ride")
    func sr_f622d742_ak_bhph_otherVersions() throws {
        let store = try Self.makeStore()
        store.profile.customRideTemplates = [Self.tempo([600, 1_200])]
        let anna = AthleteProfile()
        anna.name = "Anna"
        anna.isCoachedAthlete = true
        store.context.insert(anna)
        anna.customRideTemplates = [Self.tempo([600, 900])]

        let old1 = store.ride(1, template: "custom-tempo", name: "Tempo old", seconds: [600, 900])
        let old2 = store.ride(5, template: "custom-tempo", name: "Tempo older name", seconds: [600, 900])
        let shortOne = store.ride(3, template: "custom-tempo", seconds: [300, 900])
        let current = store.ride(8, template: "custom-tempo", seconds: [600, 1_200])
        let unridden = store.ride(9, template: "custom-tempo", seconds: [900, 900], ridden: false)
        let otherLineage = store.ride(2, template: "threshold-3x8", seconds: [600, 900])
        let annas = store.ride(4, template: "custom-tempo", seconds: [600, 900], in: store.extraCycle(of: anna))
        let days = [old1, old2, shortOne, current, unridden, otherLineage, annas]

        let key = try #require(RideHistory.key(of: current))
        let charted = RideHistory.rides(ofKey: key, days: days, activities: [])
        #expect(charted.days.map(\.id) == [current.id])

        let versions = RideHistory.otherVersions(ofKey: key, days: days)
        #expect(versions.map(\.key) == ["template:custom-tempo|600,900", "template:custom-tempo|300,900"])
        let older = try #require(versions.first)
        #expect(older.rideCount == 2)
        #expect(older.lastRide == RideHistory.riddenAt(old2))
        #expect(older.name == "Tempo older name")
        #expect(older.segmentSeconds == [600, 900])
        #expect(older.totalSeconds == 1_500)
        #expect(versions.last?.rideCount == 1)
        // Each version opens its own history, and lists the current one in turn.
        #expect(RideHistory.rides(ofKey: older.key, days: days, activities: []).days.map(\.id) == [old1.id, old2.id])
        #expect(RideHistory.otherVersions(ofKey: older.key, days: days).map(\.key).contains(key))
        // A ride in watts has no lineage and no other versions.
        #expect(RideHistory.otherVersions(ofKey: "plan:tempo|600,900", days: days).isEmpty)
    }

    // MARK: - The base is kept

    @Test("An own template's base survives saving, a plan's own copy without it, and the stored blob")
    func sr_f622d742_ak_vbbn_basedOnKept() throws {
        let store = try Self.makeStore()
        let variant = Self.tempo([600, 900], cadence: true, basedOn: "threshold-3x8")
        store.profile.customRideTemplates = [variant]
        var other = Self.tempo([300])
        other.id = "custom-other"
        store.profile.saveCustomRideTemplate(other)
        // Saved again without a base: the lineage stays.
        store.profile.saveCustomRideTemplate(Self.tempo([600, 900]))
        store.context.saveChanges()

        let fresh = ModelContext(store.container)
        let reread = try #require(try fresh.fetch(FetchDescriptor<AthleteProfile>()).first)
        #expect(reread.customRideTemplates.map(\.id) == ["custom-tempo", "custom-other"])
        #expect(reread.customRideTemplates.first?.basedOn == "threshold-3x8")
        #expect(reread.customRideTemplates.last?.basedOn == nil)

        // Decoding: missing or blank is none; written out only when set.
        let blank = try JSONDecoder().decode(
            RideTemplate.self, from: Data(#"{"id":"custom-x","name":"X","segments":[],"basedOn":" "}"#.utf8)
        )
        #expect(blank.basedOn == nil)
        let encoded = String(decoding: try JSONEncoder().encode(variant), as: UTF8.self)
        #expect(encoded.contains(#""basedOn":"threshold-3x8""#))
        #expect(!String(decoding: try JSONEncoder().encode(other), as: UTF8.self).contains("basedOn"))

        // A backup carries the stored blob, and a restore gives the base back.
        let backup = try TrainingBackupBuilder.build(context: store.context, appVersion: "test")
        let target = try TestSchema.makeContainer()
        try TrainingBackupRestorer.restore(TrainingBackup.decode(backup.encoded()), into: target.mainContext)
        let restored = try #require(try target.mainContext.fetch(FetchDescriptor<AthleteProfile>()).first)
        #expect(restored.customRideTemplates.first?.basedOn == "threshold-3x8")
    }
}
