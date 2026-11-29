import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #735: a variation's 1RM factor learned from its own sets against the base lift's
/// running estimate, and proposed only when it clearly differs from the entered one.
@Suite("FactorEstimate")
@MainActor
struct FactorEstimateTests {

    // MARK: - Helpers

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }

    /// Noon UTC of the `n`th day after the epoch.
    private func date(_ day: Int) -> Date {
        Date(timeIntervalSince1970: Double(day) * 86_400 + 12 * 3_600)
    }

    private static let patterns: [[(reps: Int, rpe: Double)]] = [[(3, 8), (5, 8)], [(2, 9), (6, 8)], [(4, 8.5)]]

    /// `days` sessions four days apart from `firstDay`, every weight exactly what a true 1RM of
    /// `oneRM` prescribes on the chart.
    private func sessions(oneRM: Double, days: Int, firstDay: Int) -> [OneRepMaxEstimate.Measurement] {
        (0..<days).flatMap { index in
            Self.patterns[index % Self.patterns.count].enumerated().map { group, set in
                OneRepMaxEstimate.Measurement(
                    date: date(firstDay + index * 4),
                    weight: oneRM * RPETable.fraction(reps: set.reps, rpe: set.rpe),
                    reps: set.reps, rpe: set.rpe, group: group
                )
            }
        }
    }

    /// A base lift of 150 kg trained from day 0, a variation whose true factor is `factor`
    /// trained `days` times from day 2, learned from `entered`.
    private func learn(entered: Double, factor: Double, days: Int) -> FactorEstimate.Learned? {
        let base = OneRepMaxEstimate.states(sessions(oneRM: 150, days: 30, firstDay: 0), calendar: calendar)
        let variation = FactorEstimate.days(sessions(oneRM: 150 * factor, days: days, firstDay: 2), calendar: calendar)
        return FactorEstimate.learn(entered: entered, days: variation, baseStates: base, calendar: calendar)
    }

    // MARK: - Learning

    @Test("a wrong entered factor moves to what the sets say and is proposed")
    func sr_d3eca6e2_ak_pydd_learnsAWrongFactor() throws {
        let learned = try #require(learn(entered: 0.80, factor: 0.93, days: 10))
        #expect(abs(learned.factor - 0.93) < 0.02)
        #expect(learned.measuredDays == 10)
        let proposal = try #require(FactorEstimate.proposal(entered: 0.80, learned: learned))
        #expect(proposal.entered == 0.80)
        #expect(abs(proposal.proposed - 0.93) < 0.015)
        // Above the entered value too.
        let sumo = try #require(learn(entered: 1.00, factor: 1.08, days: 10))
        #expect(try #require(FactorEstimate.proposal(entered: 1.00, learned: sumo)).proposed > 1.05)
    }

    @Test("a right entered factor stays and is never proposed")
    func sr_d3eca6e2_ak_pydd_keepsARightFactor() throws {
        let learned = try #require(learn(entered: 0.85, factor: 0.85, days: 12))
        #expect(abs(learned.factor - 0.85) < 0.005)
        #expect(FactorEstimate.proposal(entered: 0.85, learned: learned) == nil)
    }

    @Test("a proposal needs six measured days and more than 3 % and one deviation")
    func sr_d3eca6e2_ak_m1v1_thresholds() throws {
        let few = try #require(learn(entered: 0.80, factor: 0.93, days: 5))
        #expect(few.measuredDays == 5)
        #expect(FactorEstimate.proposal(entered: 0.80, learned: few) == nil)
        // 2.5 % apart: within the threshold however many days.
        let close = try #require(learn(entered: 0.80, factor: 0.82, days: 20))
        #expect(FactorEstimate.proposal(entered: 0.80, learned: close) == nil)
        // Far, but too uncertain.
        let vague = FactorEstimate.Learned(factor: 0.90, deviation: 0.2, measuredDays: 8)
        #expect(FactorEstimate.proposal(entered: 0.80, learned: vague) == nil)
    }

    @Test("a day before the base lift has an estimate measures nothing")
    func sr_d3eca6e2_ak_wywv_needsTheBaseEstimate() {
        let base = OneRepMaxEstimate.states(sessions(oneRM: 150, days: 5, firstDay: 100), calendar: calendar)
        let early = FactorEstimate.days(sessions(oneRM: 130, days: 6, firstDay: 0), calendar: calendar)
        #expect(FactorEstimate.learn(entered: 0.85, days: early, baseStates: base, calendar: calendar) == nil)
        // A base estimate more than six weeks old measures nothing either.
        let late = FactorEstimate.days(sessions(oneRM: 130, days: 6, firstDay: 200), calendar: calendar)
        #expect(FactorEstimate.learn(entered: 0.85, days: late, baseStates: base, calendar: calendar) == nil)
    }

    @Test("sets outside the reliable range teach nothing")
    func sr_d3eca6e2_ak_wywv_onlyReliableSets() {
        let long = (0..<8).map {
            OneRepMaxEstimate.Measurement(date: date(2 + $0 * 4), weight: 90, reps: 10, rpe: 8)
        }
        let easy = (0..<8).map {
            OneRepMaxEstimate.Measurement(date: date(2 + $0 * 4), weight: 90, reps: 5, rpe: 6.5)
        }
        #expect(FactorEstimate.days(long + easy, calendar: calendar).isEmpty)
    }

    @Test("a declined proposal comes back only once it moved two steps")
    func sr_d3eca6e2_ak_srvn_declines() {
        let proposal = FactorEstimate.Proposal(entered: 0.80, proposed: 0.93)
        #expect(FactorEstimate.isNews(proposal, declined: nil))
        #expect(!FactorEstimate.isNews(proposal, declined: 0.93))
        #expect(!FactorEstimate.isNews(proposal, declined: 0.92))
        #expect(FactorEstimate.isNews(proposal, declined: 0.91))
        // A decline counts only against the factor it was offered against.
        #expect(FactorEstimate.offer(proposal, entered: 0.80, declined: 0.93, declinedEntered: 0.80) == nil)
        #expect(FactorEstimate.offer(proposal, entered: 0.80, declined: 0.93, declinedEntered: 0.85) == proposal)
        #expect(FactorEstimate.offer(proposal, entered: 0.80, declined: nil, declinedEntered: nil) == proposal)
        #expect(FactorEstimate.offer(nil, entered: 0.80, declined: nil, declinedEntered: nil) == nil)
    }

    // MARK: - From the models

    private struct Store {
        var container: ModelContainer
        var profile: AthleteProfile
        var block: TrainingBlock
        var context: ModelContext { container.mainContext }
    }

    private func makeStore(name: String = "Lifter", into container: ModelContainer? = nil) throws -> Store {
        let container = try container ?? TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = name
        context.insert(profile)
        let block = TrainingBlock(); block.profile = profile
        context.insert(block)
        let cycle = TrainingCycle(); cycle.block = block; cycle.isRoot = true
        context.insert(cycle)
        return Store(container: container, profile: profile, block: block)
    }

    private func exercise(
        _ name: String, in store: Store, kind: ExerciseKind = .mainLift, base: Exercise? = nil, factor: Double? = nil
    ) -> Exercise {
        let exercise = Exercise(); exercise.name = name; exercise.kind = kind; exercise.profile = store.profile
        exercise.load = .loaded
        exercise.oneRMBaseExerciseId = base?.id
        exercise.oneRMFactor = factor
        store.context.insert(exercise)
        return exercise
    }

    /// Logs `measurements` of `exercise` as completed days of `store.block`, one day per date.
    private func log(_ measurements: [OneRepMaxEstimate.Measurement], of exercise: Exercise, in store: Store) {
        let byDay = Dictionary(grouping: measurements) { calendar.startOfDay(for: $0.date) }
        for (day, sets) in byDay {
            let trainingDay = TrainingDay()
            trainingDay.date = day.addingTimeInterval(12 * 3_600)
            trainingDay.cycle = store.block.sortedCycles.first
            trainingDay.status = .completed
            store.context.insert(trainingDay)
            let slot = PlannedExercise()
            slot.day = trainingDay
            slot.exercise = exercise
            store.context.insert(slot)
            for (index, values) in sets.sorted(by: { $0.group < $1.group }).enumerated() {
                let set = LoggedSet()
                set.setIndex = index
                set.weight = values.weight
                set.reps = values.reps
                set.rpe = values.rpe
                set.completedAt = trainingDay.date
                set.exercise = slot
                store.context.insert(set)
            }
        }
    }

    @Test("each athlete's variations learn against their own base lift, in any import order")
    func sr_d3eca6e2_ak_v66d_fromTheModels() throws {
        let container = try TestSchema.makeContainer()
        let first = try makeStore(name: "First", into: container)
        let squat = exercise("Squat", in: first)
        let pin = exercise("Pin Squat", in: first, kind: .variation, base: squat, factor: 0.80)
        let accessory = exercise("Leg Press", in: first, kind: .accessory)
        let variationSets = sessions(oneRM: 150 * 0.93, days: 10, firstDay: 2)
        // The variation's sets arrive before the base lift's (a later import of the history).
        log(variationSets, of: pin, in: first)
        log(sessions(oneRM: 150, days: 30, firstDay: 0), of: squat, in: first)

        let second = try makeStore(name: "Second", into: container)
        let otherSquat = exercise("Squat", in: second)
        let otherPin = exercise("Pin Squat", in: second, kind: .variation, base: otherSquat, factor: 0.80)
        log(sessions(oneRM: 120, days: 30, firstDay: 0), of: otherSquat, in: second)
        log(sessions(oneRM: 120 * 0.80, days: 10, firstDay: 2), of: otherPin, in: second)

        let factors = FactorEstimate.variationFactors(for: first.profile, calendar: calendar)
        let learned = try #require(factors[pin.id])
        #expect(factors[accessory.id] == nil)
        #expect(factors[otherPin.id] == nil)
        #expect(learned.baseId == squat.id)
        #expect(learned.entered == 0.80)
        #expect(abs(learned.learned.factor - 0.93) < 0.02)
        #expect(learned.proposal != nil)
        // One variation alone gives the same.
        let single = FactorEstimate.variationFactor(of: pin, among: [squat, pin, accessory], curves: .standard)
        #expect(single?.baseId == squat.id)
        #expect(FactorEstimate.variationFactor(of: accessory, among: [squat, pin, accessory], curves: .standard) == nil)
        // The export's records (`profile.learnedFactors`).
        let records = try #require(InterchangeExport.LearnedFactorRecord.records(factors))
        #expect(records.map(\.exerciseId) == [pin.id])
        #expect(records.first?.baseExerciseId == squat.id)
        #expect(records.first?.proposed == learned.proposal?.proposed)
        #expect(records.first?.factor == (learned.learned.factor * 1000).rounded() / 1000)
        #expect(InterchangeExport.LearnedFactorRecord.records([:]) == nil)

        let others = FactorEstimate.variationFactors(for: second.profile, calendar: calendar)
        let right = try #require(others[otherPin.id])
        #expect(abs(right.learned.factor - 0.80) < 0.005)
        #expect(right.proposal == nil)
    }
}
