import Testing
import Foundation
import CapybaraTraining

@Suite("[AthleteProfile].ownProfile")
@MainActor
struct AthleteProfileOwnTests {

    private func profile(sortOrder: Int, createdAt: Date, coached: Bool = false) -> AthleteProfile {
        let profile = AthleteProfile()
        profile.sortOrder = sortOrder
        profile.createdAt = createdAt
        profile.isCoachedAthlete = coached
        return profile
    }

    @Test("An empty array has no own profile")
    func sr_9bc0429d_ak_wcr7_emptyArrayHasNoOwnProfile() {
        let profiles: [AthleteProfile] = []
        #expect(profiles.ownProfile == nil)
    }

    @Test("A single profile is always the own profile")
    func sr_9bc0429d_ak_wcr7_singleProfileIsActive() {
        let only = profile(sortOrder: 0, createdAt: Date())
        #expect([only].ownProfile === only)
    }

    @Test("Lower sortOrder wins regardless of createdAt")
    func sr_9bc0429d_ak_wcr7_lowerSortOrderWinsRegardlessOfCreatedAt() {
        let newerButFirst = profile(sortOrder: 0, createdAt: Date())
        let olderButSecond = profile(sortOrder: 1, createdAt: Date().addingTimeInterval(-1_000_000))

        #expect([newerButFirst, olderButSecond].ownProfile === newerButFirst)
        #expect([olderButSecond, newerButFirst].ownProfile === newerButFirst)
    }

    @Test("Equal sortOrder breaks ties by earliest createdAt")
    func sr_9bc0429d_ak_wcr7_equalSortOrderBreaksTiesByEarliestCreatedAt() {
        let earlier = profile(sortOrder: 0, createdAt: Date().addingTimeInterval(-1_000))
        let later = profile(sortOrder: 0, createdAt: Date())

        #expect([earlier, later].ownProfile === earlier)
        #expect([later, earlier].ownProfile === earlier)
    }

    @Test("A new profile is the athlete's own by default")
    func sr_9bc0429d_ak_wcr7_newProfileIsOwn() {
        #expect(!AthleteProfile().isCoachedAthlete)
    }

    @Test("A coached athlete is never the own profile, whatever their sort order")
    func sr_9bc0429d_ak_wcr7_coachedAthleteIsNeverOwn() {
        let own = profile(sortOrder: 5, createdAt: Date())
        let coached = profile(sortOrder: 0, createdAt: Date().addingTimeInterval(-1_000), coached: true)

        #expect([coached, own].ownProfile === own)
        #expect([coached].ownProfile == nil)
    }

    @Test("Coached athletes are listed by sort order, then creation, without the own profile")
    func sr_9bc0429d_ak_v68p_coachedAthletesInOrder() {
        let own = profile(sortOrder: 0, createdAt: Date())
        let second = profile(sortOrder: 2, createdAt: Date(), coached: true)
        let firstOlder = profile(sortOrder: 1, createdAt: Date().addingTimeInterval(-100), coached: true)
        let firstNewer = profile(sortOrder: 1, createdAt: Date(), coached: true)

        let listed = [second, own, firstNewer, firstOlder].coachedAthletes
        #expect(listed.map(\.id) == [firstOlder.id, firstNewer.id, second.id])
    }

    @Test("A screen's profile: the given one, the own one without an id, none for an unknown id")
    func sr_9bc0429d_ak_v68p_profileResolution() {
        let own = profile(sortOrder: 0, createdAt: Date())
        let anna = profile(sortOrder: 1, createdAt: Date(), coached: true)
        let profiles = [anna, own]

        #expect(profiles.profile(id: nil) === own)
        #expect(profiles.profile(id: anna.id) === anna)
        #expect(profiles.profile(id: own.id) === own)
        #expect(profiles.profile(id: UUID()) == nil)
    }

    @Test("The Progress tab's profile: the picked one, else the own one, also for a deleted pick")
    func sr_9bc0429d_ak_v68p_progressProfileResolution() {
        let own = profile(sortOrder: 0, createdAt: Date())
        let anna = profile(sortOrder: 1, createdAt: Date(), coached: true)
        let profiles = [anna, own]

        #expect(profiles.progressProfile(selected: nil) === own)
        #expect(profiles.progressProfile(selected: anna.id) === anna)
        #expect(profiles.progressProfile(selected: own.id) === own)
        #expect(profiles.progressProfile(selected: UUID()) === own)
        #expect([AthleteProfile]().progressProfile(selected: nil) == nil)
    }

    @Test("Imported activities count for the own profile only, never for a coached athlete")
    func sr_9bc0429d_ak_kxkc_activitiesCountForOwnProfileOnly() {
        let own = profile(sortOrder: 0, createdAt: Date())
        let anna = profile(sortOrder: 1, createdAt: Date(), coached: true)
        let activities = [ExternalActivity(), ExternalActivity()]

        #expect(activities.counted(for: own).count == 2)
        #expect(activities.counted(for: nil).count == 2)
        #expect(activities.counted(for: anna).isEmpty)
    }
}
