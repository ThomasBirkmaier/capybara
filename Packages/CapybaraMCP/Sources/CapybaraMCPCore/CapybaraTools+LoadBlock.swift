import CapybaraTraining
import Foundation

/// Issue #1140: `load_block`, a stored block as a draft to change with `patch_plan`.
extension CapybaraTools {

    static let loadBlockTool = Tool(
        name: "load_block",
        description: """
            Loads a block as a draft to change in small steps instead of rebuilding it. A block that hasn't \
            begun becomes a block plan that replaces it, with its frozen 1RMs as start 1RMs; a running block \
            a revision of every open day (with dayId and checksum). Change it with patch_plan (date + \
            path), look at it with show_draft, check it with validate_plan by draft; a revision checks and \
            saves only the days that differ. Default: the running block, else the next that hasn't begun.
            """,
        inputSchema: schema(["block": property("string", "Block name (or part of it) or id.")])
    )

    static let loadBlockNext = """
        Change it with patch_plan (date + path), look at it with show_draft, then check it with validate_plan \
        by draft. A revision saves only the days that differ.
        """

    func loadBlock(
        _ arguments: JSONValue, athletes: ExchangeAthletes, athlete: String?
    ) throws(ExchangeError) -> JSONValue {
        let target = try athletes.resolve(athlete)
        let data = try target.load()
        let queries = ExchangeQueries(data: data, calendar: calendar, now: now())
        let loaded = try queries.loadBlock(queries.loadBlockTarget(arguments["block"]?.stringValue))
        let id = drafts.store(loaded.plan.encoded(), baseline: loaded.baseline)
        let days = DraftDays(loaded.plan, exportDays: DraftDays.exportDays(data, calendar: calendar))
        var members = draftOverview(loaded.plan, baseline: loaded.baseline, days: days, data: data)
        members["kind"] = .string(loaded.kind)
        members["draft"] = .string(id)
        members["block"] = .object([
            "name": .string(loaded.block.name),
            "blockId": .string(loaded.block.id.uuidString),
            "status": .string(loaded.block.status.rawValue)
        ])
        members["blockId"] = nil
        members["notes"] = loaded.notes.isEmpty ? .null : .array(loaded.notes.map(JSONValue.string))
        members["next"] = .string(Self.loadBlockNext)
        return .compact(members)
    }
}
