import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `PersonalBest` — per-rep PB derivation from the logged history (issue #214): the pure
/// rep-max table over value `Entry`s, the model-reading history traversal (substitution
/// counting, performed-only, loaded-only), and the prefill decision.
@Suite("PersonalBest")
@MainActor
struct PersonalBestTests {

    // MARK: - Fixtures

    private struct Store {
        var container: ModelContainer
        var profile: AthleteProfile
        var context: ModelContext { container.mainContext }
    }

    private func makeStore() throws -> Store {
        let container = try TestSchema.makeContainer()
        let profile = AthleteProfile(); profile.name = "Lifter"
        container.mainContext.insert(profile)
        return Store(container: container, profile: profile)
    }

    private func makeExercise(
        _ name: String, store: Store, kind: ExerciseKind = .accessory,
        load: SetLoad = .loaded, target: SetTarget = .reps
    ) -> Exercise {
        let exercise = Exercise()
        exercise.name = name
        exercise.kind = kind
        exercise.load = load
        exercise.target = target
        exercise.profile = store.profile
        store.context.insert(exercise)
        return exercise
    }

    private func makeDay(_ store: Store) -> TrainingDay {
        let block = TrainingBlock(); block.profile = store.profile
        store.context.insert(block)
        let cycle = TrainingCycle(); cycle.block = block
        store.context.insert(cycle)
        let day = TrainingDay(); day.cycle = cycle
        store.context.insert(day)
        return day
    }

    /// Inserts a planned exercise wired to `exercise` (and optionally substituted at log time to
    /// `substitute`) on a fresh day, so each slot lives in its own block.
    @discardableResult
    private func makeSlot(
        exercise: Exercise?, substitute: Exercise? = nil, store: Store
    ) -> PlannedExercise {
        let day = makeDay(store)
        let slot = PlannedExercise()
        slot.exercise = exercise
        slot.loggedExercise = substitute
        slot.day = day
        day.exercises.append(slot)
        store.context.insert(slot)
        return slot
    }

    /// Appends a performed logged set to `slot`.
    @discardableResult
    private func logSet(_ slot: PlannedExercise, reps: Int, weight: Double, store: Store) -> LoggedSet {
        let set = LoggedSet()
        set.setIndex = slot.loggedSets.count
        set.reps = reps
        set.weight = weight
        set.exercise = slot
        slot.loggedSets.append(set)
        store.context.insert(set)
        return set
    }

    // MARK: - Pure rep-max math

    @Test("best(in:reps:) is the heaviest weight among entries with reps >= r")
    func sr_28d98852_ak_b7km_bestOverEntries() throws {
        let entries = [
            PersonalBest.Entry(reps: 5, weight: 100),
            PersonalBest.Entry(reps: 3, weight: 110),
            PersonalBest.Entry(reps: 8, weight: 80)
        ]
        #expect(PersonalBest.best(in: entries, reps: 1) == 110)
        #expect(PersonalBest.best(in: entries, reps: 5) == 100)
        #expect(PersonalBest.best(in: entries, reps: 6) == 80)
        #expect(PersonalBest.best(in: entries, reps: 9) == nil)
    }

    @Test("monotonically non-increasing in reps, and once nil (no qualifying history) it stays nil")
    func sr_28d98852_ak_b7km_monotonicTable() throws {
        let entries = [
            PersonalBest.Entry(reps: 1, weight: 140),
            PersonalBest.Entry(reps: 5, weight: 120),
            PersonalBest.Entry(reps: 10, weight: 90)
        ]
        let table = (1...12).map { PersonalBest.best(in: entries, reps: $0) }

        var sawNil = false
        for value in table {
            if sawNil { #expect(value == nil) }
            sawNil = sawNil || value == nil
        }
        for (previous, next) in zip(table, table.dropFirst()) {
            guard let previous, let next else { continue }
            #expect(next <= previous)
        }
    }

    @Test("empty entries → nil")
    func sr_28d98852_ak_b7km_emptyEntries() throws {
        #expect(PersonalBest.best(in: [], reps: 1) == nil)
    }

    // MARK: - History traversal

    @Test("own slot (not substituted away) contributes its performed sets")
    func sr_28d98852_ak_tnh4_ownSlotContributes() throws {
        let store = try makeStore()
        let bench = makeExercise("Bench", store: store)
        let slot = makeSlot(exercise: bench, store: store)
        logSet(slot, reps: 5, weight: 80, store: store)
        logSet(slot, reps: 8, weight: 60, store: store)

        let history = PersonalBest.history(for: bench)
        #expect(Set(history) == Set([
            PersonalBest.Entry(reps: 5, weight: 80),
            PersonalBest.Entry(reps: 8, weight: 60)
        ]))
    }

    @Test("skipped sets (weight 0) are excluded from history")
    func sr_28d98852_ak_tnh4_skippedSetsExcluded() throws {
        let store = try makeStore()
        let bench = makeExercise("Bench", store: store)
        let slot = makeSlot(exercise: bench, store: store)
        logSet(slot, reps: 5, weight: 80, store: store)
        logSet(slot, reps: 0, weight: 0, store: store) // skipped

        #expect(PersonalBest.history(for: bench) == [PersonalBest.Entry(reps: 5, weight: 80)])
    }

    @Test("a slot planned as this exercise but substituted AWAY does not count for it")
    func sr_28d98852_ak_tnh4_substitutedAwayExcluded() throws {
        let store = try makeStore()
        let bench = makeExercise("Bench", store: store)
        let dbBench = makeExercise("DB Bench", store: store)
        // Planned as bench, but the athlete substituted DB bench at log time.
        let slot = makeSlot(exercise: bench, substitute: dbBench, store: store)
        logSet(slot, reps: 5, weight: 30, store: store)

        #expect(PersonalBest.history(for: bench) == [])
        #expect(PersonalBest.history(for: dbBench) == [PersonalBest.Entry(reps: 5, weight: 30)])
    }

    @Test("a slot substituted TO this exercise counts for it")
    func sr_28d98852_ak_tnh4_substitutedToCounts() throws {
        let store = try makeStore()
        let bench = makeExercise("Bench", store: store)
        let dbBench = makeExercise("DB Bench", store: store)
        let slot = makeSlot(exercise: bench, substitute: dbBench, store: store)
        logSet(slot, reps: 5, weight: 30, store: store)

        #expect(PersonalBest.best(for: dbBench, reps: 5) == 30)
    }

    @Test("bodyweight and .time exercises are excluded from history entirely")
    func sr_28d98852_ak_tnh4_nonLoadedExcluded() throws {
        let store = try makeStore()
        let pullUps = makeExercise("Pull-Ups", store: store, load: .bodyweight)
        let plank = makeExercise("Plank", store: store, load: .bodyweight, target: .time)
        let pullSlot = makeSlot(exercise: pullUps, store: store)
        logSet(pullSlot, reps: 10, weight: 0, store: store)
        let plankSlot = makeSlot(exercise: plank, store: store)
        let hold = logSet(plankSlot, reps: 0, weight: 0, store: store)
        hold.durationSeconds = 60

        #expect(PersonalBest.history(for: pullUps) == [])
        #expect(PersonalBest.history(for: plank) == [])
        #expect(PersonalBest.best(for: pullUps, reps: 8) == nil)
    }

    @Test("aggregates performed sets across multiple blocks (slots)")
    func sr_28d98852_ak_tnh4_aggregatesAcrossBlocks() throws {
        let store = try makeStore()
        let row = makeExercise("Barbell Row", store: store)
        let slotA = makeSlot(exercise: row, store: store) // block A
        logSet(slotA, reps: 5, weight: 70, store: store)
        let slotB = makeSlot(exercise: row, store: store) // block B, heavier PR later on
        logSet(slotB, reps: 5, weight: 85, store: store)
        logSet(slotB, reps: 10, weight: 60, store: store)

        #expect(PersonalBest.best(for: row, reps: 5) == 85)
        #expect(PersonalBest.best(for: row, reps: 8) == 60)
        #expect(PersonalBest.best(for: row, reps: 11) == nil)
    }

    @Test("empty history (never logged) → nil")
    func sr_28d98852_ak_b7km_emptyHistory() throws {
        let store = try makeStore()
        let curls = makeExercise("Curls", store: store)
        #expect(PersonalBest.history(for: curls) == [])
        #expect(PersonalBest.best(for: curls, reps: 8) == nil)
    }

    // MARK: - Prefill decision

    @Test("prefillWeight: an existing effective 1RM wins, PB never overrides it")
    func sr_28d98852_ak_skt7_prefillDefersToExisting1RM() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let slot = makeSlot(exercise: squat, store: store)
        logSet(slot, reps: 8, weight: 999, store: store) // would otherwise dominate

        #expect(PersonalBest.prefillWeight(for: squat, reps: 8, oneRM: 140) == nil)
    }

    @Test("prefillWeight: no effective 1RM → prefills the exact PB at the planned reps")
    func sr_28d98852_ak_skt7_prefillUsesExactPB() throws {
        let store = try makeStore()
        let legCurl = makeExercise("Leg Curl", store: store)
        let slot = makeSlot(exercise: legCurl, store: store)
        logSet(slot, reps: 8, weight: 45, store: store)
        logSet(slot, reps: 12, weight: 35, store: store)

        #expect(PersonalBest.prefillWeight(for: legCurl, reps: 8, oneRM: nil) == 45)
    }

    @Test("prefillWeight: no effective 1RM and no history → nil (field stays empty)")
    func sr_28d98852_ak_skt7_prefillNilWithoutHistory() throws {
        let store = try makeStore()
        let freshAccessory = makeExercise("Cable Fly", store: store)
        #expect(PersonalBest.prefillWeight(for: freshAccessory, reps: 8, oneRM: nil) == nil)
    }
}
