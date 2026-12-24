import CapybaraTraining
import Foundation

/// Issue #1074: the block tools (`list_blocks`, `block_review`, `compare_blocks`); #1072 `session_review`.
extension CapybaraTools {

    /// `list_blocks`, `block_review`, `compare_blocks` and `session_review`.
    func blockTool(
        _ name: String, arguments: JSONValue, in target: ExchangeFolder
    ) throws(ExchangeError) -> JSONValue {
        let queries = ExchangeQueries(data: try target.load(), calendar: calendar, now: now())
        if name == "list_blocks" { return queries.blocks() }
        if name == "session_review" {
            return try queries.sessionReview(day: arguments["day"]?.stringValue, notebook: notebook(in: target))
        }
        if name == "plan_days" {
            func day(_ key: String) throws(ExchangeError) -> Date? {
                guard let text = arguments[key]?.stringValue, !text.isEmpty else { return nil }
                guard let date = ExchangeDates.parseDay(text, calendar: calendar) else {
                    throw ExchangeError("\"\(key)\" must be a date, yyyy-MM-dd.")
                }
                return date
            }
            return try queries.planDays(
                queries.resolveBlock(arguments["block"]?.stringValue), from: day("from"), to: day("to")
            )
        }
        if name == "compare_blocks" {
            let from = arguments["from"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
            guard let from else { return queries.compareBlocks() }
            guard let day = ExchangeDates.parseDay(from, calendar: calendar) else {
                throw ExchangeError("\"from\" must be a date, yyyy-MM-dd.")
            }
            return queries.compareBlocks(from: day)
        }
        return try queries.reviewBlock(arguments["block"]?.stringValue)
    }
}
