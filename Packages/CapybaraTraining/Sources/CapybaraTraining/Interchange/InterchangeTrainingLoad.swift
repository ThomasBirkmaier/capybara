import Foundation

/// The training load (issue #594) in the Claude exchange: per week (strength, ride, total and the
/// fitness/fatigue/form curve), per training block (the block comparison) and per session. Rows
/// are `Cell` arrays whose column names are listed once in `columns`, like the other v2 tables.
/// The context file carries the weeks and blocks of the last
/// `InterchangeCompactExport.contextSeriesWeeks` and the sessions of the last
/// `InterchangeCompactExport.contextActivityDays`; the history file every session and the weeks and
/// blocks older than `InterchangeCompactExport.historySeriesWeeks` (issue #649: older rows no longer
/// change, so the history isn't rewritten every day). See `docs/interchange/export-v2.md`.
nonisolated public struct InterchangeTrainingLoad: Codable, Equatable, Sendable {
    public typealias Cell = InterchangeCompactExport.Cell

    nonisolated public struct Columns: Codable, Equatable, Sendable {
        /// `week` = the Monday the week starts on.
        public var weeks = [
            "week", "strength", "ride", "total", "strengthSessions", "rideSessions", "rideMinutes", "fitness",
            "fatigue", "form"
        ]
        /// `id` = the `TrainingDay` or imported activity; `method` = power, heartRate or sessionRPE.
        public var sessions = ["date", "id", "kind", "imported", "minutes", "load", "method", "strain"]
        public var blocks = [
            "blockId", "name", "start", "end", "weeks", "rideHoursPerWeek", "rideLoadPerWeek",
            "strengthLoadPerWeek", "best5minW", "best20minW"
        ]

        public init() {}
    }

    /// The constants the loads were computed with, so Claude can redo or question the numbers.
    nonisolated public struct Rules: Codable, Equatable, Sendable {
        public var fitnessDays = TrainingLoad.fitnessDays
        public var fatigueDays = TrainingLoad.fatigueDays
        public var minutesPerLoadPoint = TrainingLoad.minutesPerLoadPoint
        public var thresholdHeartRateShare = TrainingLoad.thresholdHeartRateShare
        public var defaultStrengthRPE = TrainingLoad.defaultStrengthRPE
        public var defaultRideRPE = TrainingLoad.defaultRideRPE
        public var fallbackSecondsPerSet = TrainingLoad.fallbackSecondsPerSet

        public init() {}
    }

    public var columns = Columns()
    public var rules = Rules()
    /// Oldest first. Context: the recent weeks; history (issue #649): the older ones; absent in
    /// history files written before it.
    public var weeks: [[Cell]]?
    /// Oldest first, split like `weeks` by the block's end.
    public var blocks: [[Cell]]?
    /// Oldest first.
    public var sessions: [[Cell]]

    public init(weeks: [[Cell]]?, blocks: [[Cell]]?, sessions: [[Cell]]) {
        self.weeks = weeks
        self.blocks = blocks
        self.sessions = sessions
    }
}

// MARK: - Building

nonisolated extension InterchangeTrainingLoad {

    /// Every table from `overview`; nil without a single session.
    @MainActor public static func full(_ overview: TrainingLoad.Overview) -> InterchangeTrainingLoad? {
        guard !overview.sessions.isEmpty else { return nil }
        return InterchangeTrainingLoad(
            weeks: overview.weeks.map(weekRow),
            blocks: overview.figures.map(blockRow),
            sessions: overview.sessions.map(sessionRow)
        )
    }

    /// The context file's copy: the sessions since `sessionsSince`, the weeks that start and the
    /// blocks that end on or after `weeksSince` (issue #649).
    public func context(sessionsSince: Date, weeksSince: Date) -> InterchangeTrainingLoad {
        var copy = self
        copy.sessions = Self.rows(sessions, dateColumn: columns.sessions.firstIndex(of: "date")) {
            $0 >= sessionsSince
        }
        copy.weeks = weeks.map { Self.rows($0, dateColumn: weekColumn) { $0 >= weeksSince } }
        copy.blocks = blocks.map { Self.rows($0, dateColumn: blockEndColumn) { $0 >= weeksSince } }
        return copy
    }

    /// The history file's copy: every session, and the weeks that start and the blocks that end
    /// before `weeksBefore` (issue #649) — rows that no longer change from day to day.
    public func history(weeksBefore cutoff: Date) -> InterchangeTrainingLoad {
        var copy = self
        copy.weeks = weeks.map { Self.rows($0, dateColumn: weekColumn) { $0 < cutoff } }
        copy.blocks = blocks.map { Self.rows($0, dateColumn: blockEndColumn) { $0 < cutoff } }
        return copy
    }

    private var weekColumn: Int? { columns.weeks.firstIndex(of: "week") }
    private var blockEndColumn: Int? { columns.blocks.firstIndex(of: "end") }

    /// The rows whose date cell passes `keep`; a row without a readable date stays.
    static func rows(_ rows: [[Cell]], dateColumn: Int?, keep: (Date) -> Bool) -> [[Cell]] {
        guard let dateColumn else { return rows }
        return rows.filter { row in
            guard dateColumn < row.count, case .string(let text) = row[dateColumn],
                  let date = InterchangeExportEncoder.parseDate(text) else { return true }
            return keep(date)
        }
    }

    static func weekRow(_ week: TrainingLoad.Week) -> [Cell] {
        [
            .string(InterchangeExportEncoder.formatDate(week.start)),
            .number(week.strength.rounded()),
            .number(week.ride.rounded()),
            .number(week.total.rounded()),
            .int(week.strengthSessions),
            .int(week.rideSessions),
            .number((week.rideSeconds / 60).rounded()),
            .number(week.fitness.rounded()),
            .number(week.fatigue.rounded()),
            .number(week.form.rounded())
        ]
    }

    static func sessionRow(_ session: TrainingLoad.Session) -> [Cell] {
        [
            .string(InterchangeExportEncoder.formatDate(session.date)),
            .string(session.id.uuidString),
            .string(session.kind.rawValue),
            .flag(session.imported),
            .number((session.seconds / 60).rounded()),
            .number((session.load * 10).rounded() / 10),
            .string(session.method.rawValue),
            .number(session.strain.map { ($0 * 10).rounded() / 10 })
        ]
    }

    static func blockRow(_ figures: TrainingLoad.BlockFigures) -> [Cell] {
        [
            .string(figures.window.id.uuidString),
            .string(figures.window.name),
            .string(InterchangeExportEncoder.formatDate(figures.window.start)),
            .string(InterchangeExportEncoder.formatDate(figures.window.end)),
            .number((figures.weeks * 10).rounded() / 10),
            .number((figures.rideHoursPerWeek * 10).rounded() / 10),
            .number(figures.rideLoadPerWeek.rounded()),
            .number(figures.strengthLoadPerWeek.rounded()),
            .number(figures.bestFiveMinutes.map(Double.init)),
            .number(figures.bestTwentyMinutes.map(Double.init))
        ]
    }
}
