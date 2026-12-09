import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #579: coached athletes are added, renamed and deleted without ever touching the
/// athlete's own profile and training history.
@MainActor
@Suite("AthleteRoster")
struct AthleteRosterTests {

    /// A store with the athlete's own profile, its catalog and one logged block.
    private func makeStore() throws -> (ModelContainer, AthleteProfile) {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let own = AthleteProfile()
        own.name = "Alex"
        context.insert(own)
        try context.save()
        ExerciseCatalog.seedDefaults(profile: own, context: context)
        try addLoggedBlock(to: own, context: context)
        return (container, own)
    }

    /// One block → week → day → squat slot with a logged set and a 1RM entry, all owned by `profile`.
    private func addLoggedBlock(to profile: AthleteProfile, context: ModelContext) throws {
        let squat = try #require(
            try context.fetch(FetchDescriptor<Exercise>()).first {
                $0.profile?.id == profile.id && $0.catalogKey == ExerciseCatalog.importKey(for: "squat")
            }
        )
        let block = TrainingBlock()
        block.name = "Block of \(profile.name)"
        context.insert(block)
        block.profile = profile
        let cycle = TrainingCycle()
        context.insert(cycle)
        cycle.block = block
        let day = TrainingDay()
        context.insert(day)
        day.cycle = cycle
        let slot = PlannedExercise()
        context.insert(slot)
        slot.day = day
        slot.exercise = squat
        let set = LoggedSet()
        set.reps = 5
        set.weight = 140
        context.insert(set)
        set.exercise = slot
        let snapshot = StrengthSnapshot()
        context.insert(snapshot)
        snapshot.profile = profile
        try context.save()
    }

    private func profile(_ id: UUID, in context: ModelContext) throws -> AthleteProfile {
        try #require(try context.fetch(FetchDescriptor<AthleteProfile>()).first { $0.id == id })
    }

    private func count<T: PersistentModel>(_ type: T.Type, in context: ModelContext) throws -> Int {
        try context.fetchCount(FetchDescriptor<T>())
    }

    @Test("A new coached athlete gets their own catalog and is listed after every profile")
    func sr_499635c6_ak_zk2s_addCreatesCoachedAthleteWithCatalog() throws {
        let (container, own) = try makeStore()
        let context = container.mainContext
        own.sortOrder = 4
        try context.save()

        let anna = try profile(
            AthleteRoster.addCoachedAthlete(named: "  Anna ", container: container), in: context
        )

        #expect(anna.name == "Anna")
        #expect(anna.isCoachedAthlete)
        #expect(anna.sortOrder == 5)
        let exercises = try context.fetch(FetchDescriptor<Exercise>())
        let annas = exercises.filter { $0.profile?.id == anna.id }
        let owns = exercises.filter { $0.profile?.id == own.id }
        #expect(!annas.isEmpty)
        #expect(annas.count == owns.count)
        #expect(Set(annas.map(\.id)).isDisjoint(with: owns.map(\.id)))

        let profiles = try context.fetch(FetchDescriptor<AthleteProfile>())
        #expect(profiles.ownProfile?.id == own.id)
        #expect(profiles.coachedAthletes.map(\.id) == [anna.id])
    }

    @Test("An empty name is refused and nothing is created")
    func sr_499635c6_ak_zk2s_emptyNameIsRefused() throws {
        let (container, _) = try makeStore()
        let context = container.mainContext

        #expect(throws: AthleteRoster.RosterError.emptyName) {
            try AthleteRoster.addCoachedAthlete(named: "   ", container: container)
        }
        #expect(try count(AthleteProfile.self, in: context) == 1)
    }

    @Test("Renaming trims the name and refuses an empty one")
    func sr_499635c6_ak_zk2s_renameTrimsAndRefusesEmpty() throws {
        let (container, _) = try makeStore()
        let context = container.mainContext
        let anna = try profile(AthleteRoster.addCoachedAthlete(named: "Anna", container: container), in: context)

        try AthleteRoster.rename(anna, to: " Anna B. ", context: context)
        #expect(anna.name == "Anna B.")
        #expect(throws: AthleteRoster.RosterError.emptyName) {
            try AthleteRoster.rename(anna, to: "", context: context)
        }
        #expect(anna.name == "Anna B.")
    }

    @Test("The own profile is renamed like a coached athlete: trimmed, never empty")
    func sr_499635c6_ak_zk9b_ownProfileRenamed() throws {
        let (container, own) = try makeStore()
        let context = container.mainContext
        own.name = "Athlete"
        context.saveChanges()

        try AthleteRoster.rename(own, to: "  Alex ", context: context)
        #expect(own.name == "Alex")
        #expect(!context.hasChanges)
        #expect(throws: AthleteRoster.RosterError.emptyName) {
            try AthleteRoster.rename(own, to: "  ", context: context)
        }
        #expect(own.name == "Alex")
        #expect(try context.fetch(FetchDescriptor<AthleteProfile>()).map(\.name) == ["Alex"])
    }

    @Test("Deleting a coached athlete removes all of theirs and leaves the own profile untouched")
    func sr_499635c6_ak_nxd3_deleteRemovesOnlyTheCoachedAthlete() throws {
        let (container, own) = try makeStore()
        let context = container.mainContext
        let before = (
            exercises: try count(Exercise.self, in: context),
            categories: try count(ExerciseCategory.self, in: context)
        )
        let anna = try profile(AthleteRoster.addCoachedAthlete(named: "Anna", container: container), in: context)
        try addLoggedBlock(to: anna, context: context)

        let annaID = anna.id
        // A change still pending in the main context: the delete must neither save nor discard it.
        own.name = "Pending rename"

        let removedEvents = try AthleteRoster.deleteCoachedAthlete(annaID, container: container)

        #expect(removedEvents.isEmpty)
        #expect(own.name == "Pending rename")
        #expect(own.hasChanges)
        own.name = "Alex"

        let profiles = try context.fetch(FetchDescriptor<AthleteProfile>())
        #expect(profiles.map(\.id) == [own.id])
        #expect(try count(Exercise.self, in: context) == before.exercises)
        #expect(try count(ExerciseCategory.self, in: context) == before.categories)
        let blocks = try context.fetch(FetchDescriptor<TrainingBlock>())
        #expect(blocks.map(\.name) == ["Block of Alex"])
        #expect(try count(TrainingCycle.self, in: context) == 1)
        #expect(try count(TrainingDay.self, in: context) == 1)
        #expect(try count(PlannedExercise.self, in: context) == 1)
        #expect(try count(LoggedSet.self, in: context) == 1)
        #expect(try context.fetch(FetchDescriptor<StrengthSnapshot>()).map { $0.profile?.id } == [own.id])
        let slot = try #require(try context.fetch(FetchDescriptor<PlannedExercise>()).first)
        #expect(slot.exercise?.profile?.id == own.id)
        #expect(slot.sortedLoggedSets.map(\.weight) == [140])
    }

    @Test("The own profile can't be deleted")
    func sr_499635c6_ak_nxd3_ownProfileCannotBeDeleted() throws {
        let (container, own) = try makeStore()
        let context = container.mainContext

        #expect(throws: AthleteRoster.RosterError.ownProfile) {
            try AthleteRoster.deleteCoachedAthlete(own.id, container: container)
        }
        #expect(try count(AthleteProfile.self, in: context) == 1)
        #expect(try count(LoggedSet.self, in: context) == 1)
    }

    @Test("Seeding at launch reaches every profile")
    func sr_499635c6_ak_w4pp_launchSeedReachesCoachedAthletes() throws {
        let (container, own) = try makeStore()
        let context = container.mainContext
        let anna = try profile(AthleteRoster.addCoachedAthlete(named: "Anna", container: container), in: context)
        let annasSquat = try #require(
            try context.fetch(FetchDescriptor<Exercise>()).first {
                $0.profile?.id == anna.id && $0.catalogKey == ExerciseCatalog.importKey(for: "squat")
            }
        )
        context.delete(annasSquat)
        try context.save()

        ExerciseCatalog.seedDefaults(context: context)

        let squats = try context.fetch(FetchDescriptor<Exercise>())
            .filter { $0.catalogKey == ExerciseCatalog.importKey(for: "squat") }
        #expect(Set(squats.compactMap { $0.profile?.id }) == [own.id, anna.id])
        #expect(squats.count == 2)
    }

    @Test("Ride history keeps the own training and each coached athlete apart")
    func sr_499635c6_ak_w4pp_rideHistorySeparatesAthletes() throws {
        let (container, own) = try makeStore()
        let context = container.mainContext
        let anna = try profile(AthleteRoster.addCoachedAthlete(named: "Anna", container: container), in: context)
        func day(of owner: AthleteProfile?) -> TrainingDay {
            let block = TrainingBlock()
            context.insert(block)
            block.profile = owner
            let cycle = TrainingCycle()
            context.insert(cycle)
            cycle.block = block
            let day = TrainingDay()
            context.insert(day)
            day.cycle = cycle
            return day
        }
        let mine = day(of: own)
        let legacy = day(of: nil)
        let annas = day(of: anna)

        #expect(RideHistory.isOwnTraining(mine))
        #expect(RideHistory.isOwnTraining(legacy))
        #expect(!RideHistory.isOwnTraining(annas))
        #expect(RideHistory.sameAthlete(mine, legacy))
        #expect(!RideHistory.sameAthlete(mine, annas))
        #expect(!RideHistory.sameAthlete(annas, mine))
        #expect(RideHistory.sameAthlete(annas, annas))
    }
}
