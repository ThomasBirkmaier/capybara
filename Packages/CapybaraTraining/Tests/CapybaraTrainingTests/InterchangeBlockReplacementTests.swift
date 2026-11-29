import Testing
import Foundation
@testable import CapybaraTraining

/// Issue #720: which block a block plan replaces — the one `replacesBlockId` names while it hasn't
/// begun, else a matching unstarted block the preview offers to update — and what changes, old → new.
@Suite("Block replacement")
struct InterchangeBlockReplacementTests {
    private typealias Fixture = InterchangePlanValidatorTests
    private typealias Existing = InterchangePlanLibrary.ExistingBlock

    private static func day(_ offset: Int, from date: Date) -> Date {
        Fixture.calendar.date(byAdding: .day, value: offset, to: date) ?? date
    }

    private static func firstDay() throws -> Date {
        let plan = try Fixture.fixture()
        return Fixture.calendar.startOfDay(for: try #require(plan.weeks.first?.days.first?.date))
    }

    /// The fixture's library with these blocks (and their strength spans, as the app builds both).
    private static func library(_ blocks: [Existing]) -> InterchangePlanLibrary {
        var library = Fixture.library
        library.existingBlocks = blocks
        library.blockSpans = blocks.map {
            InterchangePlanLibrary.BlockSpan(name: $0.name, firstDay: $0.firstDay, lastDay: $0.lastDay, id: $0.id)
        }
        return library
    }

    private static func block(
        _ name: String, from first: Int, to last: Int, _ replaceability: InterchangePlanLibrary.Replaceability = .replaceable
    ) throws -> Existing {
        let start = try firstDay()
        return Existing(
            id: UUID(), name: name, firstDay: day(first, from: start), lastDay: day(last, from: start),
            replaceability: replaceability
        )
    }

    // MARK: - replacesBlockId

    @Test("A plan naming an unstarted block replaces it, without warning about a second block")
    func sr_600da564_ak_wm3g_explicitReplacement() throws {
        let old = try Self.block("Winter strength (old)", from: 0, to: 17)
        var plan = try Fixture.fixture()
        plan.replacesBlockId = old.id
        let validation = Fixture.validate(plan, library: Self.library([old]))
        let validated = try #require(validation.validatedPlan)
        #expect(validated.replacement?.blockId == old.id)
        #expect(validated.replacement?.isExplicit == true)
        #expect(!validation.warnings.map(\.code).contains(.blockOverlaps))

        // Without the field the overlap still warns, and the block is offered to update.
        plan.replacesBlockId = nil
        let implicit = Fixture.validate(plan, library: Self.library([old]))
        #expect(implicit.warnings.map(\.code).contains(.blockOverlaps))
        #expect(implicit.validatedPlan?.replacement?.blockId == old.id)
        #expect(implicit.validatedPlan?.replacement?.isExplicit == false)
    }

    @Test("Naming an unknown, a started or a closed block rejects the plan")
    func sr_600da564_ak_wm3g_explicitReplacementRefused() throws {
        var plan = try Fixture.fixture()
        plan.replacesBlockId = UUID()
        #expect(Fixture.validate(plan, library: Self.library([])).errors.map(\.code) == [.replaceUnknownBlock])

        let started = try Self.block("Started", from: -7, to: 10, .started)
        plan.replacesBlockId = started.id
        #expect(Fixture.validate(plan, library: Self.library([started])).errors.map(\.code) == [.replaceBlockStarted])

        let closed = try Self.block("Closed", from: -40, to: -10, .closed)
        plan.replacesBlockId = closed.id
        #expect(Fixture.validate(plan, library: Self.library([closed])).errors.map(\.code) == [.replaceBlockClosed])
    }

    // MARK: - Matching without replacesBlockId

    @Test("Same name and first day wins over another overlapping block")
    func sr_600da564_ak_qtx7_sameNameWins() throws {
        let other = try Self.block("Autumn", from: -14, to: 3)
        let same = try Self.block(" winter strength ", from: 0, to: 17)
        let plan = try Fixture.fixture()
        let validation = Fixture.validate(plan, library: Self.library([other, same]))
        #expect(validation.validatedPlan?.replacement?.blockId == same.id)
        #expect(!validation.warnings.map(\.code).contains(.replaceAmbiguous))
    }

    @Test("One overlapping unstarted block is offered; several only warn; a started one never")
    func sr_600da564_ak_qtx7_overlapCandidates() throws {
        let plan = try Fixture.fixture()
        let first = try Self.block("Autumn", from: -14, to: 3)
        #expect(Fixture.validate(plan, library: Self.library([first])).validatedPlan?.replacement?.blockId == first.id)

        let second = try Self.block("Winter light", from: 10, to: 30)
        let both = Fixture.validate(plan, library: Self.library([first, second]))
        #expect(both.validatedPlan?.replacement == nil)
        #expect(both.warnings.map(\.code).contains(.replaceAmbiguous))

        let started = try Self.block("Winter strength", from: 0, to: 17, .started)
        let none = Fixture.validate(plan, library: Self.library([started]))
        #expect(none.validatedPlan?.replacement == nil)
        #expect(none.warnings.map(\.code).contains(.blockAlreadyImported))

        let before = try Self.block("Autumn", from: -28, to: -1)
        #expect(Fixture.validate(plan, library: Self.library([before])).validatedPlan?.replacement == nil)
    }

    // MARK: - Differences

    private static func set(_ reps: Int, _ rpe: Double) -> SetPlan {
        SetPlan(reps: reps, rpe: rpe, weight: nil, durationSeconds: nil, isAMRAP: false)
    }

    private static func exercise(_ name: String, _ sets: [SetPlan], note: String = "") -> InterchangePlanSummary.ExerciseLine {
        InterchangePlanSummary.ExerciseLine(
            name: name, isNew: false, target: .reps, load: .loaded, plansAgainstOneRepMax: true,
            setGroups: InterchangePlanSummary.grouped(sets), setCount: sets.count, note: note
        )
    }

    private static func strength(
        _ date: Date, _ exercises: [InterchangePlanSummary.ExerciseLine], note: String = ""
    ) -> InterchangePlanSummary.DayLine {
        InterchangePlanSummary.DayLine(date: date, note: note, exercises: exercises, ride: nil)
    }

    @Test("The diff lists changed, added and removed exercises and days per week, and changed 1RMs")
    func sr_600da564_ak_gmd3_diff() throws {
        let start = try Self.firstDay()
        let squatID = UUID()
        let squat = Self.exercise("Squat", [Self.set(5, 7), Self.set(5, 7)])
        let bench = Self.exercise("Bench", [Self.set(8, 8)])
        let old = InterchangePlanLibrary.BlockContent(
            weeks: [
                .init(name: "W1", days: [
                    Self.strength(start, [squat, bench], note: "Goal\n\nWarm up"),
                    Self.strength(Self.day(3, from: start), [bench])
                ]),
                .init(name: "W2", days: [Self.strength(Self.day(7, from: start), [squat])])
            ],
            oneRepMaxes: [squatID: 180]
        )
        let new: [InterchangePlanSummary.WeekLine] = [
            .init(name: "W1", days: [
                // The block note goes in front of the first day's note, as the import writes it.
                Self.strength(start, [Self.exercise("Squat", [Self.set(5, 7.5), Self.set(5, 7)]), bench], note: "Warm up"),
                Self.strength(Self.day(4, from: start), [bench])
            ])
        ]
        let diff = InterchangeBlockDiff(
            old: old, new: new, blockNote: "Goal",
            oneRepMaxes: [squatID: 182.5], newLiftOneRepMaxes: [(name: "Paused Squat", valueKg: 150)],
            names: [squatID: "Squat"], calendar: Fixture.calendar
        )
        #expect(diff.hasChanges)
        #expect(diff.oneRepMaxChanges == [
            .init(name: "Squat", oldKg: 180, newKg: 182.5), .init(name: "Paused Squat", oldKg: nil, newKg: 150)
        ])
        #expect(diff.weeks.map(\.change) == [.changed, .removed])

        let week = diff.weeks[0]
        #expect(week.days.map(\.change) == [.changed, .removed, .added])
        let first = week.days[0]
        #expect(!first.noteChanged)
        #expect(first.exercises.map(\.name) == ["Squat"])
        #expect(first.exercises.first?.change == .changed)
        #expect(week.days[2].date == Self.day(4, from: start))
    }

    @Test("A plan like the block shows no differences")
    func sr_600da564_ak_gmd3_unchanged() throws {
        let start = try Self.firstDay()
        let squat = Self.exercise("Squat", [Self.set(5, 7)])
        let weeks: [InterchangePlanSummary.WeekLine] = [.init(name: "W1", days: [Self.strength(start, [squat])])]
        let diff = InterchangeBlockDiff(
            old: InterchangePlanLibrary.BlockContent(weeks: weeks, oneRepMaxes: [:]), new: weeks, blockNote: "", oneRepMaxes: [:],
            calendar: Fixture.calendar
        )
        #expect(!diff.hasChanges)
        #expect(diff.weeks.map(\.change) == [.unchanged])
    }
}
