import CapybaraMCPCore
import CapybaraTraining
import Foundation
import SwiftData
import Testing

/// Code review L46: the MCP server counts the hard sets per muscle a second time, from the export.
/// This builds a week in the app's own models, exports it the way the app does, and checks that
/// `weekly_series`' muscle table counts what the app's statistics (`TonnageDistribution`) count,
/// done and planned, including the cases where the two could drift: a set without a logged RPE,
/// an extra set beyond the plan on a slot whose per-set plan covers only its first row, a skipped
/// set, and an easy set.
@Suite("The MCP muscle table counts as the app does")
struct MuscleWeekParityTests {

    private struct Week {
        let container: ModelContainer
        let profile: AthleteProfile
        let exercises: [Exercise]
        let block: TrainingBlock
    }

    private static let calendar = ExchangeFixture.calendar

    private static func date(_ text: String) -> Date {
        ExchangeDates.parse(text) ?? Date()
    }

    private static func exercise(
        _ name: String, kind: ExerciseKind, shares: [MuscleGroup: Double], catalogKey: String?,
        profile: AthleteProfile, context: ModelContext
    ) -> Exercise {
        let exercise = Exercise()
        exercise.name = name
        exercise.kind = kind
        exercise.muscleShares = shares
        exercise.catalogKey = catalogKey
        exercise.profile = profile
        context.insert(exercise)
        return exercise
    }

    private static func slot(
        _ exercise: Exercise, sets: Int, rpe: Double, sortOrder: Int, day: TrainingDay, context: ModelContext
    ) -> PlannedExercise {
        let slot = PlannedExercise()
        slot.exercise = exercise
        slot.plannedSets = sets
        slot.plannedReps = 5
        slot.targetRPE = rpe
        slot.sortOrder = sortOrder
        slot.day = day
        context.insert(slot)
        return slot
    }

    private static func log(
        _ slot: PlannedExercise, index: Int, weight: Double, rpe: Double?, context: ModelContext
    ) {
        let set = LoggedSet()
        set.setIndex = index
        set.reps = 5
        set.weight = weight
        set.rpe = rpe
        set.completedAt = weight > 0 ? date("2026-11-03T18:00:00.000+01:00") : nil
        set.exercise = slot
        context.insert(set)
    }

    private static func makeWeek() throws -> Week {
        let config = ModelConfiguration(schema: PersistenceController.schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: PersistenceController.schema, configurations: [config])
        let context = container.mainContext
        let profile = AthleteProfile()
        profile.name = "Alex"
        context.insert(profile)
        let squat = exercise(
            "Squat", kind: .mainLift, shares: [.quads: 0.6, .glutes: 0.4],
            catalogKey: "capy.exercise.squat", profile: profile, context: context
        )
        let pulldown = exercise(
            "Lat Pulldown", kind: .accessory, shares: [.latsUpperBack: 0.7, .biceps: 0.3],
            catalogKey: nil, profile: profile, context: context
        )

        let block = TrainingBlock()
        block.name = "Autumn strength"
        block.startDate = date("2026-11-02T12:00:00.000+01:00")
        block.profile = profile
        context.insert(block)
        let cycle = TrainingCycle()
        cycle.name = "W1"
        cycle.isRoot = true
        cycle.block = block
        context.insert(cycle)
        let day = TrainingDay()
        day.date = date("2026-11-03T12:00:00.000+01:00")
        day.status = .completed
        day.cycle = cycle
        context.insert(day)

        // Squat: a top set at RPE 8 planned per set, two more rows on the base plan at RPE 6.
        let squatSlot = slot(squat, sets: 3, rpe: 6, sortOrder: 0, day: day, context: context)
        squatSlot.setPlanOverrides = [SetPlan(reps: 3, rpe: 8)]
        log(squatSlot, index: 0, weight: 150, rpe: nil, context: context)   // planned 8: hard
        log(squatSlot, index: 1, weight: 130, rpe: 7.5, context: context)   // logged: hard
        log(squatSlot, index: 2, weight: 130, rpe: nil, context: context)   // planned 6: easy
        log(squatSlot, index: 3, weight: 130, rpe: nil, context: context)   // extra, base 6: easy
        // Pulldown: two sets at RPE 7, the first done at 9, the second skipped.
        let pulldownSlot = slot(pulldown, sets: 2, rpe: 7, sortOrder: 1, day: day, context: context)
        log(pulldownSlot, index: 0, weight: 60, rpe: 9, context: context)
        log(pulldownSlot, index: 1, weight: 0, rpe: nil, context: context)
        try context.save()
        return Week(container: container, profile: profile, exercises: [squat, pulldown], block: block)
    }

    /// The app's hard sets per muscle for the week, without the muscles at zero.
    private static func appCredits(_ week: Week, values: TonnageDistribution.Values) -> [String: Double] {
        let result = TonnageDistribution.distribution(
            days: week.block.allDays, allMetrics: week.exercises, snapshots: [],
            values: values, measure: .hardSets
        )
        var credits: [String: Double] = [:]
        for group in result.groups where group.tonnage > 0 {
            guard let muscle = group.group else { continue }
            credits[muscle.rawValue] = group.tonnage
        }
        return credits
    }

    /// The MCP server's muscle table for the same week, read from the app's export.
    private static func mcpWeek(_ week: Week) throws -> [String: JSONValue] {
        let export = InterchangeExportBuilder.build(
            profile: week.profile, exercises: week.exercises, snapshots: [], blocks: [week.block],
            metadata: .init(
                exportedAt: date("2026-11-05T12:00:00.000+01:00"), appVersion: "1.0 (1)", unitPreference: .kg
            )
        )
        let context = InterchangeCompactExport.context(
            from: export, generation: 1, historyGeneration: nil, historyCurrent: true
        )
        let queries = ExchangeQueries(
            data: ExchangeData(context: context, history: nil), calendar: calendar,
            now: date("2026-11-05T12:00:00.000+01:00")
        )
        let range = date("2026-10-01T00:00:00.000+01:00")...date("2026-12-31T00:00:00.000+01:00")
        let result = queries.weeklySeries(exercise: nil, in: range, includeRides: false)
        let weeks = ExchangeQueriesTests.objects(.object([
            "columns": result["muscleColumns"] ?? .null, "rows": result["muscles"] ?? .null
        ]))
        #expect(weeks.count == 1)
        return try #require(weeks.first)
    }

    private static func credits(_ value: JSONValue?) -> [String: Double] {
        guard case .object(let members)? = value else { return [:] }
        return members.compactMapValues(\.doubleValue)
    }

    // MARK: SR-faaef1 Show Claude the hard sets per muscle and the systemic load per week

    @Test("The muscle table's hard sets equal the app's statistics, done and planned")
    func sr_9e316efaaef1_ak_jvw3_sameAsApp() throws {
        let week = try Self.makeWeek()
        let row = try Self.mcpWeek(week)

        let appDone = Self.appCredits(week, values: .actual)
        // Squat sets 1 and 2 (quads and glutes direct by the catalog, no other shares) and the
        // pulldown's first set (lats 1, biceps 0.5).
        #expect(appDone == ["quads": 2, "glutes": 2, "lats_upper_back": 1, "biceps": 0.5])
        #expect(Self.credits(row["hardSets"]) == appDone)

        let appPlanned = Self.appCredits(week, values: .planned)
        #expect(appPlanned["quads"] == 1)
        #expect(appPlanned["lats_upper_back"] == 2)
        #expect(Self.credits(row["plannedHardSets"]) == appPlanned)
        _ = week.container
    }

    @Test("An extra set without RPE on a plan that covers every set counts with its last row, in both")
    func sr_9e316efaaef1_ak_jvw3_extraSetAfterFullPlan() throws {
        let week = try Self.makeWeek()
        let context = week.container.mainContext
        // Issue #919: the pulldown planned per set, hard then easy, while its base row stays at
        // RPE 7 (hard); an extra set without a logged RPE follows the last row: easy.
        let pulldownSlot = try #require(week.block.allDays.first?.sortedExercises.last)
        pulldownSlot.setPlanOverrides = [SetPlan(reps: 10, rpe: 8), SetPlan(reps: 10, rpe: 6)]
        Self.log(pulldownSlot, index: 2, weight: 60, rpe: nil, context: context)
        try context.save()
        let row = try Self.mcpWeek(week)

        let appDone = Self.appCredits(week, values: .actual)
        #expect(appDone == ["quads": 2, "glutes": 2, "lats_upper_back": 1, "biceps": 0.5])
        #expect(Self.credits(row["hardSets"]) == appDone)
    }

    // MARK: SR-ae538b Work out a block's systemic load per week and exercise

    @Test("The muscle table's systemic load equals the app's block load, done and planned")
    @MainActor
    func sr_bd13f2ae538b_ak_j9vm_systemicLoadSameAsApp() throws {
        let week = try Self.makeWeek()
        let row = try Self.mcpWeek(week)
        let summary = try #require(BlockSystemicLoad.summary(
            of: week.block, blocks: [week.block], allMetrics: week.exercises, snapshots: []
        ))
        let appWeek = try #require(summary.weeks.first)
        // Squat (main lift default 0.9): set 1 at its planned 8 (0.63), set 2 at 7.5 (0.54); the
        // pulldown (accessory default 0.2) at 9 (0.17).
        #expect(abs(appWeek.done - 1.34) < 1e-9)
        let mcpDone = try #require(row["systemicLoad"]?.doubleValue)
        let mcpPlanned = try #require(row["plannedSystemicLoad"]?.doubleValue)
        #expect(abs(mcpDone - (appWeek.done * 100).rounded() / 100) < 1e-9)
        #expect(abs(mcpPlanned - (appWeek.planned * 100).rounded() / 100) < 1e-9)
        _ = week.container
    }
}
