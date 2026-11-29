import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `PhysiologyResolver.snapshot(for:in:)` pins the "latest at-or-before the date" selection rule
/// among multiple candidate snapshots — the sort/selection path that stayed unexercised before
/// this suite (see #120).
@Suite("PhysiologyResolver")
@MainActor
struct PhysiologyResolverTests {

    private struct Fixture {
        let container: ModelContainer
        let profile: AthleteProfile
        let context: ModelContext
    }

    private func makeFixture() throws -> Fixture {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = "Lifter"; context.insert(profile)
        try context.save()
        return Fixture(container: container, profile: profile, context: context)
    }

    private func day(_ offset: Int) -> Date {
        let calendar = Calendar(identifier: .gregorian)
        return calendar.date(from: DateComponents(year: 2026, month: 1, day: 1 + offset)) ?? Date()
    }

    private func snapshot(at offset: Int, profile: AthleteProfile, context: ModelContext) -> StrengthSnapshot {
        let snap = StrengthSnapshot()
        snap.effectiveDate = day(offset)
        snap.profile = profile
        context.insert(snap)
        return snap
    }

    @Test("Among earlier/at-date/later snapshots, resolves the at-date one and excludes the later")
    func sr_08cbd5e3_ak_sxfk_resolvesAtDateSnapshot() throws {
        let fixture = try makeFixture()
        let earlier = snapshot(at: 0, profile: fixture.profile, context: fixture.context)
        let atDate = snapshot(at: 5, profile: fixture.profile, context: fixture.context)
        let later = snapshot(at: 10, profile: fixture.profile, context: fixture.context)

        let resolved = PhysiologyResolver.snapshot(for: day(5), in: [earlier, atDate, later])
        #expect(resolved?.id == atDate.id)
    }

    @Test("Two snapshots both before the date resolve to the latest of them")
    func sr_08cbd5e3_ak_sxfk_resolvesLatestOfSnapshotsBeforeDate() throws {
        let fixture = try makeFixture()
        let older = snapshot(at: 0, profile: fixture.profile, context: fixture.context)
        let newer = snapshot(at: 3, profile: fixture.profile, context: fixture.context)

        let resolved = PhysiologyResolver.snapshot(for: day(10), in: [older, newer])
        #expect(resolved?.id == newer.id)
    }

    @Test("A snapshot dated exactly on the query date is included")
    func sr_08cbd5e3_ak_sxfk_boundaryDateIsIncluded() throws {
        let fixture = try makeFixture()
        let exact = snapshot(at: 5, profile: fixture.profile, context: fixture.context)

        let resolved = PhysiologyResolver.snapshot(for: day(5), in: [exact])
        #expect(resolved?.id == exact.id)
    }

    @Test("An unsorted input array still resolves correctly")
    func sr_08cbd5e3_ak_sxfk_unsortedInputResolvesCorrectly() throws {
        let fixture = try makeFixture()
        let earlier = snapshot(at: 0, profile: fixture.profile, context: fixture.context)
        let atDate = snapshot(at: 5, profile: fixture.profile, context: fixture.context)
        let later = snapshot(at: 10, profile: fixture.profile, context: fixture.context)

        // Deliberately out of chronological order.
        let resolved = PhysiologyResolver.snapshot(for: day(5), in: [later, earlier, atDate])
        #expect(resolved?.id == atDate.id)
    }

    @Test("Two snapshots tied on effectiveDate, both <= the query date: the later in input order wins")
    func sr_08cbd5e3_ak_sxfk_tiedEffectiveDateResolvesToLastInInputOrder() throws {
        let fixture = try makeFixture()
        // Same effectiveDate, distinct identities — pins the single-pass scan's `>=` update rule
        // (must match the old stable-sort-then-`.last` behavior, not `.first`).
        let first = snapshot(at: 5, profile: fixture.profile, context: fixture.context)
        let second = snapshot(at: 5, profile: fixture.profile, context: fixture.context)

        let resolvedFirstThenSecond = PhysiologyResolver.snapshot(for: day(5), in: [first, second])
        #expect(resolvedFirstThenSecond?.id == second.id)

        let resolvedSecondThenFirst = PhysiologyResolver.snapshot(for: day(5), in: [second, first])
        #expect(resolvedSecondThenFirst?.id == first.id)
    }
}
