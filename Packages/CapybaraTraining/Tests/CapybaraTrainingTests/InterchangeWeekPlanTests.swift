import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The week plan (issue #518): the day fingerprint, the strict validator and the all-or-nothing
/// apply against a real store. One open block, week W1 from Monday 2026-11-23 (+01:00) with
/// strength on Monday and Wednesday at 18:00 and a ride on Friday at 07:00.
@Suite("InterchangeWeekPlan")
@MainActor
struct InterchangeWeekPlanTests {

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 3_600) ?? .gmt
        return calendar
    }()

    /// Monday 2026-11-23 00:00 (+01:00) plus `day` days and `hour` hours.
    nonisolated static func date(_ day: Int, hour: Int = 0) -> Date {
        Date(timeIntervalSince1970: 1_795_388_400 + TimeInterval(day * 86_400 + hour * 3_600))
    }

    private struct Graph {
        let container: ModelContainer
        let profile: AthleteProfile
        let block: TrainingBlock
        let week: TrainingCycle
        let monday: TrainingDay
        let wednesday: TrainingDay
        let ride: TrainingDay
        var context: ModelContext { container.mainContext }

        /// `day` as a fresh context reads it after the importer saved in its own.
        func reloaded(_ day: TrainingDay) throws -> TrainingDay {
            let id = day.id
            return try #require(try ModelContext(container).fetch(FetchDescriptor<TrainingDay>()).first { $0.id == id })
        }

        func state() throws -> InterchangeWeekPlanState {
            InterchangeWeekPlanImporter.state(
                blocks: try context.fetch(FetchDescriptor<TrainingBlock>()), profileID: profile.id
            )
        }

        func validate(
            _ plan: InterchangeWeekPlan, now: Date = InterchangeWeekPlanTests.date(0)
        ) throws -> InterchangeWeekPlanValidation {
            InterchangeWeekPlanValidator.validate(
                plan, state: try state(), now: now, calendar: InterchangeWeekPlanTests.calendar
            )
        }

        func plan(_ days: [InterchangeWeekPlan.Day]) -> InterchangeWeekPlan {
            InterchangeWeekPlan(
                format: InterchangePlan.formatIdentifier, formatVersion: InterchangePlan.currentFormatVersion,
                kind: InterchangeWeekPlan.kind, createdAt: nil, createdBy: "Claude", basedOnExportAt: nil,
                blockId: block.id, weekId: week.id, note: "Office on Monday", days: days
            )
        }
    }

    private func makeDay(
        _ offset: Int, hour: Int, cycling: Bool = false, sortOrder: Int, cycle: TrainingCycle, context: ModelContext
    ) -> TrainingDay {
        let day = TrainingDay()
        day.date = Self.date(offset, hour: hour)
        day.sortOrder = sortOrder
        if cycling {
            day.sessionType = .cycling
            day.rideTemplateId = "threshold-3x8"
        }
        day.cycle = cycle
        context.insert(day)
        return day
    }

    private func makeGraph() throws -> Graph {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        profile.name = "Lifter"
        context.insert(profile)
        let block = TrainingBlock()
        block.name = "Hypertrophy"
        block.startDate = Self.date(0)
        block.profile = profile
        context.insert(block)
        let week = TrainingCycle()
        week.name = "W1"
        week.block = block
        context.insert(week)
        let monday = makeDay(0, hour: 18, sortOrder: 0, cycle: week, context: context)
        let wednesday = makeDay(2, hour: 18, sortOrder: 1, cycle: week, context: context)
        let ride = makeDay(4, hour: 7, cycling: true, sortOrder: 2, cycle: week, context: context)
        context.saveChanges()
        return Graph(
            container: container, profile: profile, block: block, week: week,
            monday: monday, wednesday: wednesday, ride: ride
        )
    }

    private func entry(_ day: TrainingDay, to offset: Int, note: String? = nil) -> InterchangeWeekPlan.Day {
        InterchangeWeekPlan.Day(
            dayId: day.id, checksum: InterchangeDayChecksum.checksum(of: day), date: Self.date(offset),
            note: note, exercises: nil, cycling: nil
        )
    }

    private func errorCodes(_ validation: InterchangeWeekPlanValidation) -> [InterchangePlanIssue.Code] {
        guard case .invalid(let errors, _) = validation else { return [] }
        return errors.map(\.code)
    }

    private func validated(_ validation: InterchangeWeekPlanValidation) throws -> InterchangeValidatedWeekPlan {
        guard case .valid(let plan) = validation else {
            Issue.record("Expected a valid week plan, got \(validation)")
            throw CancellationError()
        }
        return plan
    }

    // MARK: - Start times (issue #942)

    private func applyPlan(_ checked: InterchangeValidatedWeekPlan, graph: Graph) throws {
        _ = try InterchangeWeekPlanImporter.apply(
            checked, profileID: graph.profile.id, container: graph.container, now: Self.date(0), calendar: Self.calendar
        )
    }

    @Test("Issue #942: a week plan sets a start time, also on a day that keeps its date; the date stays")
    func sr_79b11e03_ak_yzxx_weekPlanSetsStartTime() throws {
        let graph = try makeGraph()
        var stays = entry(graph.monday, to: 0)
        stays.startTime = "07:15"
        var moves = entry(graph.wednesday, to: 3)
        moves.startTime = "18:30"
        let checked = try validated(try graph.validate(graph.plan([stays, moves])))
        #expect(checked.changes.map(\.newStartMinute) == [435, 1_110])
        #expect(checked.changes[0].changesStart)
        #expect(!checked.changes[0].movesDate)

        try applyPlan(checked, graph: graph)
        let monday = try graph.reloaded(graph.monday)
        #expect(monday.plannedStartMinute == 435)
        #expect(monday.date == Self.date(0, hour: 18))
        let wednesday = try graph.reloaded(graph.wednesday)
        #expect(wednesday.plannedStartMinute == 1_110)
        #expect(wednesday.date == Self.date(3, hour: 18))
        #expect(try graph.reloaded(graph.ride).plannedStartMinute == nil)
    }

    @Test("Issue #942: a week plan without a startTime keeps the day's start time, also when it moves")
    func sr_79b11e03_ak_c5g1_weekPlanKeepsStartTime() throws {
        let graph = try makeGraph()
        graph.monday.plannedStartMinute = 600
        graph.context.saveChanges()
        let checked = try validated(try graph.validate(graph.plan([entry(graph.monday, to: 1)])))
        #expect(!checked.changes[0].changesStart)

        try applyPlan(checked, graph: graph)
        let monday = try graph.reloaded(graph.monday)
        #expect(monday.date == Self.date(1, hour: 18))
        #expect(monday.plannedStartMinute == 600)
    }

    @Test("Issue #942: an empty startTime in a week plan removes the day's start time")
    func sr_79b11e03_ak_s3zp_weekPlanClearsStartTime() throws {
        let graph = try makeGraph()
        graph.monday.plannedStartMinute = 600
        graph.context.saveChanges()
        var cleared = entry(graph.monday, to: 0)
        cleared.startTime = ""
        let checked = try validated(try graph.validate(graph.plan([cleared])))
        #expect(checked.changes[0].changesStart)
        #expect(checked.changes[0].newStartMinute == nil)

        try applyPlan(checked, graph: graph)
        #expect(try graph.reloaded(graph.monday).plannedStartMinute == nil)
    }

    @Test("Issue #942: a startTime that is no time of day rejects the whole week plan")
    func sr_79b11e03_ak_drgz_weekPlanInvalidStartTime() throws {
        let graph = try makeGraph()
        for text in ["24:00", "7:30", "18:5", "evening"] {
            var bad = entry(graph.monday, to: 0)
            bad.startTime = text
            let validation = try graph.validate(graph.plan([bad, entry(graph.wednesday, to: 3)]))
            #expect(errorCodes(validation) == [.invalidStartTime], "\(text)")
            guard case .invalid(let errors, _) = validation else { continue }
            #expect(errors.first?.path.hasSuffix("startTime") == true)
        }
    }

    // MARK: - Fingerprint

    @Test("The fingerprint is stable, changes with the day, and the context file carries it")
    func sr_04d6a8bd_ak_p63m_checksum() throws {
        let graph = try makeGraph()
        let before = InterchangeDayChecksum.checksum(of: graph.monday)
        #expect(before.count == 16)
        #expect(InterchangeDayChecksum.checksum(of: graph.monday) == before)
        #expect(InterchangeDayChecksum.checksum(of: graph.wednesday) != before)

        graph.monday.note = "Short on time"
        let noted = InterchangeDayChecksum.checksum(of: graph.monday)
        #expect(noted != before)
        graph.monday.date = Self.date(1, hour: 18)
        #expect(InterchangeDayChecksum.checksum(of: graph.monday) != noted)

        let compact = InterchangeCompactExport.day(InterchangeExportBuilder.dayRecord(graph.monday))
        #expect(compact.checksum == InterchangeDayChecksum.checksum(of: graph.monday))
    }

    // MARK: - Valid plan and apply

    @Test("Issue #579: a coached athlete's week plan must carry their id")
    func sr_b2932a1c_ak_j54q_coachedAthleteID() throws {
        let graph = try makeGraph()
        graph.profile.isCoachedAthlete = true
        let state = InterchangeWeekPlanImporter.state(
            blocks: try graph.context.fetch(FetchDescriptor<TrainingBlock>()), profileID: graph.profile.id,
            athlete: InterchangeAthlete(graph.profile)
        )
        func codes(_ plan: InterchangeWeekPlan) -> [InterchangePlanIssue.Code] {
            errorCodes(InterchangeWeekPlanValidator.validate(
                plan, state: state, now: Self.date(0), calendar: Self.calendar
            ))
        }
        var plan = graph.plan([entry(graph.monday, to: 1)])
        #expect(codes(plan) == [.athleteMissing])
        plan.athleteId = UUID()
        #expect(codes(plan) == [.wrongAthlete])
        plan.athleteId = graph.profile.id
        #expect(codes(plan).isEmpty)
    }

    @Test("A plan based on an export older than the last logged set carries a warning")
    func sr_04d6a8bd_ak_hrkg_staleExportWarns() throws {
        let graph = try makeGraph()
        var plan = graph.plan([entry(graph.monday, to: 1)])
        plan.basedOnExportAt = Self.date(-2)
        var state = try graph.state()

        state.lastLoggedSetAt = Self.date(-1)
        let stale = try validated(InterchangeWeekPlanValidator.validate(
            plan, state: state, now: Self.date(0), calendar: Self.calendar
        ))
        #expect(stale.warnings.map(\.code) == [.staleExport])

        state.lastLoggedSetAt = Self.date(-3)
        let fresh = try validated(InterchangeWeekPlanValidator.validate(
            plan, state: state, now: Self.date(0), calendar: Self.calendar
        ))
        #expect(fresh.warnings.isEmpty)
    }

    @Test("A valid plan moves days within the week, keeps their time and sets notes")
    func sr_04d6a8bd_ak_m5dc_validPlanApplies() throws {
        let graph = try makeGraph()
        let plan = graph.plan([
            entry(graph.wednesday, to: 3, note: "  Home office  "),
            entry(graph.monday, to: 1),
        ])
        let checked = try validated(try graph.validate(plan))
        #expect(checked.blockName == "Hypertrophy")
        #expect(checked.weekName == "W1")
        #expect(checked.warnings.isEmpty)
        #expect(checked.changes.map(\.dayId) == [graph.monday.id, graph.wednesday.id])
        #expect(checked.changes[0].newDate == Self.date(1, hour: 18))
        #expect(checked.changes[0].newNote == nil)
        #expect(checked.changes[1].newNote == "Home office")

        let id = try InterchangeWeekPlanImporter.apply(
            checked, profileID: graph.profile.id, container: graph.container, now: Self.date(0), calendar: Self.calendar
        )
        #expect(id == graph.block.id)
        #expect(try graph.reloaded(graph.monday).date == Self.date(1, hour: 18))
        #expect(try graph.reloaded(graph.wednesday).date == Self.date(3, hour: 18))
        #expect(try graph.reloaded(graph.wednesday).note == "Home office")
        #expect(try graph.reloaded(graph.ride).date == Self.date(4, hour: 7))
        #expect(try graph.reloaded(graph.monday).note.isEmpty)
        // Issue #692: the days the main context held before the import show it too.
        #expect(graph.monday.date == Self.date(1, hour: 18))
        #expect(graph.wednesday.date == Self.date(3, hour: 18))
        #expect(graph.wednesday.note == "Home office")
    }

    @Test("A day that changes between the preview and Apply rejects the whole plan; nothing is written")
    func sr_04d6a8bd_ak_hrkg_applyRechecks() throws {
        let graph = try makeGraph()
        let plan = graph.plan([entry(graph.monday, to: 1), entry(graph.wednesday, to: 3)])
        let checked = try validated(try graph.validate(plan))

        graph.wednesday.note = "Edited on the phone"
        graph.context.saveChanges()
        #expect(throws: InterchangeWeekPlanImporter.ImportError.self) {
            try InterchangeWeekPlanImporter.apply(
                checked, profileID: graph.profile.id, container: graph.container,
                now: Self.date(0), calendar: Self.calendar
            )
        }
        #expect(try graph.reloaded(graph.monday).date == Self.date(0, hour: 18))
        #expect(try graph.reloaded(graph.wednesday).date == Self.date(2, hour: 18))
    }

    @Test("Two strength sessions on one day are a warning, not an error")
    func sr_04d6a8bd_ak_m5dc_sameDayStrength() throws {
        let graph = try makeGraph()
        let checked = try validated(try graph.validate(graph.plan([entry(graph.monday, to: 2)])))
        #expect(checked.warnings.map(\.code) == [.weekSameDayStrength])
    }

    // MARK: - Rejections

    @Test("Locked days reject the plan: trained, skipped, started or with a recorded set")
    func sr_04d6a8bd_ak_p63m_lockedDays() throws {
        let graph = try makeGraph()
        graph.monday.status = .completed
        #expect(errorCodes(try graph.validate(graph.plan([entry(graph.monday, to: 1)]))) == [.weekDayLocked])

        graph.monday.status = .skipped
        #expect(errorCodes(try graph.validate(graph.plan([entry(graph.monday, to: 1)]))) == [.weekDayLocked])

        graph.monday.status = .planned
        graph.monday.startedAt = Self.date(0, hour: 18)
        #expect(errorCodes(try graph.validate(graph.plan([entry(graph.monday, to: 1)]))) == [.weekDayLocked])

        let slot = PlannedExercise()
        graph.context.insert(slot)
        graph.wednesday.exercises.append(slot)
        let set = LoggedSet()
        set.weight = 80
        graph.context.insert(set)
        slot.loggedSets.append(set)
        #expect(errorCodes(try graph.validate(graph.plan([entry(graph.wednesday, to: 3)]))) == [.weekDayLocked])
    }

    @Test("Review L2: a reopened ride keeps its stored result, stays locked, and the export says so")
    func sr_04d6a8bd_ak_p63m_reopenedRideMoves() throws {
        let graph = try makeGraph()
        let start = Self.date(4, hour: 7)
        graph.ride.rideResult = RideResult(
            source: .trainer, startedAt: start, finishedAt: start.addingTimeInterval(600), durationSeconds: 600,
            avgPower: 170, avgHeartRate: 135, segments: [RideResult.Segment(index: 0, seconds: 600, skipped: false)]
        )
        graph.ride.status = .completed
        #expect(errorCodes(try graph.validate(graph.plan([entry(graph.ride, to: 5)]))) == [.weekDayLocked])

        #expect(InterchangeRidePlan.plan(of: graph.ride)?.resultKept == nil)

        // Reopened: planned again, the result stays for the next finish. The export leaves the
        // result out but flags it, so the MCP server locks the day as the app does.
        graph.ride.status = .planned
        let exported = InterchangeRidePlan.plan(of: graph.ride)
        #expect(exported?.result == nil)
        #expect(exported?.resultKept == true)
        #expect(errorCodes(try graph.validate(graph.plan([entry(graph.ride, to: 5)]))) == [.weekDayLocked])
    }

    @Test("A day changed since the export is rejected")
    func sr_04d6a8bd_ak_p63m_changedDay() throws {
        let graph = try makeGraph()
        let stale = entry(graph.monday, to: 1)
        graph.monday.note = "Changed"
        #expect(errorCodes(try graph.validate(graph.plan([stale]))) == [.weekDayChanged])
    }

    @Test("Dates outside the Monday-to-Sunday week or in the past are rejected")
    func sr_04d6a8bd_ak_zgmq_dateRules() throws {
        let graph = try makeGraph()
        #expect(errorCodes(try graph.validate(graph.plan([entry(graph.monday, to: 7)]))) == [.weekDateOutsideWeek])
        let past = try graph.validate(graph.plan([entry(graph.wednesday, to: 1)]), now: Self.date(2, hour: 9))
        #expect(errorCodes(past) == [.weekDateInPast])
        // Keeping a day where it is, with only a new note, is fine even when that day is today.
        let noteOnly = try graph.validate(graph.plan([entry(graph.wednesday, to: 2, note: "x")]), now: Self.date(2))
        #expect(errorCodes(noteOnly).isEmpty)
    }

    @Test("Unknown, duplicate and content-changing entries are rejected")
    func sr_04d6a8bd_ak_zgmq_structuralRules() throws {
        let graph = try makeGraph()
        let unknown = InterchangeWeekPlan.Day(
            dayId: UUID(), checksum: "0", date: Self.date(1), note: nil, exercises: nil, cycling: nil
        )
        var content = entry(graph.monday, to: 1)
        content.exercises = []
        let codes = errorCodes(try graph.validate(graph.plan([
            entry(graph.wednesday, to: 3), entry(graph.wednesday, to: 3), unknown, content,
        ])))
        #expect(codes == [.weekDuplicateDay, .weekUnknownDay, .weekContentNotSupported])
        #expect(errorCodes(try graph.validate(graph.plan([]))) == [.emptyWeek])

        var otherBlock = graph.plan([entry(graph.monday, to: 1)])
        otherBlock.blockId = UUID()
        #expect(errorCodes(try graph.validate(otherBlock)) == [.weekUnknownBlock])
        var otherWeek = graph.plan([entry(graph.monday, to: 1)])
        otherWeek.weekId = UUID()
        #expect(errorCodes(try graph.validate(otherWeek)) == [.weekUnknownWeek])
        var version = graph.plan([entry(graph.monday, to: 1)])
        version.formatVersion = 2
        #expect(errorCodes(try graph.validate(version)) == [.unsupportedVersion])
    }

    @Test("A closed block or another profile's block is not a target")
    func sr_04d6a8bd_ak_zgmq_closedOrForeignBlock() throws {
        let graph = try makeGraph()
        graph.block.isClosed = true
        #expect(errorCodes(try graph.validate(graph.plan([entry(graph.monday, to: 1)]))) == [.weekBlockClosed])

        graph.block.isClosed = nil
        let state = InterchangeWeekPlanImporter.state(
            blocks: try graph.context.fetch(FetchDescriptor<TrainingBlock>()), profileID: UUID()
        )
        let foreign = InterchangeWeekPlanValidator.validate(
            graph.plan([entry(graph.monday, to: 1)]), state: state, now: Self.date(0), calendar: Self.calendar
        )
        #expect(errorCodes(foreign) == [.weekUnknownBlock])
    }

    // MARK: - File

    @Test("A file with kind \"week\" is detected and decoded; anything else stays a block plan")
    func sr_04d6a8bd_ak_smyq_fileDecoding() throws {
        let graph = try makeGraph()
        let checksum = InterchangeDayChecksum.checksum(of: graph.monday)
        let json = """
            {
              "format": "capybara.plan",
              "formatVersion": 1,
              "kind": "week",
              "blockId": "\(graph.block.id.uuidString)",
              "weekId": "\(graph.week.id.uuidString)",
              "days": [
                { "dayId": "\(graph.monday.id.uuidString)", "checksum": "\(checksum)",
                  "date": "2026-11-24T00:00:00.000+01:00", "note": "Moved for the office day" }
              ]
            }
            """
        let data = Data(json.utf8)
        #expect(InterchangePlanKind.detect(data) == .week)
        #expect(InterchangePlanKind.detect(Data(#"{"format":"capybara.plan"}"#.utf8)) == .block)
        #expect(InterchangePlanKind.detect(Data("not json".utf8)) == .block)

        let result = InterchangeWeekPlanValidator.validate(
            data: data, state: try graph.state(), now: Self.date(0), calendar: Self.calendar
        )
        let checked = try validated(result)
        #expect(checked.changes.first?.newDate == Self.date(1, hour: 18))
        #expect(checked.changes.first?.newNote == "Moved for the office day")

        let broken = InterchangeWeekPlanValidator.validate(
            data: Data(#"{"format":"capybara.plan","kind":"week"}"#.utf8), state: try graph.state(),
            now: Self.date(0), calendar: Self.calendar
        )
        #expect(!errorCodes(broken).isEmpty)
    }
}

extension InterchangeWeekPlanTests {
    /// Final review: a week plan is held to the same entry limits as every other plan kind.
    @Test("A week plan past the entry limits is refused with one error")
    func sr_950c3fb8_ak_xt8x_weekPlanEntryLimits() throws {
        let graph = try makeGraph()
        let fits = try graph.validate(graph.plan([entry(graph.monday, to: 1)]))
        #expect(!errorCodes(fits).contains(.tooManyEntries))

        let tooMany = graph.plan(Array(repeating: entry(graph.monday, to: 1), count: InterchangePlanLimits.days + 1))
        let refused = try graph.validate(tooMany)
        #expect(errorCodes(refused) == [.tooManyEntries])
    }
}
