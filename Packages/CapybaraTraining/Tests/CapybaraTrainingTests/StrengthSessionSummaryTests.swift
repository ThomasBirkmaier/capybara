import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The summary after a strength session (issue #513): headline, tiles, records and the main-lift
/// lines, all on the stage-0b rules.
@Suite("StrengthSessionSummary")
@MainActor
struct StrengthSessionSummaryTests {

    // MARK: - Fixtures

    private struct Store {
        var container: ModelContainer
        var profile: AthleteProfile
        var block: TrainingBlock
        var context: ModelContext { container.mainContext }
    }

    private func makeStore() throws -> Store {
        let container = try TestSchema.makeContainer()
        let profile = AthleteProfile(); profile.name = "Lifter"
        container.mainContext.insert(profile)
        let block = TrainingBlock(); block.profile = profile
        container.mainContext.insert(block)
        let cycle = TrainingCycle(); cycle.block = block; cycle.isRoot = true
        container.mainContext.insert(cycle)
        return Store(container: container, profile: profile, block: block)
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }

    private func date(_ day: Int) -> Date {
        Date(timeIntervalSince1970: Double(day) * 86_400 + 12 * 3_600)
    }

    private func makeExercise(_ name: String, store: Store, kind: ExerciseKind = .accessory) -> Exercise {
        let metric = Exercise()
        metric.name = name
        metric.kind = kind
        metric.target = .reps
        metric.load = .loaded
        metric.profile = store.profile
        store.context.insert(metric)
        return metric
    }

    private func makeDay(_ store: Store, day: Int, status: TrainingDayStatus = .completed) -> TrainingDay {
        let trainingDay = TrainingDay()
        trainingDay.date = date(day)
        trainingDay.cycle = store.block.sortedCycles.first
        trainingDay.status = status
        store.context.insert(trainingDay)
        return trainingDay
    }

    @discardableResult
    private func plan(
        _ metric: Exercise, day: TrainingDay, store: Store, sets: Int = 3, reps: Int = 5, rpe: Double = 8
    ) -> PlannedExercise {
        let slot = PlannedExercise()
        slot.exercise = metric
        slot.plannedSets = sets
        slot.plannedReps = reps
        slot.targetRPE = rpe
        slot.sortOrder = day.exercises.count
        slot.day = day
        store.context.insert(slot)
        return slot
    }

    private func log(
        _ slot: PlannedExercise, _ sets: [(reps: Int, weight: Double, rpe: Double?)], day: Int, store: Store
    ) {
        for (index, entry) in sets.enumerated() {
            let set = LoggedSet()
            set.setIndex = index
            set.reps = entry.reps
            set.weight = entry.weight
            set.rpe = entry.rpe
            set.completedAt = date(day).addingTimeInterval(Double(index) * 180)
            set.exercise = slot
            store.context.insert(set)
        }
    }

    private func summary(_ day: TrainingDay, store: Store) -> StrengthSessionSummary.Summary {
        StrengthSessionSummary.summary(
            of: day, allMetrics: [], snapshots: [], increment: 2.5, oneRMIncrement: 2.5, calendar: calendar
        )
    }

    // MARK: - Headline and tiles

    @Test("headline leads with the first main lift's top set and its e1RM change")
    func sr_307c9ed4_ak_czgc_headlineLeadsWithMainLift() throws {
        let store = try makeStore()
        let curl = makeExercise("Curl", store: store)
        let squat = makeExercise("Squat", store: store, kind: .mainLift)

        let earlier = makeDay(store, day: 1)
        log(plan(squat, day: earlier, store: store), [(5, 135, 8), (5, 135, 8), (5, 135, 8)], day: 1, store: store)

        let today = makeDay(store, day: 8)
        log(plan(curl, day: today, store: store), [(10, 20, 8)], day: 8, store: store)
        log(plan(squat, day: today, store: store), [(5, 140, 8), (5, 140, 8), (5, 140, 8)], day: 8, store: store)

        let result = summary(today, store: store)
        let lead = try #require(result.headline.lead)
        #expect(lead.name == "Squat")
        #expect(lead.sets == 3 && lead.reps == 5 && lead.weight == 140)
        let previous = try #require(OneRepMax.estimated(weight: 135, reps: 5, rpe: 8))
        let current = try #require(OneRepMax.estimated(weight: 140, reps: 5, rpe: 8))
        let change = try #require(result.headline.oneRMChange)
        #expect(abs(change - (current - previous)) < 0.001)
    }

    @Test("all sets with full reps reads as all in plan; a short set counts against it")
    func sr_307c9ed4_ak_w578_planVerdict() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let full = makeDay(store, day: 1)
        log(plan(squat, day: full, store: store), [(5, 140, 8), (5, 140, 8), (5, 140, 8)], day: 1, store: store)
        #expect(summary(full, store: store).headline.plan == .allSetsFull)

        let short = makeDay(store, day: 8)
        log(plan(squat, day: short, store: store), [(5, 140, 8), (5, 140, 9), (3, 140, 10)], day: 8, store: store)
        let result = summary(short, store: store)
        #expect(result.headline.plan == .setsFull(full: 2, compared: 3))
        #expect(result.fullRepsSets == 2 && result.repsComparedSets == 3)
        let deviation = try #require(result.rpeDeviation)
        #expect(abs(deviation - 1) < 0.001)
    }

    @Test("tiles: duration, plan completion and hard sets at RPE 7 or higher")
    func sr_307c9ed4_ak_jr0z_tiles() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let curl = makeExercise("Curl", store: store)
        let today = makeDay(store, day: 1)
        today.durationSeconds = 3_600
        let squatSlot = plan(squat, day: today, store: store, sets: 4)
        log(squatSlot, [(5, 140, 8), (5, 140, 6), (5, 140, nil)], day: 1, store: store)
        log(plan(curl, day: today, store: store, sets: 2, rpe: 6), [(10, 20, nil), (10, 20, 7)], day: 1, store: store)

        let result = summary(today, store: store)
        #expect(result.durationSeconds == 3_600)
        // 5 of 6 planned sets performed.
        let completion = try #require(result.planCompletion)
        #expect(abs(completion - 5.0 / 6.0) < 0.001)
        // Squat: logged 8 counts, logged 6 not, unrated falls back to planned 8. Curl: planned 6
        // doesn't count, logged 7 does.
        #expect(result.hardSets == 3)
    }

    // MARK: - Records

    @Test("a heavier top set than on every earlier day is a record; the first session is not")
    func sr_307c9ed4_ak_v0z4_heaviestWeightRecord() throws {
        let store = try makeStore()
        let curl = makeExercise("Curl", store: store)
        let first = makeDay(store, day: 1)
        log(plan(curl, day: first, store: store), [(10, 20, 8)], day: 1, store: store)
        #expect(summary(first, store: store).records.isEmpty)

        let second = makeDay(store, day: 8)
        log(plan(curl, day: second, store: store), [(8, 22.5, 9)], day: 8, store: store)
        let records = summary(second, store: store).records
        #expect(records.count == 1)
        #expect(records.first?.kind == .heaviestWeight(22.5, reps: 8))

        let third = makeDay(store, day: 15)
        log(plan(curl, day: third, store: store), [(10, 22.5, 8)], day: 15, store: store)
        #expect(summary(third, store: store).records.isEmpty)
    }

    // MARK: - Main lifts

    @Test("main-lift line: e1RM only from reliable sets, first/last RPE, last time's e1RM")
    func sr_307c9ed4_ak_tg2b_mainLiftLine() throws {
        let store = try makeStore()
        let bench = makeExercise("Bench", store: store, kind: .mainLift)

        let earlier = makeDay(store, day: 1)
        // 10 reps: no reliable estimate, so this day is skipped as "last time".
        log(plan(bench, day: earlier, store: store, reps: 10), [(10, 80, 8)], day: 1, store: store)
        let older = makeDay(store, day: -6)
        log(plan(bench, day: older, store: store), [(5, 90, 8)], day: -6, store: store)

        let today = makeDay(store, day: 8)
        log(plan(bench, day: today, store: store), [(5, 95, 7), (5, 95, 8), (5, 95, 9.5)], day: 8, store: store)

        let line = try #require(summary(today, store: store).mainLifts.first)
        #expect(line.name == "Bench")
        #expect(line.firstWorkingSetRPE == 7)
        #expect(line.lastSetRPE == 9.5)
        #expect(line.previousEstimatedOneRM == OneRepMax.estimated(weight: 90, reps: 5, rpe: 8))
        #expect(line.previousDate == calendar.startOfDay(for: date(-6)))
        let expected = [7.0, 8, 9.5].compactMap { OneRepMax.estimated(weight: 95, reps: 5, rpe: $0) }.max()
        #expect(line.estimatedOneRM == expected)
        #expect(line.oneRMChange != nil)
        let deviation = try #require(line.rpeDeviation)
        #expect(abs(deviation - (-1 + 0 + 1.5) / 3) < 0.001)
    }

    @Test("without any main lift the headline leads with the first loaded exercise and no e1RM")
    func sr_307c9ed4_ak_czgc_accessoryLead() throws {
        let store = try makeStore()
        let row = makeExercise("Row", store: store)
        let today = makeDay(store, day: 1)
        log(plan(row, day: today, store: store), [(8, 60, 8), (8, 60, 8), (8, 55, 8)], day: 1, store: store)

        let result = summary(today, store: store)
        #expect(result.headline.lead?.name == "Row")
        #expect(result.headline.lead?.sets == 2)
        #expect(result.headline.oneRMChange == nil)
        #expect(result.mainLifts.isEmpty)
    }
}
