import Foundation
import Testing
@testable import CapybaraTraining

/// Issue #856: a plan's new ride templates may name the template they are a variant of
/// (`basedOn`). The plan check keeps the lineage sound and says whether earlier rides compare.
@Suite("Ride template lineage in plans")
struct RideTemplateLineageValidationTests {
    typealias Fixture = InterchangePlanValidatorTests

    static func template(_ id: String, _ seconds: [Int] = [600, 900], basedOn: String? = nil) -> RideTemplate {
        RideTemplate(
            id: id, name: "Tempo \(id)", category: .custom,
            segments: seconds.map { .init("Tempo", seconds: $0, power: RelativePowerTarget(.threshold, 80, 85)) },
            basedOn: basedOn
        )
    }

    static func issues(
        _ templates: [RideTemplate], own: [RideTemplate] = []
    ) throws -> InterchangePlanValidation {
        var plan = try Fixture.fixture()
        plan.rideTemplates = templates
        return Fixture.validate(plan, library: InterchangeImportProtectionTests.library(custom: own))
    }

    @Test("An unknown base, a template based on itself, a circle and a changed or removed base are errors")
    func sr_9ee19a30_ak_jdsc_baseErrors() throws {
        // Valid: a built-in base, an own one, and one from the same plan.
        let valid = try Self.issues([
            Self.template("custom-a", [600, 480], basedOn: "threshold-3x8"),
            Self.template("custom-b", basedOn: "custom-own"),
            Self.template("custom-c", basedOn: "custom-b")
        ], own: [Self.template("custom-own")])
        #expect(valid.errors.isEmpty)

        let unknown = try Self.issues([Self.template("custom-a", basedOn: "nowhere")])
        #expect(unknown.errors.map(\.code) == [.invalidRideTemplateBase])
        #expect(unknown.errors.map(\.path) == ["rideTemplates › custom-a › basedOn"])

        let itself = try Self.issues([Self.template("custom-a", basedOn: "custom-a")])
        #expect(itself.errors.map(\.code) == [.invalidRideTemplateBase])

        let circle = try Self.issues([
            Self.template("custom-a", basedOn: "custom-b"), Self.template("custom-b", basedOn: "custom-a")
        ])
        #expect(circle.errors.map(\.code) == [.invalidRideTemplateBase, .invalidRideTemplateBase])
        // Through an own template that already points at the plan's one.
        let throughOwn = try Self.issues(
            [Self.template("custom-a", basedOn: "custom-own")],
            own: [Self.template("custom-own", basedOn: "custom-a")]
        )
        #expect(throughOwn.errors.map(\.code) == [.invalidRideTemplateBase])

        let own = Self.template("custom-own", basedOn: "threshold-3x8")
        let changed = try Self.issues([Self.template("custom-own", basedOn: "sweetspot-3x12")], own: [own])
        #expect(changed.errors.map(\.code) == [.rideTemplateBaseChanged])
        let removed = try Self.issues([Self.template("custom-own")], own: [own])
        #expect(removed.errors.map(\.code) == [.rideTemplateBaseChanged])
        let kept = try Self.issues([Self.template("custom-own", basedOn: "threshold-3x8")], own: [own])
        #expect(kept.errors.isEmpty)
    }

    @Test("A first base, durations apart from the base and a replacement with other durations warn")
    func sr_9ee19a30_ak_j0sg_baseWarnings() throws {
        let threshold = try #require(RideLibrary.template(id: "threshold-3x8"))
        // A variant with the base's durations: nothing to warn, and its rides compare.
        var variant = threshold
        variant.id = "custom-threshold-cadence"
        variant.basedOn = threshold.id
        let same = try Self.issues([variant])
        #expect(same.warnings.isEmpty)
        #expect(InterchangeTemplateVersion.versions(of: [variant], custom: []) == [
            InterchangeTemplateVersion(
                id: variant.id, lineageRoot: threshold.id, comparableWith: threshold.id, newVersion: false
            )
        ])

        // Other durations than the base: a new version, not compared.
        let longer = Self.template("custom-long", [600, 1_200], basedOn: "custom-own")
        let apart = try Self.issues([longer], own: [Self.template("custom-own")])
        #expect(apart.errors.isEmpty)
        #expect(apart.warnings.map(\.code) == [.rideTemplateNewVersion])
        #expect(apart.warnings.first?.message.contains("new version") == true)
        #expect(InterchangeTemplateVersion.versions(of: [longer], custom: [Self.template("custom-own")]).first
            == InterchangeTemplateVersion(
                id: "custom-long", lineageRoot: "custom-own", comparableWith: nil, newVersion: true
            ))

        // A chain A ← B (other durations) ← C (B's durations): C's rides continue B's, not the
        // root's, though the lineage's root is A.
        let chainA = Self.template("custom-chain-a")
        let chainB = Self.template("custom-chain-b", [600, 1_200], basedOn: chainA.id)
        let chainC = Self.template("custom-chain-c", [600, 1_200], basedOn: chainB.id)
        let chain = InterchangeTemplateVersion.versions(of: [chainB, chainC], custom: [chainA])
        #expect(chain == [
            InterchangeTemplateVersion(id: chainB.id, lineageRoot: chainA.id, comparableWith: nil, newVersion: true),
            InterchangeTemplateVersion(
                id: chainC.id, lineageRoot: chainA.id, comparableWith: chainB.id, newVersion: false
            )
        ])

        // A base set for the first time on an own template joins its earlier rides.
        let joined = try Self.issues(
            [Self.template("custom-own", basedOn: "custom-base")],
            own: [Self.template("custom-own"), Self.template("custom-base")]
        )
        #expect(joined.errors.isEmpty)
        #expect(Set(joined.warnings.map(\.code)) == [.rideTemplateBaseAdded, .rideTemplateReplaced])

        // A replacement says whether its durations change.
        let unchanged = try Self.issues([Self.template("custom-own")], own: [Self.template("custom-own")])
        #expect(unchanged.warnings.map(\.code) == [.rideTemplateReplaced])
        #expect(unchanged.warnings.first?.message.contains("earlier rides") == false)
        let resized = try Self.issues([Self.template("custom-own", [600, 1_200])], own: [Self.template("custom-own")])
        #expect(resized.warnings.map(\.code) == [.rideTemplateReplaced])
        #expect(resized.warnings.first?.message.contains("earlier rides stay a version of their own") == true)
        #expect(InterchangeTemplateVersion.versions(
            of: [Self.template("custom-own", [600, 1_200])], custom: [Self.template("custom-own")]
        ).first?.newVersion == true)

        // A template of its own is neither.
        let alone = InterchangeTemplateVersion.versions(of: [Self.template("custom-new")], custom: [])
        #expect(alone == [
            InterchangeTemplateVersion(id: "custom-new", lineageRoot: "custom-new", comparableWith: nil, newVersion: false)
        ])

        // A replacement with the same durations continues the replaced template's own rides.
        let replaced = InterchangeTemplateVersion.versions(
            of: [Self.template("custom-own")], custom: [Self.template("custom-own")]
        )
        #expect(replaced.first?.comparableWith == "custom-own")
    }
}
