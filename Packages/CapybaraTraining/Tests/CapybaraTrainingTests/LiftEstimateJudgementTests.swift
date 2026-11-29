import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #745: the lift light, the block review's lift change and the focus "best" read the
/// running 1RM estimate, because a single day's form (4–5 %) is larger than their thresholds.
/// Each test plays an athlete whose true strength is known through the code the app runs.
@Suite("Lift judgement from the running estimate")
@MainActor
struct LiftEstimateJudgementTests {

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

    private func makeLift(_ store: Store, _ name: String) -> Exercise {
        let lift = Exercise()
        lift.name = name
        lift.kind = .mainLift
        lift.target = .reps
        lift.load = .loaded
        lift.profile = store.profile
        store.context.insert(lift)
        return lift
    }

    /// The top set every session: three reps at RPE 8.
    private static let reps = 3
    private static let rpe = 8.0

    /// A block with one cycle (week) per entry of `sessions`, each one completed day on `day`
    /// with one top set of 3 @ RPE 8 per lift whose implied 1RM is the given value.
    @discardableResult
    private func makeBlock(
        _ store: Store, name: String = "Block", sessions: [(day: Int, sets: [(lift: Exercise, implied: Double)])]
    ) -> TrainingBlock {
        let block = TrainingBlock(); block.profile = store.profile; block.name = name
        store.context.insert(block)
        let fraction = LoadCurve.standard.fraction(reps: Self.reps, rpe: Self.rpe)
        for (index, session) in sessions.enumerated() {
            let cycle = TrainingCycle(); cycle.block = block; cycle.isRoot = index == 0
            cycle.name = "W\(index + 1)"
            cycle.sortOrder = index
            store.context.insert(cycle)
            let day = TrainingDay(); day.date = date(session.day); day.cycle = cycle; day.status = .completed
            store.context.insert(day)
            for (order, entry) in session.sets.enumerated() {
                let slot = PlannedExercise()
                slot.exercise = entry.lift
                slot.sortOrder = order
                slot.plannedSets = 1
                slot.plannedReps = Self.reps
                slot.targetRPE = Self.rpe
                slot.day = day
                store.context.insert(slot)
                let set = LoggedSet()
                set.setIndex = 0
                set.reps = Self.reps
                set.weight = entry.implied * fraction
                set.rpe = Self.rpe
                set.completedAt = date(session.day).addingTimeInterval(Double(order) * 180)
                set.exercise = slot
                store.context.insert(set)
            }
        }
        return block
    }

    // MARK: - Lift light

    @Test("constant strength with ±4 % day form keeps the light still; +1 % a week turns it rising")
    func sr_cb9bc84b_ak_z2wt_lightIgnoresDayForm() throws {
        let store = try makeStore()
        let weeks = 30
        let seeds: [UInt64] = [1, 2, 3, 4, 5]
        // Per seed one athlete (lift) at a constant 100 kg and one with the same day form on top of
        // a real gain of 1 % a week.
        let steady = seeds.map { makeLift(store, "Steady \($0)") }
        let gaining = seeds.map { makeLift(store, "Gaining \($0)") }
        // The day-to-day form from the shared SplitMix64 generator, the same on every run.
        var forms = seeds.map { SimulationRandom(seed: $0) }
        var sessions: [(day: Int, sets: [(lift: Exercise, implied: Double)])] = []
        for week in 0..<weeks {
            var sets: [(lift: Exercise, implied: Double)] = []
            for index in seeds.indices {
                let form = 1 + 0.04 * (2 * forms[index].unit() - 1)
                sets.append((lift: steady[index], implied: 100 * form))
                sets.append((lift: gaining[index], implied: 100 * pow(1.01, Double(week)) * form))
            }
            sessions.append((day: week * 7, sets: sets))
        }
        let block = makeBlock(store, sessions: sessions)
        let lifts = steady + gaining

        var verdicts: [UUID: [ProgressTrend.Direction]] = [:]
        for week in 0..<weeks {
            let trends = ProgressTrend.liftTrends(
                lifts: lifts, blocks: [block], allMetrics: lifts, snapshots: [], now: date(week * 7),
                calendar: calendar
            )
            #expect(trends.count == lifts.count)
            for trend in trends {
                verdicts[trend.id, default: []].append(trend.trend.direction)
            }
        }

        // The day form alone (a spread of about 2.3 %) moves the estimate by under 1 % per session,
        // so a change of 2 % and the estimate's own deviation (about 2.2 %) is rare: at most 3 of
        // 30 evaluations (10 %) per athlete may show a direction at all.
        for lift in steady {
            let shown = verdicts[lift.id] ?? []
            #expect(shown.count == weeks)
            let moved = shown.filter { $0 == .rising || $0 == .falling }.count
            #expect(moved <= 3, "\(lift.name): \(moved) of \(weeks) evaluations rising or falling")
        }
        // A real 1 % a week is 6 % in the window: rising from seven weeks of gain on, every time (six
        // before issue #750). Until then the reference is still among the lift's first, unsmoothed
        // readings, and the change must also clear what they are less certain than the estimate now;
        // the light turns rising for good after five to seven weeks (before: two to five).
        for lift in gaining {
            let shown = verdicts[lift.id] ?? []
            #expect(shown.count == weeks)
            #expect(shown.dropFirst(7).allSatisfy { $0 == .rising }, "\(lift.name): \(shown)")
        }
    }

    @Test("a lift not trained for more than six weeks has no verdict")
    func sr_cb9bc84b_ak_z2wt_untrainedLiftIsTooFew() throws {
        let store = try makeStore()
        let squat = makeLift(store, "Squat")
        let block = makeBlock(store, sessions: (0..<6).map { week in
            (day: week * 7, sets: [(lift: squat, implied: 100 + 2 * Double(week))])
        })
        func light(_ day: Int) throws -> ProgressTrend.Trend {
            try #require(ProgressTrend.liftTrends(
                lifts: [squat], blocks: [block], allMetrics: [squat], snapshots: [], now: date(day),
                calendar: calendar
            ).first).trend
        }
        #expect(try light(35).direction == .rising)
        let later = try light(35 + 43)
        #expect(later.direction == .tooFew)
        #expect(later.sampleCount == 0)
        let last = try #require(OneRepMaxEstimate.states(for: squat, calendar: calendar).last)
        #expect(later.latest == .init(date: last.date, value: last.kilograms))
    }

    // MARK: - Block review and focus best

    /// Six weeks at a true 100 kg, then a block of six more in which one day reads 8 % high:
    /// for the squat its first day, for the bench its last.
    private func outlierBlocks(_ store: Store) -> (squat: Exercise, bench: Exercise, block: TrainingBlock) {
        let squat = makeLift(store, "Squat")
        let bench = makeLift(store, "Bench Press")
        makeBlock(store, name: "Before", sessions: (0..<6).map { week in
            (day: week * 7, sets: [(lift: squat, implied: 100), (lift: bench, implied: 100)])
        })
        let block = makeBlock(store, name: "Block", sessions: (6..<12).map { week in
            (day: week * 7, sets: [
                (lift: squat, implied: week == 6 ? 108 : 100), (lift: bench, implied: week == 11 ? 108 : 100)
            ])
        })
        return (squat, bench, block)
    }

    @Test("one outlier day at the start or end of a block doesn't make the block's lift change")
    func sr_cb9bc84b_ak_z2wt_blockChangeIgnoresAnOutlierDay() throws {
        let store = try makeStore()
        let (squat, bench, block) = outlierBlocks(store)
        let blocks = try store.context.fetch(FetchDescriptor<TrainingBlock>())
        let review = BlockReview.review(
            of: block, blocks: blocks, allMetrics: [squat, bench], snapshots: [], profile: nil, calendar: calendar
        )
        #expect(review.lifts.map(\.name) == ["Bench Press", "Squat"])
        for lift in review.lifts {
            // The days' own values would read −7.4 % (squat) and +8 % (bench).
            let change = try #require(lift.relativeChange)
            #expect(abs(change) <= 0.03, "\(lift.name): \(change)")
            #expect(lift.start?.date == calendar.startOfDay(for: date(42)))
            #expect(lift.end?.date == calendar.startOfDay(for: date(77)))
            let startBand = try #require(lift.startBand)
            let endBand = try #require(lift.endBand)
            #expect(startBand > 0 && endBand > 0)
        }
    }

    @Test("one outlier day doesn't become the focus best at its full value")
    func sr_cb9bc84b_ak_z2wt_focusBestIgnoresAnOutlierDay() throws {
        let store = try makeStore()
        let (squat, bench, _) = outlierBlocks(store)
        let blocks = try store.context.fetch(FetchDescriptor<TrainingBlock>())
        let now = date(80)
        let samples = ProgressTrend.liftSamples(
            lifts: [squat, bench], blocks: blocks, allMetrics: [squat, bench], snapshots: [], calendar: calendar
        )
        // The highest day value is the outlier itself.
        #expect(abs((samples[squat.id]?.map(\.value).max() ?? 0) - 108) < 0.001)
        let estimates = FocusStanding.liftEstimates([squat, bench], now: now, calendar: calendar)
        let focus = AthleteFocus(lifts: [
            .init(exerciseId: squat.id, stance: .build), .init(exerciseId: bench.id, stance: .maintain)
        ])
        let standing = FocusStanding.standing(
            focus: focus, appliedAt: now, liftSamples: samples, liftEstimates: estimates, rides: [], weeks: [],
            now: now, calendar: calendar
        )
        for lift in [squat, bench] {
            let item = try #require(standing.items.first { $0.subject == .lift(lift.id) })
            let best = try #require(item.best)
            // The estimate moves by its gain only: well under half of the 8 % outlier.
            #expect(best.value > 100 && best.value < 104, "\(lift.name): \(best.value)")
            // It is the estimate's highest state, dated to that day.
            let states = OneRepMaxEstimate.states(for: lift, calendar: calendar)
            let highest = try #require(states.max { $0.kilograms < $1.kilograms })
            #expect(best == .init(value: highest.kilograms, date: highest.date))
            #expect(item.recent?.value ?? 0 > best.value)
        }
    }
}
