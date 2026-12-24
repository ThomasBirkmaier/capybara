import CapybaraTraining
import Foundation

extension ExchangeQueries {

    // MARK: - Focus (issue #658)

    /// The athlete's focus and where they stand against it: the current focus (or none yet), per
    /// entry its stance, note, goal and floor next to the current and best value, the weekly goals
    /// with how many of the last 12 weeks met them, and every main lift's and the bike's figures
    /// (so a first focus rests on them). The same rule as the app's "Focus" card; the
    /// app computes the figures, this only reads and compares them. Since issue #708 a lift's
    /// `now` is its running 1RM estimate (`nowBand` = ± kg, `nowSessions` = measured days of the
    /// last six weeks); `recent` is the best of the last six weeks. Since issue #748 the bike's
    /// `now` is the running FTP estimate's 20-minute equivalent once the heart rate places it
    /// (`nowBand` = ± W, `nowSessions` = rides behind the line, `nowRecent` 0 when carried).
    /// Testing round 2: the bike's `now` read as a second, higher FTP next to profile's.
    static let bikeFigureNote = """
        Bike: now is the 20-minute power the app's line places; FTP (profile › power) is about 95 % of it.
        """

    private static func figuresTable(_ rows: [JSONValue]) -> JSONValue {
        .object([
            "columns": [
                "name", "unit", "now", "nowBand", "nowSessions", "nowDate", "nowRecent",
                "recent", "recentDate", "best", "bestDate"
            ],
            "rows": .array(rows),
            "bikeNote": .string(bikeFigureNote)
        ])
    }

    public func focus() -> JSONValue {
        guard let section = data.context.focus else {
            return .object([
                "note": "The context file has no focus section yet. Update Capybara and tap \"Export now\"."
            ])
        }
        // The app's weeks (`TrainingLoad.weekCalendar`: ISO weeks, Monday first) in this time zone.
        var weekCalendar = Calendar(identifier: .iso8601)
        weekCalendar.timeZone = calendar.timeZone
        let standing = section.standingAgainstFocus(now: now, calendar: weekCalendar)
        var current: JSONValue = """
            none: no focus set yet. Propose one from figures (per main lift and the bike) with a reason each; \
            save it only after the athlete's go.
            """
        if let applied = section.current {
            current = focusVersion(applied, begun: true)
        }
        // Issue #1146: while the newest focus waits for its start day, the one in force until then;
        // the export may be older than that day, so the start is checked against today here.
        var inForce: JSONValue = .null
        if let from = section.current?.focus.from, let earlier = section.inForce,
           calendar.startOfDay(for: from) > calendar.startOfDay(for: now) {
            inForce = focusVersion(earlier, begun: false)
        }
        let figures: [JSONValue] = section.standing.map { entry -> JSONValue in
            let recent: JSONValue = entry.nowRecent.map { JSONValue.integer($0 ? 1 : 0) } ?? .null
            return .array([
                .string(entry.name), .string(entry.unit), .decimal(entry.now), .decimal(entry.nowBand),
                .integer(entry.nowSessions), optionalDay(entry.nowDate), recent,
                .decimal(entry.recent), optionalDay(entry.recentDate),
                .decimal(entry.best), optionalDay(entry.bestDate)
            ])
        }
        let weeks: [JSONValue] = section.weeks.map { week in
            .array([
                dayLabel(week.start), .decimal(week.rideHours), .integer(week.rides),
                .integer(week.strengthSessions)
            ])
        }
        let staleGoal = standing?.items.contains(where: Self.reachedOnStaleEstimate) == true
        return .compact([
            "current": current,
            "inForce": inForce,
            "entries": standing.map { focusEntries($0, section: section) } ?? .null,
            "hint": staleGoal ? .string(Self.staleGoalHint) : .null,
            "weekly": standing.map { focusWeekly($0) } ?? .null,
            "figures": Self.figuresTable(figures),
            "weeks": .object([
                "columns": ["week", "rideHours", "rides", "strengthSessions"],
                "rows": .array(weeks)
            ])
        ])
    }

    /// Issue #1140: a goal counts as reached on an estimate without a measured day in the last six
    /// weeks; the app's card shows the same.
    static func reachedOnStaleEstimate(_ item: FocusStanding.Item) -> Bool {
        item.toGoal == 0 && item.current != nil && !item.currentIsRecent
    }

    static let staleGoalHint = """
        reachedOnStaleEstimate: the goal counts as reached on an estimate without a measured day in \
        the last 6 weeks (nowDate); test the lift before calling the goal reached.
        """

    /// A focus version in short: adopted on, by whom, note and (issue #1146) the start day with, for
    /// the newest one, whether it has begun.
    private func focusVersion(_ version: InterchangeFocusSection.Current, begun withBegun: Bool) -> JSONValue {
        var begun: JSONValue = .null
        if withBegun, let from = version.focus.from {
            begun = .bool(calendar.startOfDay(for: from) <= calendar.startOfDay(for: now))
        }
        return .compact([
            "appliedAt": dayLabel(version.appliedAt),
            "createdBy": .text(version.createdBy),
            "note": .text(version.focus.note),
            "from": optionalDay(version.focus.from),
            "begun": begun
        ])
    }

    private func optionalDay(_ date: Date?) -> JSONValue {
        date.map { dayLabel($0) } ?? .null
    }

    private func focusEntries(_ standing: FocusStanding, section: InterchangeFocusSection) -> JSONValue {
        let names = Dictionary(
            section.standing.compactMap { entry in entry.exerciseId.map { ($0, entry.name) } },
            uniquingKeysWith: { first, _ in first }
        )
        return .array(standing.items.map { item -> JSONValue in
            let id = item.subject.liftID
            let name = id.map { names[$0] ?? data.exerciseName($0) ?? $0.uuidString } ?? "Bike"
            return .compact([
                "name": .string(name),
                "exerciseId": .text(id?.uuidString),
                "unit": .string(id == nil ? "W" : "kg"),
                "stance": .string(item.entry.stance.rawValue),
                "note": .text(item.entry.note),
                "since": dayLabel(item.since),
                "goal": .decimal(item.entry.goal?.value),
                "goalBy": optionalDay(item.entry.goal?.by),
                "floor": .decimal(item.entry.floor),
                "now": .decimal(item.current?.value),
                "nowBand": .decimal(item.currentBand),
                "nowRecent": item.current == nil ? .null : .bool(item.currentIsRecent),
                "nowDate": optionalDay(item.current?.date),
                "reachedOnStaleEstimate": Self.reachedOnStaleEstimate(item) ? .bool(true) : .null,
                "best": .decimal(item.best?.value),
                "toGoal": .decimal(item.toGoal),
                "belowFloor": item.isBelowFloor ? .bool(true) : .null
            ])
        })
    }

    private func focusWeekly(_ standing: FocusStanding) -> JSONValue {
        .array(standing.weekly.map { row in
            .compact([
                "measure": .string(row.goal.measure.rawValue),
                "minimum": .decimal(row.goal.minimum),
                "metWeeks": .integer(row.metCount),
                "decidedWeeks": .integer(row.decidedCount),
                "thisWeek": row.weeks.last.map { week -> JSONValue in
                    .object(["value": .decimal(week.value), "state": .string(week.state.rawValue)])
                } ?? .null
            ])
        })
    }
}
