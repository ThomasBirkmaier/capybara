import CapybaraTraining
import Foundation

/// Issue #856: `ride_history`, how the rides of one unit went, ride by ride and series by series.
///
/// Which rides: only rides trained in Capybara with a result, of the unit the app's comparison key
/// names (`cycling.unitKey`). A template asked for by id or name is pinned to its current version
/// (its key as written now); rides of its other versions are only counted. Free rides form no
/// unit, imported rides stay in `list_activities` and are only counted by name.
extension ExchangeQueries {

    /// How many rides `ride_history` lists by default, and at most.
    static let defaultRideLimit = 8
    static let maxRideLimit = 20
    /// The days the overview of units looks back by default (12 weeks).
    static let rideOverviewDays = 84
    /// The longest note a ride row carries.
    static let rideNoteLength = 120

    /// A ride trained in Capybara with its result, in its block and week.
    struct RiddenRide {
        let placed: PlacedDay
        let session: InterchangeCyclingSession
        let result: InterchangeCyclingSession.Result

        /// When it was ridden.
        var date: Date { result.startedAt }

        /// The unit's code; nil for a free ride and a ride exported without one.
        var unitKey: String? {
            guard session.origin != .free, let key = session.unitKey, !key.isEmpty else { return nil }
            return key
        }
    }

    /// One unit: the rides with one comparison key.
    struct RideUnit {
        /// nil for a template that has no structure, so no ride matches it.
        var key: String?
        var name: String
        var templateId: String?
        /// The root of the template's lineage; nil for a ride written in watts.
        var lineageRoot: String?
    }

    /// Every completed ride with a result from both files, oldest first.
    var riddenRides: [RiddenRide] {
        placedDays.compactMap { placed -> RiddenRide? in
            guard ExchangeData.isRide(placed.day), placed.day.status == .completed,
                  let session = placed.day.cycling, let result = session.result else { return nil }
            return RiddenRide(placed: placed, session: session, result: result)
        }
        .sorted { $0.date < $1.date }
    }

    // MARK: - Entry

    /// `ride_history`: without `ride` the units ridden in the range (default: the last 12 weeks);
    /// with it the unit's rides in the range (default: all), the newest `limit`, their series and
    /// the trend; with `detail` and a date one ride with every work interval.
    public func rideHistory(
        ride argument: String?, from: String?, to: String?, limit: Int?, detail: Bool
    ) throws(ExchangeError) -> JSONValue {
        if data.context.profile.coached == true {
            return .compact([
                "rides": .array([]),
                "note": "Coached athletes ride no rides in Capybara, so there is no ride history."
            ])
        }
        let all = riddenRides
        let stale = all.filter { $0.session.origin != .free && ($0.session.unitKey ?? "").isEmpty }.count
        let staleNote: String? = stale == 0 ? nil : """
            \(stale) rides carry no unit key: the export is older than this server. Open Capybara so it \
            exports again.
            """
        let wanted = argument?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !wanted.isEmpty else {
            guard !detail else { throw ExchangeError("\"detail\" needs a ride date (yyyy-MM-dd) as \"ride\".") }
            let window = try range(from: from, to: to, defaultDays: Self.rideOverviewDays)
            return rideOverview(all, in: window, note: staleNote)
        }
        let bounds = try range(from: from, to: to, defaultDays: 0)
        let window = (from ?? "").isEmpty ? Date.distantPast...bounds.upperBound : bounds
        if detail {
            guard let day = ExchangeDates.parseDay(wanted, calendar: calendar) else {
                throw ExchangeError("\"detail\" needs a ride date (yyyy-MM-dd) as \"ride\".")
            }
            return try rideDetail(ridesOn(day, label: wanted, in: all), note: staleNote)
        }
        let unit = try resolveRideUnit(wanted, rides: all)
        let ofUnit = all.filter { unit.key != nil && $0.unitKey == unit.key && window.contains($0.date) }
        let shown = Array(ofUnit.suffix(min(Self.maxRideLimit, max(1, limit ?? Self.defaultRideLimit))))
        return unitHistory(unit, shown: shown, earlier: ofUnit.count - shown.count, all: all, note: staleNote)
    }

    // MARK: - Units

    /// The current version of `template`: its key as written now, with its lineage among the
    /// export's templates.
    func templateUnit(_ template: RideTemplate) -> RideUnit {
        let templates = data.context.rideTemplates
        return RideUnit(
            key: RideHistory.key(of: template, custom: templates).map(RideHistory.unitCode(ofKey:)),
            name: template.name, templateId: template.id,
            lineageRoot: RideHistory.lineageRoot(of: template, custom: templates)
        )
    }

    /// The lineage root of a ride's template; nil for a ride written in watts.
    func lineageRoot(_ ride: RiddenRide) -> String? {
        ride.session.templateId.map { RideHistory.lineageRoot(ofId: $0, custom: data.context.rideTemplates) }
    }

    /// The unit of each key among `rides`, named after its newest ride, newest first.
    func rideUnits(_ rides: [RiddenRide]) -> [(unit: RideUnit, rides: [RiddenRide])] {
        let byKey = Dictionary(grouping: rides.filter { $0.unitKey != nil }, by: { $0.unitKey ?? "" })
        return byKey.compactMap { key, members -> (unit: RideUnit, rides: [RiddenRide])? in
            guard let newest = members.last else { return nil }
            let unit = RideUnit(
                key: key, name: newest.session.name, templateId: newest.session.templateId,
                lineageRoot: lineageRoot(newest)
            )
            return (unit: unit, rides: members)
        }
        .sorted { ($0.rides.last?.date ?? .distantPast) > ($1.rides.last?.date ?? .distantPast) }
    }

    /// What `ride` names: a unit code, a template id, or a name (exact, else the one containing
    /// it) of a template or of a ride written in watts. A template counts in its current version.
    func resolveRideUnit(_ argument: String, rides: [RiddenRide]) throws(ExchangeError) -> RideUnit {
        if let day = ExchangeDates.parseDay(argument, calendar: calendar) {
            return try unitRidden(on: day, label: argument, rides: rides)
        }
        let units = rideUnits(rides).map(\.unit)
        if let unit = units.first(where: { $0.key == argument.lowercased() }) { return unit }
        let templates = data.context.rideTemplates
        if let template = RideLibrary.template(id: argument, custom: templates) { return templateUnit(template) }
        let wanted = argument.lowercased()
        let written = units.filter { $0.templateId == nil }
        let exact = (templates.map { templateUnit($0) } + written).filter { $0.name.lowercased() == wanted }
        if exact.count == 1, let only = exact.first { return only }
        let roots = Set(rides.compactMap { lineageRoot($0) })
        let ridden = templates.map { templateUnit($0) }.filter { unit in
            unit.lineageRoot.map { roots.contains($0) } ?? false
        }
        let matches = exact.isEmpty ? (ridden + written).filter { $0.name.lowercased().contains(wanted) } : exact
        guard matches.count == 1, let only = matches.first else {
            let names = matches.map { unit in unit.templateId.map { "\(unit.name) (\($0))" } ?? unit.name }
            throw ExchangeError(matches.isEmpty
                ? """
                    No ride unit named like "\(argument)". Call ride_history without "ride" for the units ridden, \
                    or ride_templates for the template ids.
                    """
                : """
                    "\(argument)" matches several units: \(names.sorted().joined(separator: ", ")). Pass a \
                    template id, a ride date or a unitKey.
                    """)
        }
        return only
    }

    /// The rides trained on `day` (by their start or their planned date).
    func ridesOn(_ day: Date, label: String, in rides: [RiddenRide]) throws(ExchangeError) -> [RiddenRide] {
        let found = rides.filter { ride in
            ExchangeDates.day(ride.date, calendar: calendar) == label
                || calendar.isDate(ride.placed.day.date, inSameDayAs: day)
        }
        guard !found.isEmpty else {
            throw ExchangeError(
                "No ride trained in Capybara on \(label). Imported rides are in list_activities."
            )
        }
        return found
    }

    /// The unit of the ride trained on `day`.
    func unitRidden(on day: Date, label: String, rides: [RiddenRide]) throws(ExchangeError) -> RideUnit {
        let found = try ridesOn(day, label: label, in: rides)
        let keyed = found.filter { $0.unitKey != nil }
        guard let newest = keyed.last else {
            throw ExchangeError(found.contains(where: { $0.session.origin == .free })
                ? "The ride on \(label) was a free ride; a free ride is compared with nothing."
                : "The ride on \(label) carries no unit key. Open Capybara so it exports again.")
        }
        guard Set(keyed.compactMap(\.unitKey)).count == 1 else {
            let names = keyed.map(\.session.name).joined(separator: ", ")
            throw ExchangeError("Several rides on \(label): \(names). Ask by name or unitKey.")
        }
        return RideUnit(
            key: newest.unitKey, name: newest.session.name, templateId: newest.session.templateId,
            lineageRoot: lineageRoot(newest)
        )
    }

    // MARK: - Overview

    /// The units ridden in `window`, newest first: name, rides, last ride, template id and code.
    func rideOverview(_ rides: [RiddenRide], in window: ClosedRange<Date>, note: String?) -> JSONValue {
        let inWindow = rides.filter { window.contains($0.date) }
        let rows: [[JSONValue]] = rideUnits(inWindow).map { entry in
            [
                .string(entry.unit.name), .integer(entry.rides.count),
                entry.rides.last.map { dayLabel($0.date) } ?? .null,
                .text(entry.unit.templateId), .text(entry.unit.key)
            ]
        }
        let free = inWindow.filter { $0.session.origin == .free }.count
        return .compact([
            "from": dayLabel(window.lowerBound),
            "to": dayLabel(window.upperBound),
            "units": Self.table(columns: ["name", "rides", "last", "templateId", "unitKey"], rows: rows),
            "freeRides": free > 0 ? .integer(free) : .null,
            "hint": "Pass ride (template id, name, unitKey or a ride date) for one unit's rides.",
            "source": source,
            "note": .text(note)
        ])
    }

    /// Imported cycling activities whose name is the unit's (`RideHistory.normalizedWorkoutName`).
    func importedSameName(_ name: String) -> Int {
        let wanted = RideHistory.normalizedWorkoutName(name)
        guard !wanted.isEmpty else { return 0 }
        return data.activities.filter { activity in
            ActivitySport(rawValue: activity.sport)?.isCycling == true
                && RideHistory.normalizedWorkoutName(activity.row.string("name") ?? "") == wanted
        }.count
    }
}
