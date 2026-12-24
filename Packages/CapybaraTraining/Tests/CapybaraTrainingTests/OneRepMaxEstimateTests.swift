import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #664: the running 1RM estimate from every rated set, its spread, the proposal to adopt
/// it as the working 1RM, and the adoption itself.
@Suite("OneRepMaxEstimate")
@MainActor
struct OneRepMaxEstimateTests {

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

    /// A single at RPE 10: reads as exactly its weight, with the smallest error.
    private func single(_ day: Int, _ weight: Double) -> OneRepMaxEstimate.Measurement {
        .init(date: date(day), weight: weight, reps: 1, rpe: 10)
    }

    /// A state as the filter would leave it, for the proposal rule.
    private func state(
        _ day: Int, _ kilograms: Double, deviation: Double = 0.015, reading: Double? = nil
    ) -> OneRepMaxEstimate.State {
        .init(
            date: calendar.startOfDay(for: date(day)), kilograms: kilograms,
            relativeDeviation: deviation, dayReading: reading ?? kilograms
        )
    }

    private func proposal(
        working: Double, _ states: [OneRepMaxEstimate.State], today: Int, increment: Double = 0.5
    ) -> OneRepMaxEstimate.Proposal? {
        OneRepMaxEstimate.proposal(
            working: working, states: states, now: date(today), oneRMIncrement: increment, calendar: calendar
        )
    }

    // MARK: - Filter

    @Test("sets that say nothing about the max are left out")
    func sr_cb9bc84b_ak_fyx8_exclusions() {
        let unusable: [OneRepMaxEstimate.Measurement] = [
            .init(date: date(0), weight: 100, reps: 5, rpe: 5.5),
            .init(date: date(0), weight: 100, reps: 13, rpe: 9),
            .init(date: date(0), weight: 0, reps: 5, rpe: 8),
            .init(date: date(0), weight: 100, reps: 0, rpe: 8),
            // 12 reps with 4 in reserve: 16 reps to failure, past the table.
            .init(date: date(0), weight: 100, reps: 12, rpe: 6)
        ]
        #expect(unusable.allSatisfy { !$0.isUsable })
        #expect(OneRepMaxEstimate.states(unusable, calendar: calendar).isEmpty)
        #expect(OneRepMaxEstimate.Measurement(date: date(0), weight: 100, reps: 12, rpe: 7).isUsable)
    }

    @Test("the first measurement starts the estimate with its own error")
    func sr_cb9bc84b_ak_by37_firstMeasurement() throws {
        let states = OneRepMaxEstimate.states([single(0, 100)], calendar: calendar)
        let first = try #require(states.first)
        #expect(states.count == 1)
        #expect(first.date == calendar.startOfDay(for: date(0)))
        #expect(abs(first.kilograms - 100) < 0.001)
        #expect(abs(first.relativeDeviation - OneRepMaxEstimate.baseError) < 0.0001)
        #expect(abs(first.band - 100 * 0.02 * 1.28) < 0.001)
    }

    @Test("the estimate follows a real change within a few sessions and gets surer with data")
    func sr_cb9bc84b_ak_by37_convergence() throws {
        let measurements = (0..<3).map { single($0 * 3, 100) } + (0..<5).map { single(9 + $0 * 3, 110) }
        let states = OneRepMaxEstimate.states(measurements, calendar: calendar)
        #expect(states.count == 8)
        // Before the change it sits on 100, surer than after the first day.
        #expect(abs(states[2].kilograms - 100) < 0.001)
        #expect(states[2].relativeDeviation < states[0].relativeDeviation)
        // One session at the new level moves it a third of the way, three sessions two thirds.
        #expect(states[3].kilograms > 102 && states[3].kilograms < 105)
        #expect(states[5].kilograms > 106 && states[5].kilograms < 108)
        #expect(states[7].kilograms > 108 && states[7].kilograms < 110)
    }

    @Test("a precise set outweighs a vague one")
    func sr_cb9bc84b_ak_qz0f_weighting() throws {
        // The same day: a single at RPE 10 says 100, a set of eight at RPE 6 says 120.
        let vagueWeight = 120 * RPETable.fraction(reps: 8, rpe: 6)
        let states = OneRepMaxEstimate.states([
            single(0, 100),
            .init(date: date(0), weight: vagueWeight, reps: 8, rpe: 6, group: 1)
        ], calendar: calendar)
        let day = try #require(states.first)
        #expect(states.count == 1)
        #expect(day.kilograms > 100 && day.kilograms < 103)
        #expect(day.dayReading > 100 && day.dayReading < 103)
    }

    @Test("reps in reserve, more reps and later groups make a set count less")
    func sr_cb9bc84b_ak_qz0f_measurementError() {
        func error(reps: Int, rpe: Double, group: Int = 0) -> Double {
            OneRepMaxEstimate.Measurement(date: date(0), weight: 100, reps: reps, rpe: rpe, group: group).error
        }
        #expect(abs(error(reps: 1, rpe: 10) - 0.02) < 1e-9)
        #expect(abs(error(reps: 1, rpe: 9) - 0.03) < 1e-9)
        #expect(abs(error(reps: 5, rpe: 8) - 0.056) < 1e-9)
        #expect(abs(error(reps: 1, rpe: 10, group: 1) - 0.035) < 1e-9)
        // Fatigue counts for at most two earlier groups.
        #expect(error(reps: 1, rpe: 10, group: 2) == error(reps: 1, rpe: 10, group: 5))
    }

    @Test("without new sets the estimate keeps its value and its spread grows")
    func sr_cb9bc84b_ak_yg4r_spreadGrows() throws {
        let states = OneRepMaxEstimate.states([single(0, 100), single(3, 100), single(6, 100)], calendar: calendar)
        let last = try #require(states.last)
        let sameDay = try #require(OneRepMaxEstimate.current(states, now: date(6), calendar: calendar))
        let later = try #require(OneRepMaxEstimate.current(states, now: date(34), calendar: calendar))
        #expect(abs(sameDay.relativeDeviation - last.relativeDeviation) < 1e-12)
        #expect(sameDay.supportDays == 3)
        #expect(later.kilograms == last.kilograms)
        let expected = (last.relativeDeviation * last.relativeDeviation + 28 * 0.004 * 0.004).squareRoot()
        #expect(abs(later.relativeDeviation - expected) < 1e-9)
        #expect(later.lastMeasured == last.date)
        // After seven weeks no measured day lies in the six-week window any more.
        let stale = try #require(OneRepMaxEstimate.current(states, now: date(60), calendar: calendar))
        #expect(stale.supportDays == 0)
        // Nothing before the first measured day.
        #expect(OneRepMaxEstimate.current(states, now: date(-1), calendar: calendar) == nil)
    }

    // MARK: - Proposal

    @Test("a clearly lower estimate, carried by three recent days, proposes the rounded value")
    func sr_ec840006_ak_w8n7_proposesLower() throws {
        let states = [state(0, 105), state(4, 104.5), state(8, 104.2)]
        let result = try #require(proposal(working: 111.5, states, today: 10))
        #expect(result.proposed == 104)
        #expect(result.working == 111.5)
        #expect(result.isLower)
        #expect(result.estimate.supportDays == 3)
    }

    @Test("a clearly higher estimate proposes upward, rounded to the 1RM step")
    func sr_ec840006_ak_w8n7_proposesHigher() throws {
        let states = [state(0, 105), state(4, 106), state(8, 106.4)]
        let result = try #require(proposal(working: 100, states, today: 8, increment: 2.5))
        #expect(result.proposed == 107.5)
        #expect(!result.isLower)
    }

    @Test("no proposal on too little or too old data")
    func sr_ec840006_ak_f9x2_needsRecentSupport() {
        // Two measured days only.
        #expect(proposal(working: 111.5, [state(4, 104), state(8, 104)], today: 10) == nil)
        // Three days, but the oldest has left the six-week window.
        #expect(proposal(working: 111.5, [state(0, 104), state(30, 104), state(40, 104)], today: 43) == nil)
        // Three days in the window, the last one more than four weeks ago.
        #expect(proposal(working: 111.5, [state(2, 104), state(5, 104), state(8, 104)], today: 40) == nil)
        // No working 1RM to compare with.
        #expect(proposal(working: 0, [state(0, 104), state(4, 104), state(8, 104)], today: 10) == nil)
    }

    @Test("no proposal while the estimate is close to the working 1RM or too unsure")
    func sr_ec840006_ak_f9x2_needsClearDistance() {
        let near = [state(0, 104), state(4, 104), state(8, 104)]
        // 1 % away: within the threshold.
        #expect(proposal(working: 105, near, today: 10) == nil)
        // 7 % away, but one standard deviation is 8 %.
        let unsure = [state(0, 104, deviation: 0.08), state(4, 104, deviation: 0.08), state(8, 104, deviation: 0.08)]
        #expect(proposal(working: 111.5, unsure, today: 10) == nil)
    }

    @Test("one of the last two days reading on the other side holds the proposal back")
    func sr_ec840006_ak_f9x2_lastTwoDaysMustAgree() {
        let mixed = [state(0, 104), state(4, 104, reading: 113), state(8, 104, reading: 103)]
        #expect(proposal(working: 111.5, mixed, today: 10) == nil)
        let lastOff = [state(0, 104), state(4, 104, reading: 103), state(8, 104, reading: 112)]
        #expect(proposal(working: 111.5, lastOff, today: 10) == nil)
        // An older day on the other side doesn't matter.
        let agreed = [state(0, 104, reading: 113), state(4, 104, reading: 103), state(8, 104, reading: 105)]
        #expect(proposal(working: 111.5, agreed, today: 10) != nil)
    }

    @Test("no proposal when the rounded estimate is the working 1RM")
    func sr_ec840006_ak_f9x2_roundedToWorking() {
        // 4.6 % below 110, but on a 10 kg grid it rounds back to 110.
        let states = [state(0, 105), state(4, 105), state(8, 105)]
        #expect(proposal(working: 110, states, today: 10, increment: 10) == nil)
    }

    @Test("a declined proposal comes back only once it moved on by a 1RM step")
    func sr_ec840006_ak_fbkx_declinedProposal() throws {
        let states = [state(0, 105), state(4, 104.5), state(8, 104.2)]
        let result = try #require(proposal(working: 111.5, states, today: 10))
        #expect(OneRepMaxEstimate.isNews(result, declined: nil, oneRMIncrement: 0.5))
        #expect(!OneRepMaxEstimate.isNews(result, declined: 104, oneRMIncrement: 0.5))
        #expect(OneRepMaxEstimate.isNews(result, declined: 104.5, oneRMIncrement: 0.5))
        #expect(!OneRepMaxEstimate.isNews(result, declined: 105, oneRMIncrement: 2.5))
        #expect(OneRepMaxEstimate.isNews(result, declined: 106.5, oneRMIncrement: 2.5))
    }

    // MARK: - From the models

    private struct Store {
        var container: ModelContainer
        var profile: AthleteProfile
        var block: TrainingBlock
        var lift: Exercise
        var context: ModelContext { container.mainContext }
    }

    private func makeStore() throws -> Store {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = "Lifter"
        context.insert(profile)
        let block = TrainingBlock(); block.profile = profile
        context.insert(block)
        let cycle = TrainingCycle(); cycle.block = block; cycle.isRoot = true
        context.insert(cycle)
        let lift = Exercise(); lift.name = "Bench Press"; lift.kind = .mainLift; lift.profile = profile
        lift.load = .loaded
        context.insert(lift)
        return Store(container: container, profile: profile, block: block, lift: lift)
    }

    /// A day of `store.block` with one slot of `exercise` and the given sets (weight, reps, RPE).
    @discardableResult
    private func train(
        _ store: Store, day: Int, _ exercise: Exercise? = nil, substitute: Exercise? = nil,
        status: TrainingDayStatus = .completed, ratedPerSet: Bool = false, sets: [(Double, Int, Double?)]
    ) -> TrainingDay {
        let trainingDay = TrainingDay()
        trainingDay.date = date(day)
        // Logged in the app: started, each set checked off with its own seconds. Otherwise as an
        // import writes it: never started, every set on a whole minute from noon.
        if ratedPerSet { trainingDay.startedAt = date(day) }
        trainingDay.cycle = store.block.sortedCycles.first
        trainingDay.status = status
        store.context.insert(trainingDay)
        let slot = PlannedExercise()
        slot.exercise = exercise ?? store.lift
        slot.loggedExercise = substitute
        slot.plannedSets = sets.count
        slot.day = trainingDay
        store.context.insert(slot)
        for (index, values) in sets.enumerated() {
            let set = LoggedSet()
            set.setIndex = index
            set.weight = values.0
            set.reps = values.1
            set.rpe = values.2
            set.completedAt = ratedPerSet ? date(day).addingTimeInterval(Double(index) * 150 + 17) : date(day)
            set.exercise = slot
            store.context.insert(set)
        }
        return trainingDay
    }

    /// Code review E4: two sessions on one calendar day with the same lift in the same slot. Both
    /// start at midnight (planned and imported days do), so only the day's start and id keep
    /// their sets apart; the order the store hands them out in must not change the measurements.
    @Test("two sessions on one day give the same measurements in any order")
    func sr_cb9bc84b_ak_s3xr_twoSessionsOneDay() {
        let midnight = calendar.startOfDay(for: date(3))
        func sets(_ dayID: String, started: Date?, weights: [Double]) -> [OneRepMaxEstimate.DoneSet] {
            weights.enumerated().map { index, weight in
                OneRepMaxEstimate.DoneSet(
                    dayDate: midnight, slotOrder: 0, setIndex: index, weight: weight, reps: 5, rpe: 8,
                    dayStartedAt: started, dayID: dayID
                )
            }
        }
        let morning = sets("B", started: midnight.addingTimeInterval(7 * 3_600), weights: [100, 100])
        let evening = sets("A", started: midnight.addingTimeInterval(18 * 3_600), weights: [90, 100])
        let one = OneRepMaxEstimate.measurements(morning + evening, calendar: calendar)
        let shuffled: [OneRepMaxEstimate.DoneSet] = Array(evening.reversed()) + Array(morning.reversed())
        let other = OneRepMaxEstimate.measurements(shuffled, calendar: calendar)
        #expect(one == other)
        // The morning's group comes first, the evening's sets stay together after it.
        #expect(one.map(\.weight) == [100, 90, 100])
        #expect(one.map(\.group) == [0, 1, 2])

        let unstarted = sets("B", started: nil, weights: [100]) + sets("A", started: nil, weights: [90])
        #expect(OneRepMaxEstimate.measurements(unstarted, calendar: calendar)
            == OneRepMaxEstimate.measurements(Array(unstarted.reversed()), calendar: calendar))
        #expect(OneRepMaxEstimate.measurements(unstarted, calendar: calendar).map(\.weight) == [90, 100])
    }

    @Test("equal sets in a row are one measurement, read from the first rated one")
    func sr_cb9bc84b_ak_fyx8_groupsEqualSets() throws {
        let store = try makeStore()
        train(store, day: 0, sets: [
            (100, 5, nil), (100, 5, 8), (100, 5, 9),   // one group, rated from its second set
            (90, 5, 8), (90, 5, 8.5),                  // the back-off group
            (90, 8, 9)                                 // other reps: a third group
        ])
        let measurements = OneRepMaxEstimate.measurements(for: store.lift, calendar: calendar)
        #expect(measurements.map(\.weight) == [100, 90, 90])
        #expect(measurements.map(\.reps) == [5, 5, 8])
        #expect(measurements.map(\.rpe) == [8, 8, 9])
        #expect(measurements.map(\.group) == [0, 1, 2])
    }

    @Test("unrated ramp-up sets and ratings below RPE 6 neither measure nor count as fatigue")
    func sr_cb9bc84b_ak_fyx8_skipsUnusableSets() throws {
        let store = try makeStore()
        train(store, day: 0, sets: [
            (60, 5, nil), (80, 3, nil),               // ramp-up without a rating
            (100, 5, 5.5), (100, 5, 7), (100, 5, 8),  // rated from the first set at RPE 6 or more
            (110, 1, 9)
        ])
        let measurements = OneRepMaxEstimate.measurements(for: store.lift, calendar: calendar)
        #expect(measurements.map(\.weight) == [100, 110])
        #expect(measurements.map(\.rpe) == [7, 9])
        #expect(measurements.map(\.group) == [0, 1])
    }

    @Test("on a day rated set by set every rated set measures, read after the sets before it")
    func sr_cb9bc84b_ak_m3cj_perSetDay() throws {
        let store = try makeStore()
        // A fresh 1RM of 120 kg: an unrated ramp-up, then five sets of five at RPE 8, each as the
        // general fatigue plans it after the working sets before.
        let curve = LoadCurve.standard
        let weights = (0..<5).map { (120 * curve.fraction(reps: 5, rpe: 8, priorSets: $0) * 2).rounded() / 2 }
        let day = train(store, day: 0, ratedPerSet: true, sets: [(60, 5, nil)] + weights.map { ($0, 5, 8) })
        #expect(day.isRatedPerSet(calendar: calendar))
        let measurements = OneRepMaxEstimate.measurements(for: store.lift, calendar: calendar)
        #expect(measurements.map(\.weight) == weights)
        // The unrated ramp-up set tires nothing: it isn't among the sets before.
        #expect(measurements.map(\.priorSets) == [0, 1, 2, 3, 4])
        #expect(measurements.map(\.group) == [0, 1, 2, 3, 4])
        #expect(measurements.allSatisfy { $0.ratedPerSet && $0.sharedWith == 5 })
        // Each set reads the 1RM of a fresh one: later sets at the same RPE aren't a weaker day.
        let implied = measurements.map { exp($0.logValue) }
        #expect(implied.allSatisfy { abs($0 / 120 - 1) < 0.01 })

        // The same day as an imported record: equal sets in a row count once.
        let imported = try makeStore()
        train(imported, day: 0, sets: [(100, 5, 8), (100, 5, 8), (100, 5, 8)])
        let rows = OneRepMaxEstimate.measurements(for: imported.lift, calendar: calendar)
        #expect(rows.count == 1)
        #expect(rows.first?.ratedPerSet == false)
        // The record test reads every day as before #1091.
        let groups = OneRepMaxEstimate.measurements(for: store.lift, reading: .groups, calendar: calendar)
        #expect(groups.allSatisfy { $0.priorSets == 0 && !$0.ratedPerSet })
    }

    @Test("a day rated set by set counts about as much as one set")
    func sr_cb9bc84b_ak_m3cj_dayWeighsAsOneSet() throws {
        let perSet = (0..<5).map { index in
            OneRepMaxEstimate.Measurement(
                date: date(0), weight: 100 * LoadCurve.standard.fraction(reps: 5, rpe: 8, priorSets: index),
                reps: 5, rpe: 8, group: index, priorSets: index, ratedPerSet: true, sharedWith: 5
            )
        }
        let day = try #require(OneRepMaxEstimate.states(perSet, calendar: calendar).first)
        let one = try #require(OneRepMaxEstimate.states(Array(perSet.prefix(1)).map { measurement in
            var single = measurement
            single.sharedWith = 1
            return single
        }, calendar: calendar).first)
        #expect(abs(day.kilograms / 100 - 1) < 1e-6)
        // Five sets of one day are surer than none, but never surer than one fresh set.
        #expect(day.relativeDeviation >= one.relativeDeviation)
        #expect(day.relativeDeviation < one.relativeDeviation * 1.5)
        #expect(abs(perSet[1].error - perSet[1].setError * 5.0.squareRoot()) < 1e-12)
    }

    @Test("only completed days count, substituted slots count for the exercise done")
    func sr_cb9bc84b_ak_d527_readsTheHistorySlots() throws {
        let store = try makeStore()
        let other = Exercise(); other.name = "Squat"; other.kind = .mainLift; other.profile = store.profile
        store.context.insert(other)
        train(store, day: 0, sets: [(100, 3, 8)])
        train(store, day: 3, status: .planned, sets: [(105, 3, 8)])
        // Planned as the squat, done as the bench press.
        train(store, day: 6, other, substitute: store.lift, sets: [(102.5, 3, 8)])
        // Planned as the bench press, done as the squat.
        train(store, day: 9, store.lift, substitute: other, sets: [(140, 3, 8)])
        #expect(OneRepMaxEstimate.measurements(for: store.lift, calendar: calendar).map(\.weight) == [100, 102.5])
        #expect(OneRepMaxEstimate.measurements(for: other, calendar: calendar).map(\.weight) == [140])
        #expect(OneRepMaxEstimate.states(for: store.lift, calendar: calendar).count == 2)
    }

    @Test("a lift's estimate is compared with the working 1RM of the running block")
    func sr_cb9bc84b_ak_d527_liftEstimates() throws {
        let store = try makeStore()
        // Triples at RPE 8 with 91.5 kg read as 91.5 / 0.863 = 106 kg, on three days.
        for day in [0, 4, 8] {
            train(store, day: day, sets: [(91.5, 3, 8)])
        }
        let snapshot = StrengthSnapshot()
        snapshot.oneRepMaxes = [store.lift.id: 106]
        snapshot.profile = store.profile
        store.context.insert(snapshot)
        let unmeasured = Exercise(); unmeasured.name = "Deadlift"; unmeasured.kind = .mainLift
        unmeasured.profile = store.profile
        store.context.insert(unmeasured)

        func estimates(block: TrainingBlock?) -> [OneRepMaxEstimate.LiftEstimate] {
            OneRepMaxEstimate.liftEstimates(
                [store.lift, unmeasured], allMetrics: [store.lift, unmeasured], snapshot: snapshot,
                block: block, oneRMIncrement: 0.5, now: date(9), calendar: calendar
            )
        }
        // The snapshot agrees with the sets: an estimate, no proposal. No entry without sets.
        let agreeing = estimates(block: nil)
        #expect(agreeing.map(\.id) == [store.lift.id])
        #expect(agreeing.first?.working == 106)
        #expect(agreeing.first?.proposal == nil)
        #expect(abs((agreeing.first?.current.kilograms ?? 0) - 91.5 / 0.863) < 0.01)

        // The block froze 115: that is the working 1RM, and the estimate proposes 106.
        store.block.plannedOneRepMaxes = [store.lift.id: 115]
        let frozen = try #require(estimates(block: store.block).first)
        #expect(frozen.working == 115)
        #expect(frozen.proposal?.proposed == 106)
    }

    // MARK: - Adoption

    @Test("adopting writes today's 1RM as estimated and replaces the running block's frozen value")
    func sr_01b3863b_ak_x8sp_adoptEstimate() throws {
        let store = try makeStore()
        let other = UUID()
        let old = StrengthSnapshot()
        old.effectiveDate = date(0)
        old.oneRepMaxes = [store.lift.id: 111.5, other: 150]
        old.profile = store.profile
        store.context.insert(old)
        store.block.plannedOneRepMaxes = [store.lift.id: 111.5, other: 150]

        let adopted = OneRepMax.adoptEstimate(
            104, for: store.lift.id, profile: store.profile, snapshots: [old],
            context: store.context, block: store.block, calendar: calendar, now: date(30)
        )
        #expect(adopted.id != old.id)
        #expect(adopted.oneRepMaxes[store.lift.id] == 104)
        #expect(adopted.oneRepMaxes[other] == 150)
        #expect(adopted.oneRMSources[store.lift.id] == .estimated)
        #expect(old.oneRepMaxes[store.lift.id] == 111.5)
        #expect(store.block.plannedOneRepMaxes == [store.lift.id: 104, other: 150])
        #expect(OneRepMax.effective(
            for: store.lift, allMetrics: [store.lift], block: store.block, snapshot: old
        ) == 104)
    }

    @Test("a past training day gets the value from its own date on")
    func sr_01b3863b_ak_x8sp_adoptForPastDay() throws {
        let store = try makeStore()
        let old = StrengthSnapshot()
        old.effectiveDate = date(0)
        old.oneRepMaxes = [store.lift.id: 111.5]
        old.profile = store.profile
        store.context.insert(old)
        let adopted = OneRepMax.adoptEstimate(
            104, for: store.lift.id, profile: store.profile, snapshots: [old],
            context: store.context, at: date(28), calendar: calendar, now: date(30)
        )
        #expect(calendar.isDate(adopted.effectiveDate, inSameDayAs: date(28)))
        #expect(PhysiologyResolver.snapshot(for: date(28), in: [old, adopted])?.oneRepMaxes[store.lift.id] == 104)
    }

    @Test("deleting the adopted value gives the block its frozen 1RM back")
    func sr_01b3863b_ak_q85j_undoAdoption() throws {
        let store = try makeStore()
        let old = StrengthSnapshot()
        old.effectiveDate = date(0)
        old.oneRepMaxes = [store.lift.id: 111.5]
        old.profile = store.profile
        store.context.insert(old)
        store.block.plannedOneRepMaxes = [store.lift.id: 111.5]
        let untouched = TrainingBlock(); untouched.profile = store.profile
        untouched.plannedOneRepMaxes = [store.lift.id: 120]
        store.context.insert(untouched)

        let adopted = OneRepMax.adoptEstimate(
            104, for: store.lift.id, profile: store.profile, snapshots: [old],
            context: store.context, block: store.block, calendar: calendar, now: date(30)
        )
        OneRepMax.removeChangePoint(
            for: store.lift.id, at: date(30), snapshots: [old, adopted], context: store.context,
            blocks: [store.block, untouched], calendar: calendar
        )
        #expect(adopted.oneRepMaxes[store.lift.id] == 111.5)
        #expect(store.block.plannedOneRepMaxes[store.lift.id] == 111.5)
        #expect(untouched.plannedOneRepMaxes[store.lift.id] == 120)
    }

    @Test("a block without frozen 1RMs stays without them")
    func sr_01b3863b_ak_q85j_adoptWithoutPins() throws {
        let store = try makeStore()
        let adopted = OneRepMax.adoptEstimate(
            104, for: store.lift.id, profile: store.profile, snapshots: [],
            context: store.context, block: store.block, calendar: calendar, now: date(30)
        )
        #expect(adopted.oneRepMaxes[store.lift.id] == 104)
        #expect(store.block.plannedOneRepMaxes.isEmpty)
    }

    @Test("the Claude export writes an adopted running estimate as projected")
    func sr_01b3863b_ak_zy7p_exportedSource() {
        #expect(OneRMSource.estimated.exported == .projected)
        #expect(OneRMSource.projected.exported == .projected)
        #expect(OneRMSource.entered.exported == .entered)
    }

    @Test("Deleting an estimate taken over gives the block its own frozen 1RM back, not the history's")
    func sr_01b3863b_ak_q85j_undoAdoptionToTheBlocksOwnValue() throws {
        let store = try makeStore()
        let old = StrengthSnapshot()
        old.effectiveDate = date(0)
        old.oneRepMaxes = [store.lift.id: 111.5]
        old.profile = store.profile
        store.context.insert(old)
        store.block.plannedOneRepMaxes = [store.lift.id: 115]

        let adopted = OneRepMax.adoptEstimate(
            104, for: store.lift.id, profile: store.profile, snapshots: [old],
            context: store.context, block: store.block, calendar: calendar, now: date(30)
        )
        #expect(store.block.plannedOneRepMaxes[store.lift.id] == 104)
        OneRepMax.removeChangePoint(
            for: store.lift.id, at: date(30), snapshots: [old, adopted], context: store.context,
            blocks: [store.block], calendar: calendar
        )
        #expect(store.block.plannedOneRepMaxes[store.lift.id] == 115)
        #expect(store.block.pinsBeforeAdoption.isEmpty)

        // Two adoptions: deleting the newer one gives back the older one, then the frozen value.
        let first = OneRepMax.adoptEstimate(
            105, for: store.lift.id, profile: store.profile, snapshots: [old],
            context: store.context, block: store.block, calendar: calendar, now: date(31)
        )
        let second = OneRepMax.adoptEstimate(
            108, for: store.lift.id, profile: store.profile, snapshots: [old, first],
            context: store.context, block: store.block, calendar: calendar, now: date(32)
        )
        OneRepMax.removeChangePoint(
            for: store.lift.id, at: date(32), snapshots: [old, first, second], context: store.context,
            blocks: [store.block], calendar: calendar
        )
        #expect(store.block.plannedOneRepMaxes[store.lift.id] == 105)
        OneRepMax.removeChangePoint(
            for: store.lift.id, at: date(31), snapshots: [old, first, second], context: store.context,
            blocks: [store.block], calendar: calendar
        )
        #expect(store.block.plannedOneRepMaxes[store.lift.id] == 115)
    }

    @Test("Correcting an estimate taken over reaches the running block; deleting it then restores the frozen 1RM")
    func sr_01b3863b_ak_vvrj_correctAdoptedValue() throws {
        let store = try makeStore()
        let old = StrengthSnapshot()
        old.effectiveDate = date(0)
        old.oneRepMaxes = [store.lift.id: 111.5]
        old.profile = store.profile
        store.context.insert(old)
        store.block.plannedOneRepMaxes = [store.lift.id: 115]
        let adopted = OneRepMax.adoptEstimate(
            104, for: store.lift.id, profile: store.profile, snapshots: [old],
            context: store.context, block: store.block, calendar: calendar, now: date(30)
        )
        let change = OneRepMax.OneRepMaxChange(date: date(30), kilograms: 104, source: .estimated)

        OneRepMax.correct(
            change, to: 106, at: date(31), for: store.lift.id, profile: store.profile,
            snapshots: [old, adopted], context: store.context, blocks: [store.block], calendar: calendar
        )
        #expect(store.block.plannedOneRepMaxes[store.lift.id] == 106)

        let snapshots = try store.context.fetch(FetchDescriptor<StrengthSnapshot>())
        OneRepMax.removeChangePoint(
            for: store.lift.id, at: date(31), snapshots: snapshots, context: store.context,
            blocks: [store.block], calendar: calendar
        )
        #expect(store.block.plannedOneRepMaxes[store.lift.id] == 115)
    }
}
