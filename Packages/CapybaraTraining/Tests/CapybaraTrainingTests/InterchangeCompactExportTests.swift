import Testing
import Foundation
@testable import CapybaraTraining

/// Format v2 of the Claude exchange (issue #507): the compact context and history files derived
/// from the full snapshot. The input is the documented v1 example, varied per test.
@Suite("InterchangeCompactExport")
struct InterchangeCompactExportTests {

    private typealias Compact = InterchangeCompactExport
    private typealias Cell = InterchangeCompactExport.Cell

    private func snapshot() throws -> InterchangeExport {
        try InterchangeExportEncoder.decode(Data(InterchangeExportFixture.documentationExample.utf8))
    }

    private func cyclingDay() throws -> InterchangeExport.Day {
        try InterchangeExportEncoder.makeDecoder().decode(
            InterchangeExport.Day.self, from: Data(InterchangeExportFixture.cyclingDayExample.utf8)
        )
    }

    /// A copy of `block` with a new id, status and start date.
    private func variant(
        of block: InterchangeExport.Block, id: Int, status: InterchangeExport.BlockStatus, startDate: Date
    ) throws -> InterchangeExport.Block {
        var copy = block
        copy.id = try #require(UUID(uuidString: String(format: "B10C0001-0000-4000-8000-%012d", id)))
        copy.status = status
        copy.startDate = startDate
        return copy
    }

    // MARK: - Context

    @Test("The context carries the header, the 1RMs, the library index and the categories")
    func sr_c88d9f6b_ak_k1zn_contextHeaderAndLibrary() throws {
        let export = try snapshot()
        let context = Compact.context(from: export, generation: 7, historyGeneration: 6, historyCurrent: false)
        #expect(context.format == "capybara.export")
        #expect(context.formatVersion == 2)
        #expect(context.file == "context")
        #expect(context.generation == 7)
        #expect(context.historyGeneration == 6)
        #expect(!context.historyCurrent)
        #expect(context.exportedAt == export.exportedAt)
        #expect(context.profile == export.profile)
        #expect(context.exercises.count == export.exercises.count)
        #expect(context.exercises.allSatisfy { $0.count == context.columns.exercises.count })
        #expect(context.categories == ["Back", "Core", "Main Lifts"])

        // Only the newest value per exercise: 182.5 (projected) supersedes 175 (entered).
        let squat = try #require(context.oneRepMaxes.first)
        #expect(context.oneRepMaxes.count == 1)
        #expect(squat[0] == .string("C0FFEE00-0000-4000-8000-000000000001"))
        #expect(squat[1] == .double(182.5))
        #expect(squat[2] == .string("projected"))
        let since = try #require(export.oneRepMaxHistory.last?.effectiveDate)
        #expect(squat[3] == .string(InterchangeExportEncoder.formatDate(since)))
    }

    @Test("The context keeps active and planning blocks plus only the latest closed one")
    func sr_c88d9f6b_ak_k1zn_contextBlockSelection() throws {
        var export = try snapshot()
        let active = try #require(export.blocks.first)
        let day: TimeInterval = 86_400
        let older = try variant(of: active, id: 2, status: .closed, startDate: active.startDate - 90 * day)
        let newer = try variant(of: active, id: 3, status: .closed, startDate: active.startDate - 45 * day)
        let planning = try variant(of: active, id: 4, status: .planning, startDate: active.startDate + 60 * day)
        export.blocks = [older, newer, active, planning]

        let context = Compact.context(from: export, generation: 1, historyGeneration: nil, historyCurrent: false)
        #expect(context.blocks.map(\.id) == [newer.id, active.id, planning.id])

        let history = Compact.history(from: export, generation: 1)
        #expect(history.blocks.map(\.id) == [older.id, newer.id, active.id, planning.id])
    }

    @Test("Only the free-rides container is marked as such (#524)")
    func sr_c88d9f6b_ak_k1zn_freeRidesContainer() throws {
        var export = try snapshot()
        let active = try #require(export.blocks.first)
        var container = try variant(of: active, id: 5, status: .active, startDate: active.startDate + 86_400)
        container.holdsFreeRides = true
        export.blocks = [active, container]

        let history = Compact.history(from: export, generation: 1)
        #expect(history.blocks.map(\.holdsFreeRides) == [nil, true])
    }

    @Test("The free-rides container never stands in for the latest closed block")
    func sr_c88d9f6b_ak_wbkn_containerIsNoClosedBlock() throws {
        var export = try snapshot()
        let active = try #require(export.blocks.first)
        let day: TimeInterval = 86_400
        let finished = try variant(of: active, id: 6, status: .closed, startDate: active.startDate - 60 * day)
        // Closed too, and it starts on its first free ride, after the finished block.
        var container = try variant(of: active, id: 7, status: .closed, startDate: active.startDate - 5 * day)
        container.holdsFreeRides = true
        export.blocks = [finished, container]

        let context = Compact.context(from: export, generation: 1, historyGeneration: nil, historyCurrent: false)
        #expect(context.blocks.map(\.id) == [finished.id])
    }

    // MARK: - Rows

    @Test("Sets become rows; log times are seconds since the start; empty notes drop out")
    func sr_c88d9f6b_ak_ymrs_setRows() throws {
        let history = Compact.history(from: try snapshot(), generation: 1)
        let block = try #require(history.blocks.first)
        #expect(block.archived == nil)
        #expect(block.plannedOneRepMaxes == ["C0FFEE00-0000-4000-8000-000000000001": 175])
        let days = try #require(block.cycles.first?.days)
        let trained = days[0]
        #expect(trained.type == "strength")
        #expect(trained.note == "Knee slightly irritated")
        #expect(trained.tonnageKg == 1_680)
        #expect(trained.logTimeBase == nil)

        let squat = try #require(trained.exercises?.first)
        #expect(squat.exerciseId?.uuidString == "C0FFEE00-0000-4000-8000-000000000001")
        #expect(squat.name == nil)
        #expect(squat.note == nil)
        #expect(squat.plan == [
            [.int(5), .double(7.5), .null, .null, .int(0)],
            [.int(5), .int(9), .null, .null, .int(1)]
        ])
        // Started 18:02:10, sets at 18:09:02 and 18:13:20.
        #expect(squat.log == [
            [.int(0), .int(5), .int(140), .double(7.5), .null, .int(412), .int(0)],
            [.int(1), .int(7), .int(140), .int(9), .null, .int(670), .int(0)]
        ])
        #expect(trained.exercises?[1].note == "Lat pulldown taken")
        #expect(trained.exercises?[2].status == .skipped)

        // The planned day without exercises keeps only what it has.
        #expect(days[1].startedAt == nil)
        #expect(days[1].note == nil)
        #expect(days[1].tonnageKg == nil)
        #expect(days[1].exercises == nil)
    }

    @Test("A day without a start time gets a log time base from its first set")
    func sr_c88d9f6b_ak_ymrs_logTimeBaseWithoutStart() throws {
        var export = try snapshot()
        export.blocks[0].cycles[0].days[0].startedAt = nil
        let day = try #require(Compact.history(from: export, generation: 1).blocks.first?.cycles.first?.days.first)
        let firstSet = try #require(export.blocks[0].cycles[0].days[0].exercises[0].loggedSets[0].completedAt)
        #expect(day.startedAt == nil)
        #expect(day.logTimeBase == firstSet)
        #expect(day.exercises?.first?.log?.first?[5] == .int(0))
    }

    @Test("A ride keeps plan and result but drops the raw streams")
    func sr_c88d9f6b_ak_ymrs_rideWithoutSamples() throws {
        var export = try snapshot()
        let ride = try cyclingDay()
        #expect(ride.cycling?.result?.samples != nil)
        export.blocks[0].cycles[0].days.append(ride)
        let days = try #require(Compact.history(from: export, generation: 1).blocks.first?.cycles.first?.days)
        let compact = try #require(days.last)
        #expect(compact.type == "cycling")
        #expect(compact.exercises == nil)
        let result = try #require(compact.cycling?.result)
        #expect(result.samples == nil)
        #expect(result.avgPower == ride.cycling?.result?.avgPower)
        #expect(result.segments == ride.cycling?.result?.segments)
        #expect(compact.cycling?.segments == ride.cycling?.segments)
    }

    @Test("Muscle shares are kept per exercise id; exercises without shares are left out")
    func sr_c88d9f6b_ak_ymrs_muscleShares() throws {
        let export = try snapshot()
        let context = Compact.context(from: export, generation: 1, historyGeneration: nil, historyCurrent: false)
        let squatShares = context.muscleShares["C0FFEE00-0000-4000-8000-000000000001"]
        #expect(squatShares == ["glutes": 0.3, "lower_back_erectors": 0.2, "quads": 0.5])
        let withShares = export.exercises.filter { !$0.muscleShares.isEmpty }.count
        #expect(context.muscleShares.count == withShares)
        #expect(Compact.history(from: export, generation: 1).muscleShares == context.muscleShares)
    }

    // MARK: - History writes

    @Test("The history is kept only when the folder holds exactly the last written one")
    func sr_c88d9f6b_ak_vzsk_historyAction() {
        let written = Compact.WrittenHistory(hash: "abc", generation: 4, bytes: 1_000)
        func action(
            _ mode: Compact.ExportMode, _ hash: String, onDisk: Int?, last: Compact.WrittenHistory? = nil
        ) -> Compact.HistoryAction {
            Compact.historyAction(mode: mode, contentHash: hash, lastWritten: last ?? written, bytesOnDisk: onDisk)
        }
        // Unchanged and intact: kept, unless "Export now" asks for a full rewrite.
        #expect(action(.contextOnly, "abc", onDisk: 1_000) == .keep)
        #expect(action(.flush, "abc", onDisk: 1_000) == .keep)
        #expect(action(.full, "abc", onDisk: 1_000) == .write)
        // Changed: written on flush, postponed after a save.
        #expect(action(.contextOnly, "new", onDisk: 1_000) == .postpone)
        #expect(action(.flush, "new", onDisk: 1_000) == .write)
        // Missing or replaced copy in the folder: treated as changed.
        #expect(action(.flush, "abc", onDisk: nil) == .write)
        #expect(action(.flush, "abc", onDisk: 999) == .write)
        // Nothing written yet.
        let none = Compact.historyAction(mode: .contextOnly, contentHash: "abc", lastWritten: nil, bytesOnDisk: nil)
        #expect(none == .postpone)
    }

    // MARK: - Cells

    @Test("Numbers: whole values as integers, others rounded to three decimals, non-finite as null")
    func sr_c88d9f6b_ak_ymrs_cellNumbers() {
        #expect(Cell.number(100) == .int(100))
        #expect(Cell.number(82.5) == .double(82.5))
        #expect(Cell.number(1.23456) == .double(1.235))
        #expect(Cell.number(.nan) == .null)
        #expect(Cell.number(.infinity) == .null)
        #expect(Cell.number(nil) == .null)
        #expect(Cell.flag(true) == .int(1))
    }

    // MARK: - Encoding

    @Test("Both files round-trip, are written without line breaks and are much smaller than v1")
    func sr_c88d9f6b_ak_vzsk_encoding() throws {
        let export = try snapshot()
        let context = Compact.context(from: export, generation: 3, historyGeneration: 3, historyCurrent: true)
        let history = Compact.history(from: export, generation: 3)
        let contextData = try InterchangeExportEncoder.encodeCompact(context)
        let historyData = try InterchangeExportEncoder.encodeCompact(history)
        #expect(try InterchangeExportEncoder.decodeCompact(Compact.Context.self, from: contextData) == context)
        #expect(try InterchangeExportEncoder.decodeCompact(Compact.History.self, from: historyData) == history)
        #expect(!contextData.contains(UInt8(ascii: "\n")))
        let v1 = try InterchangeExportEncoder.encode(export)
        #expect(historyData.count * 2 < v1.count)
    }

    @Test("The neutralized history ignores the run header but not the data")
    func sr_c88d9f6b_ak_vzsk_neutralizedHistory() throws {
        var export = try snapshot()
        let first = Compact.history(from: export, generation: 1)
        export.exportedAt = export.exportedAt.addingTimeInterval(3_600)
        export.appVersion = "9.9 (99)"
        let second = Compact.history(from: export, generation: 2)
        #expect(first != second)
        #expect(first.neutralized() == second.neutralized())

        export.blocks[0].cycles[0].days[0].note = "anders"
        let changed = Compact.history(from: export, generation: 3)
        #expect(changed.neutralized() != first.neutralized())
    }

    @Test("Unchanged data encodes to identical bytes")
    func sr_c88d9f6b_ak_vzsk_deterministic() throws {
        let export = try snapshot()
        let first = try InterchangeExportEncoder.encodeCompact(
            Compact.history(from: export, generation: 1).neutralized()
        )
        let second = try InterchangeExportEncoder.encodeCompact(
            Compact.history(from: export, generation: 5).neutralized()
        )
        #expect(first == second)
    }
}
