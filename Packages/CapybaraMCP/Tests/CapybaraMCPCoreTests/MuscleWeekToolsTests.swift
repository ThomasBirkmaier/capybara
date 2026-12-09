import CapybaraMCPCore
import CapybaraTraining
import Foundation
import Testing

/// Issue #862: `weekly_series` lists per week the hard sets per muscle (set credit) and the
/// systemic load, done and planned; `list_exercises` shows each exercise's systemic load.
@Suite("Hard sets per muscle and systemic load for Claude")
struct MuscleWeekToolsTests {

    private typealias Cell = InterchangeCompactExport.Cell

    private func context() throws -> InterchangeCompactExport.Context {
        try ExchangeFolder(url: try ExchangeFixture.makeFolder()).loadContext()
    }

    private func queries(_ context: InterchangeCompactExport.Context) -> ExchangeQueries {
        ExchangeQueries(
            data: ExchangeData(context: context, history: nil),
            calendar: ExchangeFixture.calendar, now: ExchangeFixture.now
        )
    }

    private static let range: ClosedRange<Date> = {
        let from = ExchangeDates.parseDay("2026-10-01", calendar: ExchangeFixture.calendar) ?? Date()
        let to = ExchangeDates.parseDay("2026-12-31", calendar: ExchangeFixture.calendar) ?? Date()
        return from...to
    }()

    /// The muscle rows of a `weekly_series` answer as objects by column name.
    private static func weeks(_ result: JSONValue) -> [[String: JSONValue]] {
        ExchangeQueriesTests.objects(.object([
            "columns": result["muscleColumns"] ?? .null, "rows": result["muscles"] ?? .null
        ]))
    }

    private static func credits(_ value: JSONValue?) -> [String: Double] {
        guard case .object(let members)? = value else { return [:] }
        return members.compactMapValues(\.doubleValue)
    }

    // MARK: SR-faaef1 Show Claude the hard sets per muscle and the systemic load per week

    @Test("A week lists hard sets per muscle and the systemic load, done and planned")
    func sr_9e316efaaef1_ak_nb3z_weekTable() throws {
        let result = queries(try context()).weeklySeries(exercise: nil, in: Self.range, includeRides: true)
        let weeks = Self.weeks(result)
        #expect(weeks.map { $0["week"]?.stringValue } == ["W1", "W2"])
        let first = try #require(weeks.first)
        #expect(first["weekStart"]?.stringValue == "2026-11-02")
        #expect(first["block"]?.stringValue == "Autumn strength")
        // Squat (catalog: quads and glutes direct) 2 hard sets, Lat Pulldown 1 (the second skipped).
        #expect(Self.credits(first["hardSets"]) == [
            "quads": 2, "glutes": 2, "lower_back_erectors": 1, "core": 1, "lats_upper_back": 1, "biceps": 0.5
        ])
        #expect(Self.credits(first["plannedHardSets"]) == [
            "quads": 2, "glutes": 2, "lower_back_erectors": 1, "core": 1, "lats_upper_back": 2, "biceps": 1
        ])
        // 1.0 × (0.6 + 0.85) + 0.45 × 0.7 = 1.765; planned + one more pulldown set = 2.08.
        #expect(abs((first["systemicLoad"]?.doubleValue ?? 0) - 1.765) <= 0.006)
        #expect(abs((first["plannedSystemicLoad"]?.doubleValue ?? 0) - 2.08) < 1e-9)
        // Week 2 is only planned: two squat sets at RPE 7.
        let second = try #require(weeks.last)
        #expect(Self.credits(second["hardSets"]).isEmpty)
        #expect(Self.credits(second["plannedHardSets"])["quads"] == 2)
        #expect(abs((second["plannedSystemicLoad"]?.doubleValue ?? 0) - 1.0) < 1e-9)
    }

    @Test("A set without RPE counts with its plan; skipped, easy and unfinished sets don't; a swap counts as itself")
    func sr_9e316efaaef1_ak_rm1j_countingRules() throws {
        var context = try context()
        let pausedSquat = try #require(UUID(uuidString: ExchangeFixture.pausedSquatID))
        var day = try #require(context.blocks.first?.cycles.first?.days.first)
        var slots = try #require(day.exercises)
        // Squat: the first set logged without RPE (planned 7.5), the second at RPE 6 (planned 9),
        // an extra third set without RPE (counts with the last planned set, 9, as the app does).
        slots[0].log = [
            [.int(0), .int(5), .int(140), .null, .null, .int(412), .int(0)],
            [.int(1), .int(7), .int(140), .int(6), .null, .int(670), .int(0)],
            [.int(2), .int(5), .int(140), .null, .null, .int(900), .int(0)]
        ]
        // The pulldown slot was done as Paused Squat: one set at RPE 8, the other skipped.
        slots[1].loggedExerciseId = pausedSquat
        day.exercises = slots
        context.blocks[0].cycles[0].days[0] = day

        let weeks = Self.weeks(queries(context).weeklySeries(exercise: nil, in: Self.range, includeRides: true))
        let first = try #require(weeks.first)
        // Squat sets 1 and 3: quads 2, glutes 2, lower back 1, core 1. Paused Squat (own shares, no
        // catalog key): quads 50 % direct, glutes 30 % and lower back 20 % half.
        #expect(Self.credits(first["hardSets"]) == [
            "quads": 3, "glutes": 2.5, "lower_back_erectors": 1.5, "core": 1
        ])
        // 1.0 × 0.6 (RPE 7.5) + 1.0 × 0.85 (RPE 9) + 1.0 × 0.7 (RPE 8).
        #expect(abs((first["systemicLoad"]?.doubleValue ?? 0) - 2.15) < 1e-9)
        // The swapped slot's plan counts for Paused Squat too, as in the app's statistics.
        let planned = Self.credits(first["plannedHardSets"])
        #expect(planned["lats_upper_back"] == nil)
        #expect(planned["quads"] == 4)

        // A day that isn't completed (still running, or skipped) adds no done sets.
        context.blocks[0].cycles[0].days[0].status = .skipped
        let skipped = Self.weeks(queries(context).weeklySeries(exercise: nil, in: Self.range, includeRides: true))
        let skippedDone = Self.credits(skipped.first?["hardSets"])
        #expect(skippedDone.isEmpty)
        #expect(Self.credits(skipped.first?["plannedHardSets"])["quads"] == 4)
    }

    @Test("The exercise table shows the systemic load; an older export gets a note; the table can be left out")
    func sr_9e316efaaef1_ak_qzq8_tableAndOlderExports() throws {
        let rows = ExchangeQueriesTests.objects(queries(try context()).exercises(matching: nil, all: true)["exercises"])
        let loads = Dictionary(uniqueKeysWithValues: rows.compactMap { row -> (String, Double?)? in
            guard let name = row["name"]?.stringValue else { return nil }
            return (name, row["systemicLoad"]?.doubleValue)
        })
        #expect(loads == ["Squat": 1, "Paused Squat": 1, "Lat Pulldown": 0.45])

        var older = try context()
        older.columns.exercises.removeAll { $0 == "systemicLoad" }
        let result = queries(older).weeklySeries(exercise: nil, in: Self.range, includeRides: true)
        #expect(result["muscleNote"]?.stringValue?.contains("Export now") == true)
        #expect(Self.credits(Self.weeks(result).first?["hardSets"])["quads"] == 2)
        #expect(Self.weeks(result).first?["systemicLoad"]?.doubleValue == 0)

        let current = queries(try context()).weeklySeries(exercise: nil, in: Self.range, includeRides: true)
        #expect(current["muscleNote"] == nil)
        let without = queries(try context())
            .weeklySeries(exercise: nil, in: Self.range, includeRides: true, includeMuscles: false)
        #expect(without["muscles"] == nil)
        #expect(without["muscleColumns"] == nil)
    }

    @Test("A block plan's summary counts its weeks with the plan's new exercise and adjustment")
    func sr_9e316efaaef1_ak_ncdp_planWeeks() throws {
        guard case .object(var plan) = ExchangeFixture.validBlockPlan,
              case .array(var weeks)? = plan["weeks"], case .object(var week) = weeks[0],
              case .array(var days)? = week["days"], case .object(var day) = days[0],
              case .array(var slots)? = day["exercises"]
        else {
            Issue.record("unexpected fixture")
            return
        }
        // Squat 5 @ 8 and 5 @ 7.5 from the fixture; the paused squat (inheriting the squat's load)
        // one hard set; a new cable row 2 hard sets and one easy one.
        slots.append(["exerciseId": .string(ExchangeFixture.pausedSquatID), "sets": [["reps": 3, "rpe": .number(8)]]])
        slots.append([
            "newExerciseKey": "row",
            "sets": [
                ["reps": 10, "rpe": .number(8), "weight": .number(50)],
                ["reps": 10, "rpe": .number(8), "weight": .number(50)],
                ["reps": 10, "rpe": .number(6), "weight": .number(50)]
            ]
        ])
        day["exercises"] = .array(slots)
        days[0] = .object(day)
        week["days"] = .array(days)
        weeks[0] = .object(week)
        plan["weeks"] = .array(weeks)
        plan["newExercises"] = [[
            "key": "row", "name": "Seated Cable Row", "kind": "accessory",
            "muscleShares": ["lats_upper_back": .number(0.7), "biceps": .number(0.3)], "systemicLoad": .number(0.3)
        ]]
        plan["exerciseAdjustments"] = [[
            "exerciseId": .string(ExchangeFixture.squatID), "systemicLoad": .number(0.9),
            "muscleShares": ["quads": .number(0.5), "glutes": .number(0.5)], "reason": "Recovers faster than rated"
        ]]
        let result = try ExchangeFixture.tools(folder: try ExchangeFixture.makeFolder())
            .call("validate_plan", arguments: ["plan": .object(plan)])
        #expect(result["valid"]?.boolValue == true)

        guard case .array(let planWeeks)? = result["summary"]?["muscleWeeks"] else {
            Issue.record("no muscle weeks")
            return
        }
        #expect(planWeeks.count == 1)
        #expect(planWeeks.first?["week"]?.stringValue == "W1")
        // The squat counts with its new shares (lower back and core gone); the paused squat's
        // quads are direct (largest share), glutes and lower back half; the row's lats are direct
        // and its biceps half; the easy set counts nothing.
        #expect(Self.credits(planWeeks.first?["hardSets"]) == [
            "quads": 3, "glutes": 2.5, "lower_back_erectors": 0.5, "lats_upper_back": 2, "biceps": 1
        ])
        // 0.9 × (0.7 + 0.6) + 0.9 × 0.7 (the paused squat follows the adjusted squat)
        // + 0.3 × 0.7 × 2 = 2.22.
        #expect(abs((planWeeks.first?["systemicLoad"]?.doubleValue ?? 0) - 2.22) <= 0.006)
        #expect(result["summary"]?["muscleNote"] == nil)

        // The adjustment is listed old → new, without a factor.
        guard case .array(let changes)? = result["summary"]?["factorChanges"], let change = changes.first else {
            Issue.record("no factor changes")
            return
        }
        #expect(change["from"] == nil)
        #expect(change["systemicLoad"]?["from"]?.doubleValue == 1)
        #expect(change["systemicLoad"]?["to"]?.doubleValue == 0.9)
        #expect(change["muscleShares"]?["to"]?["quads"]?.doubleValue == 0.5)
        #expect(change["muscleShares"]?["from"]?["core"]?.doubleValue == 0.15)
    }
}
