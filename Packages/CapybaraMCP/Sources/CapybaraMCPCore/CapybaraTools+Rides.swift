import CapybaraTraining
import Foundation

/// Issue #856: `ride_history`, one ride unit ride by ride (`ExchangeQueries.rideHistory`).
extension CapybaraTools {

    static let rideTools: [Tool] = [
        Tool(
            name: "ride_history",
            description: """
                How the rides of one unit went, trained in Capybara (the app's comparison key; another \
                version of a template is a unit of its own): per ride minutes, form, NP, work watts and heart \
                rate, watts per beat, decoupling, time in target, intervals in target, brake, RPE, a strength \
                session before it (strengthBefore legs/upper), the first segment's watts and heart rate, note; \
                formDownInRow and a hint how to read turned-down rides; per \
                series of equal work intervals done/planned, target, power, first and last heart rate, \
                recoveries; and the trend (the app's verdict on watts per beat, first and last time in target \
                and work watts). Default: the newest 8 rides. Without ride: the units of the last 12 weeks. \
                With detail and a ride date: that ride with every work interval.
                """,
            inputSchema: schema([
                "ride": property(
                    "string", "Template id, name (or a unique part), unitKey, or a ride date yyyy-MM-dd."
                ),
                "from": property("string", "First day, yyyy-MM-dd."),
                "to": property("string", "Last day, yyyy-MM-dd; default today."),
                "limit": property("integer", "How many of the newest rides (default 8, at most 20)."),
                "detail": property("boolean", "With a ride date: that ride with every work interval.")
            ])
        )
    ]

    /// `ride_history` for the athlete whose folder is `target`.
    func rideHistory(_ arguments: JSONValue, in target: ExchangeFolder) throws(ExchangeError) -> JSONValue {
        let queries = ExchangeQueries(data: try target.load(), calendar: calendar, now: now())
        return try queries.rideHistory(
            ride: arguments["ride"]?.stringValue, from: arguments["from"]?.stringValue,
            to: arguments["to"]?.stringValue, limit: arguments["limit"]?.intValue,
            detail: arguments["detail"]?.boolValue ?? false
        )
    }
}
