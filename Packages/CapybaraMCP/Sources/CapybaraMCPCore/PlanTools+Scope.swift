import CapybaraTraining
import Foundation

/// Issue #1140: `patch_plan`'s summary cut to the days the patch touched, so a small fix doesn't
/// send the whole block's summary back. Generic, so a new summary field needs nothing here: a table
/// with a `date`, `legsDate` or `rideDate` column keeps the rows of a touched day, one with a
/// `weekStart` column the touched weeks; a list of objects with a day in `date`, `from` or `to` keeps
/// the touched entries; `muscleWeeks` keeps the touched weeks by name. Everything else stays whole,
/// `factorChanges` too (its `from` and `to` are 1RM factors, and it belongs to no day).
extension PlanTools {

    static let summaryScopeHint = """
        Summary cut to the days this patch touched; fullSummary true or validate_plan with the draft for all.
        """

    private static let dateColumns = ["date", "legsDate", "rideDate"]
    private static let dateMembers = ["date", "from", "to"]
    /// Members that belong to no day and always stay whole.
    private static let wholeMembers: Set<String> = ["factorChanges"]

    struct SummaryScope {
        var dates: Set<String>
        var weekStarts: Set<String>
        var weekNames: Set<String>

        /// The scope of `dates` (`yyyy-MM-dd`), with the Mondays of their weeks.
        init(dates: Set<String>, weekNames: Set<String>, calendar: Calendar) {
            self.dates = dates
            self.weekNames = weekNames
            let weeks = calendar.mondayFirst
            weekStarts = Set(dates.compactMap { text -> String? in
                guard let day = ExchangeDates.parseDay(text, calendar: weeks),
                      let start = weeks.dateInterval(of: .weekOfYear, for: day)?.start else { return nil }
                return ExchangeDates.day(start, calendar: weeks)
            })
        }

        func contains(_ value: JSONValue?) -> Bool {
            guard let text = value?.stringValue else { return false }
            return dates.contains(String(text.prefix(10)))
        }
    }

    static func scoped(_ value: JSONValue, to scope: SummaryScope) -> JSONValue {
        switch value {
        case .object(let members):
            if case .array(let columns)? = members["columns"], case .array(let rows)? = members["rows"] {
                var table = members
                table["rows"] = .array(scopedRows(rows, columns: columns.compactMap(\.stringValue), scope: scope))
                return .object(table)
            }
            var result: [String: JSONValue] = [:]
            for (key, member) in members {
                if wholeMembers.contains(key) {
                    result[key] = member
                } else if key == "muscleWeeks", case .array(let weeks) = member {
                    result[key] = .array(weeks.filter { week in
                        week["week"]?.stringValue.map { scope.weekNames.contains($0) } ?? true
                    })
                } else {
                    result[key] = scoped(member, to: scope)
                }
            }
            return .object(result)
        case .array(let items):
            let dated = !items.isEmpty && items.allSatisfy { item in dateMembers.contains { isDay(item[$0]) } }
            let kept = dated ? items.filter { item in dateMembers.contains { scope.contains(item[$0]) } } : items
            return .array(kept.map { scoped($0, to: scope) })
        default:
            return value
        }
    }

    /// A `yyyy-MM-dd` day (or a timestamp starting with one), not a number such as a factor.
    private static func isDay(_ value: JSONValue?) -> Bool {
        guard let text = value?.stringValue, text.count >= 10 else { return false }
        return ExchangeDates.parseDay(String(text.prefix(10))) != nil
    }

    private static func scopedRows(_ rows: [JSONValue], columns: [String], scope: SummaryScope) -> [JSONValue] {
        let dated = columns.indices.filter { dateColumns.contains(columns[$0]) }
        if !dated.isEmpty {
            return rows.filter { row in
                guard case .array(let cells) = row else { return true }
                return dated.contains { cells.indices.contains($0) && scope.contains(cells[$0]) }
            }
        }
        guard let week = columns.firstIndex(of: "weekStart") else { return rows }
        return rows.filter { row in
            guard case .array(let cells) = row, cells.indices.contains(week),
                  let start = cells[week].stringValue else { return true }
            return scope.weekStarts.contains(String(start.prefix(10)))
        }
    }
}
