import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #734: the athlete's own load–reps curve, how it is learned from the sets, and that the
/// weights, the implied 1RMs and the record test read it.
@Suite("LoadCurve")
@MainActor
struct LoadCurveTests {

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

    /// The day's sets, cycling through four patterns: a heavy set and a longer back-off set.
    private static let patterns: [[(reps: Int, rpe: Double)]] = [
        [(1, 8), (5, 8)], [(3, 9), (6, 7)], [(2, 8), (8, 8)], [(1, 9), (4, 7)]
    ]

    /// `days` sessions three days apart of a lift whose true 1RM is `oneRM` and whose curve has
    /// `slope` (and the general fatigue): every weight is what that curve prescribes after the sets
    /// before it, to the nearest 0.5 kg.
    private func sessions(
        oneRM: Double, slope: Double, days: Int, rpeShift: Double = 0
    ) -> [OneRepMaxEstimate.Measurement] {
        let curve = LoadCurve(slope: slope)
        return (0..<days).flatMap { index in
            Self.patterns[index % 4].enumerated().map { group, set in
                let rpe = set.rpe + rpeShift
                // Issue #1091: the back-off set comes after the heavy one, so it carries the
                // general fatigue per set before it, as the app reads it.
                let weight = (oneRM * curve.fraction(reps: set.reps, rpe: rpe, priorSets: group) * 2).rounded() / 2
                return OneRepMaxEstimate.Measurement(
                    date: date(index * 3), weight: weight, reps: set.reps, rpe: rpe, group: group, priorSets: group
                )
            }
        }
    }

    private func learn(_ measurements: [UUID: [OneRepMaxEstimate.Measurement]]) -> [UUID: LoadCurve.Learned] {
        LoadCurve.learn(measurements, calendar: calendar)
    }

    // MARK: - The curve

    @Test("the standard curve is the RPE table")
    func sr_f69bf59d_ak_xk7b_standardIsTheTable() {
        for reps in 0...14 {
            for rpe in stride(from: 5.0, through: 10.5, by: 0.5) {
                #expect(LoadCurve.standard.fraction(reps: reps, rpe: rpe) == RPETable.fraction(reps: reps, rpe: rpe))
            }
        }
    }

    @Test("a curve bends the table along the reps to failure and keeps the single at RPE 10")
    func sr_f69bf59d_ak_xk7b_bendsTheTable() {
        let curve = LoadCurve(slope: -0.1)
        #expect(curve.fraction(reps: 1, rpe: 10) == 1)
        // 5 @ 8: e = 7, (e − 1) / 10 = 0.6.
        let expected = RPETable.fraction(reps: 5, rpe: 8) * exp(-0.06)
        #expect(abs(curve.fraction(reps: 5, rpe: 8) - expected) < 1e-12)
        // The same clamping as the table: RPE under 6 reads as 6, past 15 reps to failure as 15.
        #expect(curve.fraction(reps: 5, rpe: 5) == curve.fraction(reps: 5, rpe: 6))
        #expect(curve.fraction(reps: 14, rpe: 6) == curve.fraction(reps: 11, rpe: 6))
        #expect(curve.fraction(reps: 0, rpe: 8) == 0)
        // A negative slope asks less of a long set, a positive one more.
        #expect(curve.fraction(reps: 8, rpe: 8) < RPETable.fraction(reps: 8, rpe: 8))
        #expect(LoadCurve(slope: 0.1).fraction(reps: 8, rpe: 8) > RPETable.fraction(reps: 8, rpe: 8))
    }

    @Test("the implied 1RM inverts the weight suggestion under the same curve")
    func sr_f69bf59d_ak_xk7b_inverse() throws {
        let curve = LoadCurve(slope: -0.12)
        for (reps, rpe) in [(1, 9.0), (3, 8.0), (5, 7.5), (8, 8.0)] {
            let weight = WeightSuggestion.midpoint(oneRM: 140, reps: reps, targetRPE: rpe, curve: curve)
            let implied = try #require(OneRepMax.estimated(weight: weight, reps: reps, rpe: rpe, curve: curve))
            #expect(abs(implied - 140) < 1e-9)
        }
    }

    // MARK: - Learning

    @Test("the filter learns a known slope from sets that follow it")
    func sr_f69bf59d_ak_jm9m_learnsAKnownSlope() throws {
        for slope in [-0.10, 0.08] {
            let lifts = [UUID(), UUID(), UUID()]
            let learned = learn([
                lifts[0]: sessions(oneRM: 100, slope: slope, days: 30),
                lifts[1]: sessions(oneRM: 150, slope: slope, days: 30),
                lifts[2]: sessions(oneRM: 180, slope: slope, days: 30)
            ])
            for lift in lifts {
                let curve = try #require(learned[lift])
                #expect(abs(curve.slope - slope) < 0.015)
                // Pulled a little towards the chart, never past the truth.
                #expect(abs(curve.slope) < abs(slope))
                #expect(curve.deviation > 0 && curve.deviation < 0.04)
                #expect(curve.measuredDays == 30)
                #expect(curve.isPersonal)
                #expect(curve.curve == LoadCurve(slope: LoadCurve.slopeInForce(curve.slope)))
            }
        }
    }

    @Test("sets that follow the table leave the curve at the table")
    func sr_f69bf59d_ak_jm9m_staysAtTheTable() throws {
        let lift = UUID()
        let learned = try #require(learn([lift: sessions(oneRM: 120, slope: 0, days: 30)])[lift])
        #expect(abs(learned.slope) < 0.005)
    }

    @Test("a lift needs 20 measured training days for its own curve")
    func sr_f69bf59d_ak_zhk7_threshold() throws {
        let lift = UUID()
        let short = try #require(learn([lift: sessions(oneRM: 100, slope: -0.1, days: 19)])[lift])
        #expect(short.measuredDays == 19)
        #expect(!short.isPersonal)
        #expect(short.curve == .standard)
        #expect(LoadCurves(lifts: [lift: short]).curve(forLift: lift) == .standard)

        let enough = try #require(learn([lift: sessions(oneRM: 100, slope: -0.1, days: 20)])[lift])
        #expect(enough.isPersonal)
        #expect(enough.curve.slope < 0)
    }

    @Test("sets under RPE 7 teach nothing")
    func sr_f69bf59d_ak_jm9m_easySetsAreLeftOut() throws {
        let lift = UUID()
        let easy = sessions(oneRM: 100, slope: -0.2, days: 30, rpeShift: -2.5).filter { $0.rpe < 7 }
        #expect(!easy.isEmpty)
        #expect(learn([lift: easy]).isEmpty)
        // Mixed in, they change neither the slope nor the measured days.
        let hard = sessions(oneRM: 100, slope: -0.1, days: 30)
        let mixed = (hard + easy).sorted { ($0.date, $0.group) < ($1.date, $1.group) }
        #expect(learn([lift: mixed])[lift] == learn([lift: hard])[lift])
    }

    @Test("a lift with few sets leans on the athlete's slope")
    func sr_f69bf59d_ak_zhk7_sharesTheAthletesSlope() throws {
        let rich = [UUID(), UUID()]
        let sparse = UUID()
        let learned = learn([
            rich[0]: sessions(oneRM: 100, slope: -0.12, days: 40),
            rich[1]: sessions(oneRM: 160, slope: -0.12, days: 40),
            sparse: Array(sessions(oneRM: 180, slope: -0.12, days: 3))
        ])
        let sparseCurve = try #require(learned[sparse])
        let alone = try #require(learn([sparse: Array(sessions(oneRM: 180, slope: -0.12, days: 3))])[sparse])
        // With the athlete's other lifts it knows more than from its own three days.
        #expect(sparseCurve.slope < alone.slope)
        #expect(sparseCurve.deviation < alone.deviation)
        #expect(!sparseCurve.isPersonal)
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

    private func lift(_ name: String, in store: Store, kind: ExerciseKind = .mainLift) -> Exercise {
        let lift = Exercise(); lift.name = name; lift.kind = kind; lift.profile = store.profile
        lift.load = .loaded
        store.context.insert(lift)
        return lift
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
            slot.exercise = exercise
            slot.plannedSets = sets.count
            slot.day = trainingDay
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

    @Test("a history imported afterwards counts at once and in any order")
    func sr_f69bf59d_ak_w7vx_importOrderDoesNotMatter() throws {
        let history = sessions(oneRM: 100, slope: -0.1, days: 30)
        let inOrder = try makeStore()
        let first = lift("Bench Press", in: inOrder)
        log(history, of: first, in: inOrder)
        let expected = try #require(LoadCurves.learned(from: [first], calendar: calendar).lifts[first.id])

        // The same days, the older half arriving after the newer one (a later import).
        let imported = try makeStore()
        let second = lift("Bench Press", in: imported)
        let half = history.count / 2
        log(Array(history[half...]), of: second, in: imported)
        let before = try #require(LoadCurves.learned(from: [second], calendar: calendar).lifts[second.id])
        #expect(!before.isPersonal)
        log(Array(history[..<half]), of: second, in: imported)
        let after = try #require(LoadCurves.learned(from: [second], calendar: calendar).lifts[second.id])
        #expect(after == expected)
        #expect(after.isPersonal)
    }

    @Test("a training day reads the curves learned from the days before it")
    func sr_f69bf59d_ak_w7vx_learnsFromTheDaysBefore() throws {
        // Days 0, 3, …, 87; the 20th measured day is day 57.
        let store = try makeStore()
        let bench = lift("Bench Press", in: store)
        log(sessions(oneRM: 100, slope: -0.1, days: 30), of: bench, in: store)
        #expect(LoadCurves.learned(from: [bench], calendar: calendar).lifts[bench.id]?.measuredDays == 30)
        let onTwentieth = LoadCurves.learned(from: [bench], before: date(57), calendar: calendar)
        #expect(onTwentieth.lifts[bench.id]?.measuredDays == 19)
        #expect(onTwentieth.curve(for: bench) == .standard)
        let dayAfter = LoadCurves.learned(from: [bench], before: date(58), calendar: calendar)
        #expect(dayAfter.lifts[bench.id]?.measuredDays == 20)
        #expect(dayAfter.curve(for: bench).slope < 0)
        // The memo learns again for another day.
        let memo = LoadCurveMemo()
        #expect(memo.curves(for: store.profile, before: date(57)).curve(for: bench) == .standard)
        #expect(memo.curves(for: store.profile, before: date(58)).curve(for: bench).slope < 0)
    }

    @Test("two athletes never share a slope, and a variation reads its base lift's curve")
    func sr_f69bf59d_ak_vpcw_athletesAndVariations() throws {
        let container = try TestSchema.makeContainer()
        let steep = try makeStore(name: "Steep", into: container)
        let flat = try makeStore(name: "Flat", into: container)
        let steepLift = lift("Squat", in: steep)
        let flatLift = lift("Squat", in: flat)
        log(sessions(oneRM: 150, slope: -0.15, days: 30), of: steepLift, in: steep)
        log(sessions(oneRM: 150, slope: 0, days: 30), of: flatLift, in: flat)
        let variation = lift("Pin Squat", in: steep, kind: .variation)
        variation.oneRMBaseExerciseId = steepLift.id
        variation.oneRMFactor = 0.9

        let curves = LoadCurves.learned(from: [steepLift, flatLift, variation], calendar: calendar)
        #expect(curves.lifts.count == 2)
        #expect(curves.curve(for: steepLift).slope < -0.1)
        #expect(abs(curves.curve(for: flatLift).slope) < 0.005)
        #expect(curves.curve(for: variation) == curves.curve(for: steepLift))
        #expect(curves.learned(for: variation) == curves.lifts[steepLift.id])
        // The profile's own learning gives the same.
        #expect(LoadCurves.learned(for: steep.profile, calendar: calendar).lifts[steepLift.id]
            == curves.lifts[steepLift.id])
        // An accessory and nothing read the chart.
        let accessory = lift("Leg Press", in: steep, kind: .accessory)
        #expect(curves.curve(for: accessory) == .standard)
        #expect(curves.curve(for: nil) == .standard)
    }

    @Test("a screen learns once and again only when its token changes")
    func sr_f69bf59d_ak_w7vx_memo() throws {
        let store = try makeStore()
        let squat = lift("Squat", in: store)
        log(sessions(oneRM: 150, slope: -0.1, days: 25), of: squat, in: store)
        let memo = LoadCurveMemo()
        let first = memo.curves(for: store.profile, token: 1)
        #expect(first.curve(for: squat).slope < 0)
        // New sets alone don't reach the screen …
        log(sessions(oneRM: 150, slope: -0.1, days: 40).filter { $0.date > date(75) }, of: squat, in: store)
        #expect(memo.curves(for: store.profile, token: 1) == first)
        // … a new token does.
        #expect(memo.curves(for: store.profile, token: 2) != first)
    }

    // MARK: - Readers

    @Test("the weight suggestion and the running estimate read the curve")
    func sr_f69bf59d_ak_rg03_suggestionAndEstimate() throws {
        let curve = LoadCurve(slope: -0.1)
        // 100 × 0.811 × exp(−0.06) = 76.38 → 76.5.
        let range = try #require(WeightSuggestion.range(oneRM: 100, reps: 5, targetRPE: 8, curve: curve))
        #expect(range.mid == 76.5)
        #expect(WeightSuggestion.range(oneRM: 100, reps: 5, targetRPE: 8)?.mid == 81)

        let measurement = OneRepMaxEstimate.Measurement(date: date(0), weight: 80, reps: 5, rpe: 8, curve: curve)
        let state = try #require(OneRepMaxEstimate.states([measurement], calendar: calendar).first)
        #expect(abs(state.kilograms - 80 / curve.fraction(reps: 5, rpe: 8)) < 1e-9)
        // A history reads all its measurements with its own curve.
        let history = OneRepMaxEstimate.RecordHistory(
            measurements: [OneRepMaxEstimate.Measurement(date: date(0), weight: 80, reps: 5, rpe: 8)],
            curve: curve, calendar: calendar
        )
        #expect(history.measurements.allSatisfy { $0.curve == curve })
        #expect(history.states == [state])
        #expect(history.bar(tracked: 100, source: .entered, before: date(1), calendar: calendar).curve == curve)
    }

    @Test("the record test reads the set and the prescribed weight with the curve")
    func sr_f69bf59d_ak_rg03_recordTest() {
        let curve = LoadCurve(slope: -0.1)
        // 80 × 5 @ 8 implies 98.6 kg on the table, 104.7 kg under the curve, which prescribes 76.5.
        #expect(OneRepMax.newRecord(
            weight: 80, reps: 5, rpe: 8, current: 100, increment: 2.5, oneRMIncrement: 0.5
        ) == nil)
        #expect(OneRepMax.newRecord(
            weight: 80, reps: 5, rpe: 8, current: 100, increment: 2.5, oneRMIncrement: 0.5, curve: curve
        ) == 104.5)
        let bar = OneRepMaxEstimate.RecordBar(baseline: 100, ceiling: 103, curve: curve)
        #expect(OneRepMax.newRecord(
            weight: 80, reps: 5, rpe: 8, bar: bar, increment: 2.5, oneRMIncrement: 0.5
        ) == 104.5)
        #expect(OneRepMax.newRecord(
            weight: 80, reps: 5, rpe: 8, bar: OneRepMaxEstimate.RecordBar(baseline: 100, ceiling: 103),
            increment: 2.5, oneRMIncrement: 0.5
        ) == nil)
    }

    @Test("the session suggestion reads the curve of the exercise's lift")
    func sr_f69bf59d_ak_rg03_sessionSuggestion() throws {
        let store = try makeStore()
        let squat = lift("Squat", in: store)
        let variation = lift("Pin Squat", in: store, kind: .variation)
        variation.oneRMBaseExerciseId = squat.id
        variation.oneRMFactor = 0.9
        let snapshot = StrengthSnapshot()
        snapshot.oneRepMaxes = [squat.id: 100]
        snapshot.profile = store.profile
        store.context.insert(snapshot)
        let slot = PlannedExercise()
        slot.exercise = variation
        slot.plannedSets = 1
        store.context.insert(slot)
        let curves = LoadCurves(lifts: [squat.id: .init(slope: -0.1, deviation: 0.02, measuredDays: 30)])
        let plan = SetPlan(reps: 5, rpe: 8)
        let bent = SessionSuggestions.range(
            for: slot, plan: plan, allMetrics: [squat, variation], snapshot: snapshot, block: nil,
            increment: 0.5, curves: curves
        )
        let table = SessionSuggestions.range(
            for: slot, plan: plan, allMetrics: [squat, variation], snapshot: snapshot, block: nil, increment: 0.5
        )
        // 90 × 0.811 × exp(−0.06) = 68.74 → 68.5; on the table 72.99 → 73.
        #expect(bent?.mid == 68.5)
        #expect(table?.mid == 73)
    }

    // MARK: - Export

    @Test("the export writes each lift's curve and reads back the personal ones")
    func sr_f69bf59d_ak_rg03_exportRecords() throws {
        let personal = UUID()
        let young = UUID()
        let curves = LoadCurves(lifts: [
            personal: .init(
                slope: -0.09512, deviation: 0.02749, measuredDays: 116, fatigue: 0.02461, fatigueDeviation: 0.00382
            ),
            young: .init(slope: -0.031, deviation: 0.05, measuredDays: 4)
        ])
        let records = try #require(InterchangeExport.LoadCurveRecord.records(curves))
        #expect(records.map(\.exerciseId) == [personal, young].sorted { $0.uuidString < $1.uuidString })
        let first = try #require(records.first { $0.exerciseId == personal })
        #expect(first.slope == -0.095)
        #expect(first.deviation == 0.027)
        #expect(first.measuredDays == 116)
        #expect(first.personal)
        #expect(first.fatigue == 0.025)
        #expect(first.fatigueDeviation == 0.004)
        #expect(records.first { $0.exerciseId == young }?.personal == false)
        #expect(InterchangeExport.LoadCurveRecord.records(.standard) == nil)

        let read = InterchangeExport.LoadCurveRecord.curves(records)
        #expect(read.curve(forLift: personal) == LoadCurve(slope: -0.095, fatigue: 0.025))
        #expect(read.curve(forLift: young) == .standard)
        // A record of an export before #1091 carries no fatigue: the general one is read.
        var old = first
        old.fatigue = nil
        old.fatigueDeviation = nil
        #expect(InterchangeExport.LoadCurveRecord.curves([old]).curve(forLift: personal) == LoadCurve(slope: -0.095))
        // The app reads the slope the file carries, so the file's readers compute what it does.
        #expect(curves.curve(forLift: personal) == read.curve(forLift: personal))
    }

    @Test("the reading says whether the curve is personal and how far long sets differ from the chart")
    func sr_f69bf59d_ak_rg03_reading() {
        #expect(LoadCurve.Learned(slope: -0.1, deviation: 0.02, measuredDays: 12).reading == .general(measuredDays: 12))
        // exp(−0.1 × 0.9) − 1 = −8.6 % → 9 % harder.
        #expect(LoadCurve.Learned(slope: -0.1, deviation: 0.02, measuredDays: 30).reading == .harder(percent: 9))
        #expect(LoadCurve.Learned(slope: 0.05, deviation: 0.02, measuredDays: 30).reading == .easier(percent: 5))
        #expect(LoadCurve.Learned(slope: 0.004, deviation: 0.02, measuredDays: 30).reading == .matchesChart)
    }

    @Test("a learned slope takes force only within ±0.25, so a double never outweighs the 1RM")
    func sr_f69bf59d_ak_pbxf_slopeLimit() {
        let lift = UUID()
        let steep = LoadCurves(lifts: [lift: .init(slope: 0.6, deviation: 0.02, measuredDays: 40)])
        #expect(steep.curve(forLift: lift) == LoadCurve(slope: 0.25))
        let flat = LoadCurves(lifts: [lift: .init(slope: -0.4, deviation: 0.02, measuredDays: 40)])
        #expect(flat.curve(forLift: lift) == LoadCurve(slope: -0.25))
        let limit = LoadCurve(slope: LoadCurve.slopeLimit)
        #expect(limit.fraction(reps: 2, rpe: 10) < 1)
        // Still lighter with every further rep, up to where the chart itself stops (15 to failure).
        for reps in 1..<13 {
            #expect(limit.fraction(reps: reps + 1, rpe: 8) < limit.fraction(reps: reps, rpe: 8))
        }
    }

    // MARK: - Fatigue over the sets (#1091)

    /// `days` sessions three days apart: a top triple at RPE 8.5, then four sets of five at RPE 8,
    /// each at what a fresh `oneRM` gives after the sets before it with the true `fatigue`.
    private func straightSets(
        oneRM: Double, fatigue: Double, days: Int, ratedPerSet: Bool = true
    ) -> [OneRepMaxEstimate.Measurement] {
        let truth = LoadCurve(slope: 0, fatigue: fatigue)
        return (0..<days).flatMap { index in
            let sets = [(reps: 3, rpe: 8.5)] + Array(repeating: (reps: 5, rpe: 8.0), count: 4)
            return sets.enumerated().map { order, set in
                let weight = (oneRM * truth.fraction(reps: set.reps, rpe: set.rpe, priorSets: order) * 2).rounded() / 2
                return OneRepMaxEstimate.Measurement(
                    date: date(index * 3), weight: weight, reps: set.reps, rpe: set.rpe, group: order,
                    priorSets: order, ratedPerSet: ratedPerSet, sharedWith: sets.count
                )
            }
        }
    }

    @Test("the share of a later set falls by the fatigue for every set before it")
    func sr_f69bf59d_ak_fv2q_fatigueLowersTheShare() {
        let curve = LoadCurve(slope: -0.1, fatigue: 0.02)
        let fresh = curve.fraction(reps: 5, rpe: 8)
        #expect(abs(curve.fraction(reps: 5, rpe: 8, priorSets: 3) - fresh * exp(-0.06)) < 1e-12)
        #expect(LoadCurve.standard.fatigue == LoadCurve.generalFatigue)
        #expect(LoadCurve.standard.fraction(reps: 5, rpe: 8, priorSets: 0) == RPETable.fraction(reps: 5, rpe: 8))
        // The single at RPE 10 stays the 1RM as a fresh set, and a negative count reads as none.
        #expect(curve.fraction(reps: 1, rpe: 10) == 1)
        #expect(curve.fraction(reps: 5, rpe: 8, priorSets: -2) == fresh)
    }

    @Test("days rated set by set teach a known fatigue")
    func sr_f69bf59d_ak_fv2q_learnsAKnownFatigue() throws {
        for truth in [0.0, 0.03] {
            let lifts = [UUID(), UUID()]
            let learned = learn([
                lifts[0]: straightSets(oneRM: 140, fatigue: truth, days: 80),
                lifts[1]: straightSets(oneRM: 100, fatigue: truth, days: 80)
            ])
            for lift in lifts {
                let curve = try #require(learned[lift])
                #expect(abs(curve.fatigue - truth) < 0.005, "truth \(truth): \(curve.fatigue)")
                #expect(abs(curve.slope) < 0.05)
                #expect(curve.fatigueDeviation < LoadCurve.athleteFatigueDeviation)
                #expect(curve.curve.fatigue == LoadCurve.fatigueInForce(curve.fatigue))
            }
        }
    }

    @Test("rows of an old record or a scanned sheet teach no fatigue")
    func sr_f69bf59d_ak_gcq2_rowsTeachNoFatigue() throws {
        let lift = UUID()
        let learned = try #require(learn([lift: straightSets(oneRM: 140, fatigue: 0.04, days: 40, ratedPerSet: false)])[lift])
        #expect(abs(learned.fatigue - LoadCurve.generalFatigue) < 1e-12)
        #expect(learned.isPersonal)
        #expect(learned.curve.fatigue == LoadCurve.generalFatigue)
    }

    @Test("a learned fatigue takes force only within 0 to 6 % per set")
    func sr_f69bf59d_ak_gtby_fatigueLimit() {
        let lift = UUID()
        let steep = LoadCurves(lifts: [lift: .init(slope: 0, deviation: 0.02, measuredDays: 40, fatigue: 0.09)])
        #expect(steep.curve(forLift: lift).fatigue == 0.06)
        let negative = LoadCurves(lifts: [lift: .init(slope: 0, deviation: 0.02, measuredDays: 40, fatigue: -0.01)])
        let curve = negative.curve(forLift: lift)
        #expect(curve.fatigue == 0)
        // Never a later set heavier than a fresh one.
        #expect(curve.fraction(reps: 5, rpe: 8, priorSets: 4) == curve.fraction(reps: 5, rpe: 8))
        // Below 20 days the general fatigue holds, whatever was learned.
        let young = LoadCurves(lifts: [lift: .init(slope: 0, deviation: 0.02, measuredDays: 5, fatigue: 0.05)])
        #expect(young.curve(forLift: lift) == .standard)
    }
}
