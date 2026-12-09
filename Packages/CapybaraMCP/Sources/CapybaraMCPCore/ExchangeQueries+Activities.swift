import CapybaraTraining
import Foundation

extension ExchangeData {
    /// One imported activity (issue #592): its row of the `activities` table and its description.
    nonisolated public struct Activity {
        public var id: UUID
        public var start: Date
        public var sport: String
        public var note: String?
        public var row: Row
    }

    /// Every imported activity, oldest first. The context file lists the last
    /// `InterchangeCompactExport.contextActivityDays` and is written after every save, so within
    /// that window it alone counts (an activity deleted since the last history stays gone); before
    /// it, the history's rows.
    public var activities: [Activity] {
        let recent = Self.readActivities(
            context.activities, columns: context.columns.activities, notes: context.activityNotes
        )
        guard let history else { return recent }
        let cutoff = context.exportedAt.addingTimeInterval(
            -TimeInterval(InterchangeCompactExport.contextActivityDays) * 86_400
        )
        let older = Self.readActivities(
            history.activities, columns: history.columns.activities, notes: history.activityNotes
        ).filter { $0.start < cutoff }
        return (older + recent).sorted { ($0.start, $0.id.uuidString) < ($1.start, $1.id.uuidString) }
    }

    private static func readActivities(
        _ rows: [[Cell]]?, columns: [String]?, notes: [String: String]?
    ) -> [Activity] {
        guard let rows, let columns else { return [] }
        return rows.compactMap { cells in
            let row = Row(cells: cells, columns: columns)
            guard let id = row.uuid("id"), let start = row.date("start") else { return nil }
            return Activity(
                id: id, start: start, sport: row.string("sport") ?? "other", note: notes?[id.uuidString], row: row
            )
        }
    }
}

extension ExchangeQueries {

    // MARK: - Imported activities

    /// The sports `list_activities` filters by: `ActivitySport`'s raw values, and "cycling" for
    /// both kinds of ride.
    static let activitySportFilters = ActivitySport.allCases.map(\.rawValue) + ["cycling"]

    /// The imported activities in `range`, oldest first, optionally of one sport, with totals per
    /// sport. Rides trained in Capybara aren't among them; they belong to their blocks.
    public func activities(sport: String?, in range: ClosedRange<Date>) throws(ExchangeError) -> JSONValue {
        let wanted = sport?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard wanted.isEmpty || Self.activitySportFilters.contains(wanted) else {
            throw ExchangeError(
                "Unknown sport \"\(wanted)\". Use one of: \(Self.activitySportFilters.joined(separator: ", "))."
            )
        }
        let selected = data.activities.filter { activity in
            guard range.contains(activity.start) else { return false }
            if wanted.isEmpty { return true }
            if wanted == "cycling" { return ActivitySport(rawValue: activity.sport)?.isCycling == true }
            return activity.sport == wanted
        }
        let cutoff = data.context.exportedAt.addingTimeInterval(
            -TimeInterval(InterchangeCompactExport.contextActivityDays) * 86_400
        )
        let note = data.history == nil && range.lowerBound < cutoff
            ? "No history file yet: only the activities of the last 8 weeks are included." : nil
        return .compact([
            "from": dayLabel(range.lowerBound),
            "to": dayLabel(range.upperBound),
            "count": .integer(selected.count),
            "totals": .array(activityTotals(selected)),
            "activities": .array(selected.map(activityValue)),
            "source": source,
            "note": .text(note),
            "hint": "Rides trained in Capybara are not listed here; block_review and weekly_series cover them."
        ])
    }

    private func activityValue(_ activity: ExchangeData.Activity) -> JSONValue {
        var object: [String: JSONValue] = [:]
        for (index, name) in activity.row.columns.enumerated() where index < activity.row.cells.count {
            object[name] = Self.json(activity.row.cells[index])
        }
        object["date"] = dayLabel(activity.start)
        object["start"] = .string(ExchangeDates.timestamp(activity.start))
        object["note"] = .text(activity.note)
        return .compact(object)
    }

    /// Per sport, most activities first: count, hours moving, kilometers and meters climbed.
    private func activityTotals(_ activities: [ExchangeData.Activity]) -> [JSONValue] {
        Dictionary(grouping: activities, by: \.sport)
            .sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }
            .map { sport, group in
                func sum(_ column: String) -> Double? {
                    let values = group.compactMap { $0.row.double(column) }
                    return values.isEmpty ? nil : values.reduce(0, +)
                }
                return .compact([
                    "sport": .string(sport),
                    "count": .integer(group.count),
                    "movingHours": .decimal(sum("movingSeconds").map { ($0 / 360).rounded() / 10 }),
                    "distanceKm": .decimal(sum("distanceKm").map { $0.rounded() }),
                    "ascentM": .decimal(sum("ascentM").map { $0.rounded() })
                ])
            }
    }
}
