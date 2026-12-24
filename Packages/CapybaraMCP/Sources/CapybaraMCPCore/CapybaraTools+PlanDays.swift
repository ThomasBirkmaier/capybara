import CapybaraTraining
import Foundation

extension CapybaraTools {
    /// Testing round 2 of #1117: the open days of a block in the plan format.
    static let planDaysTool = Tool(
        name: "plan_days",
        description: """
            The open days of a block (planned, nothing recorded) exactly as capybara.plan writes them, \
            per week: dayId, checksum, date, startTime, note, and the exercises with exerciseId, note and \
            every set (reps, rpe, weight, durationSeconds, isAMRAP), or the ride (cycling). Call it before \
            a revision or a replacing block and edit the days instead of rebuilding them from \
            week_details. from/to narrow it to dates. Default: the running block.
            """,
        inputSchema: schema([
            "block": property("string", "Block name (or part of it) or id."),
            "from": property("string", "First day, yyyy-MM-dd."),
            "to": property("string", "Last day, yyyy-MM-dd.")
        ])
    )
}
