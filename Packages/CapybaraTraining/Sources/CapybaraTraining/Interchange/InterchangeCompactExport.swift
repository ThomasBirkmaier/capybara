import Foundation

/// The Claude exchange in format `capybara.export` version 2 (issue #507): two compact files
/// instead of v1's one pretty-printed `capybara-export.json`, which grew by megabytes per year and
/// no longer fit into a conversation. See `docs/interchange/export-v2.md`.
///
/// - `capybara-context.json` (`Context`): what Claude needs to plan, kept small for good —
///   profile, current 1RMs, the library index, the interval library and the running, planned and
///   last closed blocks in full.
/// - `capybara-history.json` (`History`): every block and the whole 1RM history, for analysis
///   with code. It doesn't have to fit into a conversation.
///
/// Both are derived from the full v1 snapshot (`InterchangeExportBuilder`), which stays the one
/// place that reads the SwiftData graph. Sets are table rows (`Cell` arrays) whose column names
/// are listed once in `columns`; empty notes, `false` flags and unknown values are left out; ride
/// days keep their plan and result but not the raw 10-s streams (FIT files carry those).
nonisolated public enum InterchangeCompactExport {
    public static let formatVersion = 2
    public static let contextFileName = "capybara-context.json"
    public static let historyFileName = "capybara-history.json"
    public static let readmeFileName = "README.txt"
    /// The v1 file, removed from the folder once v2 is written.
    public static let legacyFileName = InterchangeExport.fileName
    /// Issue #592: how far back the context file lists imported activities; the history has all.
    public static let contextActivityDays = 56
    /// Issue #649: how many weeks of `weeklySeries` and training load the context file keeps, so it
    /// stays small however much history is imported.
    public static let contextSeriesWeeks = 26
    /// Issue #649: the history file holds the weekly rows older than this many weeks — rows that
    /// no longer change, overlapping the context's so a history a few weeks behind leaves no gap.
    public static let historySeriesWeeks = 8

    /// The first day of the context's weekly rows for an export at `exportedAt`.
    public static func contextSeriesCutoff(_ exportedAt: Date) -> Date {
        exportedAt.addingTimeInterval(-TimeInterval(contextSeriesWeeks * 7) * 86_400)
    }

    /// The history holds the weekly rows that start before this.
    public static func historySeriesCutoff(_ exportedAt: Date) -> Date {
        exportedAt.addingTimeInterval(-TimeInterval(historySeriesWeeks * 7) * 86_400)
    }

    // MARK: - Files

    /// `capybara-context.json`.
    nonisolated public struct Context: Codable, Equatable, Sendable {
        public static let fileKind = "context"

        public var format: String = InterchangeExport.formatIdentifier
        public var formatVersion: Int = InterchangeCompactExport.formatVersion
        public var file: String = Context.fileKind
        /// Counts up with every export run; the same in both files written by one run.
        public var generation: Int
        public var exportedAt: Date
        public var appVersion: String
        public var unitPreference: UnitSystem
        public var profile: InterchangeExport.Profile
        /// The `generation` of the history file that belongs to this state.
        public var historyGeneration: Int?
        /// False while the history file lags behind this context (it is rewritten when the app
        /// goes to the background or on "Export now").
        public var historyCurrent: Bool
        public var columns: Columns = Columns()
        /// The latest 1RM of every exercise that has one — rows as in `columns.oneRepMaxes`.
        public var oneRepMaxes: [[Cell]]
        /// The whole library — rows as in `columns.exercises`.
        public var exercises: [[Cell]]
        /// Exercise id → muscle-group slug → share, for exercises that have shares.
        public var muscleShares: [String: [String: Double]]
        public var categories: [String]
        public var rideTemplates: [RideTemplate]
        /// Active and planning blocks, plus the most recently closed one.
        public var blocks: [Block]
        /// Issue #540: one row per week per main lift and for the rides; since issue #649 only the
        /// weeks of the last `contextSeriesWeeks` (the older ones are in the history file).
        public var weeklySeries: InterchangeWeeklySeries?
        /// Issue #592: the imported activities of the last `contextActivityDays` — rows as in
        /// `columns.activities`, oldest first; absent when there are none.
        public var activities: [[Cell]]?
        /// Activity id → its description, for the activities in `activities` that have one.
        public var activityNotes: [String: String]?
        /// Issue #594: the training load per week and block (issue #649: of the last
        /// `contextSeriesWeeks`), and per session for the last `contextActivityDays`; absent
        /// without any session.
        public var trainingLoad: InterchangeTrainingLoad?
        /// Issue #658: the focus that applies, the standing of each main lift and the bike, and
        /// the last 12 weeks (`InterchangeFocusSection`).
        public var focus: InterchangeFocusSection?
    }

    /// `capybara-history.json`.
    nonisolated public struct History: Codable, Equatable, Sendable {
        public static let fileKind = "history"

        public var format: String = InterchangeExport.formatIdentifier
        public var formatVersion: Int = InterchangeCompactExport.formatVersion
        public var file: String = History.fileKind
        public var generation: Int
        public var exportedAt: Date
        public var appVersion: String
        public var unitPreference: UnitSystem
        public var profile: InterchangeExport.Profile
        public var columns: Columns = Columns()
        public var exercises: [[Cell]]
        /// Exercise id → muscle-group slug → share, for exercises that have shares.
        public var muscleShares: [String: [String: Double]]
        public var oneRepMaxHistory: [OneRepMaxSnapshot]
        /// Every block, oldest first.
        public var blocks: [Block]
        /// Issue #592: every imported activity — rows as in `columns.activities`, oldest first;
        /// absent when there are none.
        public var activities: [[Cell]]?
        /// Activity id → its description, for the activities that have one.
        public var activityNotes: [String: String]?
        /// Issue #594: the training load of every session, and (issue #649) the weeks and blocks
        /// older than `historySeriesWeeks`; absent without any session.
        public var trainingLoad: InterchangeTrainingLoad?
        /// Issue #649: the weekly series' rows older than `historySeriesWeeks`; absent in files
        /// written before it.
        public var weeklySeries: InterchangeWeeklySeries?

        /// The same content with the header fields that change on every run blanked out, so two
        /// histories compare (and hash) equal exactly when their data is equal.
        public func neutralized() -> History {
            var copy = self
            copy.generation = 0
            copy.exportedAt = Date(timeIntervalSince1970: 0)
            copy.appVersion = ""
            return copy
        }
    }

    /// The column names of every table in the file, in row order.
    nonisolated public struct Columns: Codable, Equatable, Sendable {
        public var exercises = [
            "id", "name", "kind", "target", "load", "baseExerciseId", "oneRepMaxFactor", "category", "catalogKey",
            "weightStepKg", "systemicLoad"
        ]
        public var oneRepMaxes = ["exerciseId", "kg", "source", "since"]
        public var oneRepMaxValues = ["exerciseId", "kg", "source"]
        public var plannedSets = ["reps", "rpe", "weightKg", "durationSeconds", "amrap"]
        /// `t` = seconds since the day's `startedAt` (or `logTimeBase`) when the set was logged.
        public var loggedSets = ["setIndex", "reps", "weightKg", "rpe", "durationSeconds", "t", "skipped"]
        /// Issue #592: imported activities. Optional, so files written before it still decode.
        public var activities: [String]? = [
            "id", "start", "sport", "name", "movingSeconds", "elapsedSeconds", "distanceKm", "ascentM", "avgPower",
            "maxPower", "avgHr", "maxHr", "avgCadence", "kcal", "source", "ftpThen", "maxHrThen", "lthrThen",
            "estimatedThen"
        ]

        public init() {}
    }

    // MARK: - When the history is written

    /// How one export run handles the history file (issue #507).
    nonisolated public enum ExportMode: Equatable, Sendable {
        /// After a save: the context only; a changed history waits.
        case contextOnly
        /// The app goes to the background: the history too, when it changed or the folder's copy
        /// doesn't match what was last written.
        case flush
        /// "Export now" or a newly chosen folder: always rewrite the history, which also repairs
        /// a copy that was replaced behind the app's back.
        case full
    }

    nonisolated public enum HistoryAction: Equatable, Sendable {
        /// The folder's history already holds this state.
        case keep
        case write
        /// Changed, but this run may not write it; the context says `historyCurrent: false`.
        case postpone
    }

    /// What the last successful run left in the folder.
    nonisolated public struct WrittenHistory: Codable, Equatable, Sendable {
        public var hash: String
        public var generation: Int
        public var bytes: Int

        public init(hash: String, generation: Int, bytes: Int) {
            self.hash = hash
            self.generation = generation
            self.bytes = bytes
        }
    }

    /// Keep the folder's history only when it is the one last written (same size on disk) and
    /// holds the same content (`contentHash` of the neutralized history).
    public static func historyAction(
        mode: ExportMode, contentHash: String, lastWritten: WrittenHistory?, bytesOnDisk: Int?
    ) -> HistoryAction {
        if mode == .full { return .write }
        if let lastWritten, lastWritten.hash == contentHash, bytesOnDisk == lastWritten.bytes { return .keep }
        return mode == .flush ? .write : .postpone
    }

    // MARK: - Block tree

    nonisolated public struct OneRepMaxSnapshot: Codable, Equatable, Sendable {
        public var id: UUID
        public var effectiveDate: Date
        /// Rows as in `columns.oneRepMaxValues`.
        public var values: [[Cell]]
    }

    nonisolated public struct Block: Codable, Equatable, Sendable {
        public var id: UUID
        public var name: String
        public var startDate: Date
        public var createdAt: Date
        public var status: InterchangeExport.BlockStatus
        /// Only present (true) for an archived block.
        public var archived: Bool?
        /// Issue #524: only present (true) on the hidden container for free rides from the Ride tab
        /// (`InterchangeExport.Block.holdsFreeRides`); it is no training block.
        public var holdsFreeRides: Bool?
        /// Calendar weekday components, 1 = Sunday … 7 = Saturday.
        public var trainingWeekdays: [Int]
        /// Exercise id → frozen block 1RM in kg; absent when none.
        public var plannedOneRepMaxes: [String: Double]?
        public var cycles: [Cycle]
    }

    nonisolated public struct Cycle: Codable, Equatable, Sendable {
        public var id: UUID
        public var name: String
        public var iterations: Int
        public var isRoot: Bool
        public var generatedFromCycleId: UUID?
        public var progression: InterchangeExport.Progression
        public var accessoryProgression: InterchangeExport.Progression
        public var rideScalePercent: Int?
        public var deload: Bool?
        public var days: [Day]
    }

    nonisolated public struct Day: Codable, Equatable, Sendable {
        public var id: UUID
        public var date: Date
        public var iteration: Int
        /// `"strength"` or `"cycling"`; readers must tolerate values they don't know.
        public var type: String
        public var status: TrainingDayStatus
        public var note: String?
        public var startedAt: Date?
        /// Reference for the logged sets' `t` when the day has no `startedAt`.
        public var logTimeBase: Date?
        public var durationSeconds: Double?
        public var timeToFirstSetSeconds: Double?
        public var averageSetGapSeconds: Double?
        public var setGapSampleCount: Int?
        public var tonnageKg: Double?
        public var exercises: [Slot]?
        /// A ride's plan and result, without the raw `samples`.
        public var cycling: InterchangeCyclingSession?
        /// Issue #518: `InterchangeDayChecksum` of the day, echoed back by a week plan.
        public var checksum: String?
        /// Issue #942: the planned start time, `"HH:mm"`, of a planned day that has one.
        public var startTime: String?
        /// Issue #1091: on a strength day with logged sets, whether its ratings are per set (logged
        /// in the app) or one per row of equal sets (an imported record or a scanned weekly sheet,
        /// `SetPosition.isRatedPerSet`); absent elsewhere and in older exports.
        public var ratedPerSet: Bool?
    }

    nonisolated public struct Slot: Codable, Equatable, Sendable {
        /// Library id; absent when the exercise was deleted (then `name` is set).
        public var exerciseId: UUID?
        /// The substitute actually performed, when it differs from `exerciseId`.
        public var loggedExerciseId: UUID?
        public var name: String?
        public var status: PlannedExerciseStatus
        public var note: String?
        /// Rows as in `columns.plannedSets`.
        public var plan: [[Cell]]
        /// Rows as in `columns.loggedSets`; absent when nothing was logged.
        public var log: [[Cell]]?
        /// The athlete's answer to the day-form suggestion, `accepted` or `dismissed`; absent while
        /// unanswered (`InterchangeExport.ExerciseSlot.dailyForm`).
        public var dailyForm: String?
    }

    /// One table cell: a number, a string or `null`. Flags are 0/1.
    nonisolated public enum Cell: Codable, Equatable, Sendable {
        case int(Int)
        case double(Double)
        case string(String)
        case null

        /// A whole number as `.int`, otherwise rounded to three decimals; non-finite → `.null`.
        public static func number(_ value: Double?) -> Cell {
            guard let value, value.isFinite else { return .null }
            let rounded = (value * 1000).rounded() / 1000
            if rounded == rounded.rounded(), abs(rounded) < Double(Int.max) { return .int(Int(rounded)) }
            return .double(rounded)
        }

        public static func flag(_ value: Bool) -> Cell { .int(value ? 1 : 0) }

        public static func uuid(_ value: UUID?) -> Cell { value.map { .string($0.uuidString) } ?? .null }

        public static func text(_ value: String?) -> Cell { value.map { .string($0) } ?? .null }

        public init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() {
                self = .null
            } else if let int = try? container.decode(Int.self) {
                self = .int(int)
            } else if let double = try? container.decode(Double.self) {
                self = .double(double)
            } else {
                self = .string(try container.decode(String.self))
            }
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .int(let value): try container.encode(value)
            case .double(let value): try container.encode(value)
            case .string(let value): try container.encode(value)
            case .null: try container.encodeNil()
            }
        }
    }
}

// MARK: - README

nonisolated extension InterchangeCompactExport {
    /// `README.txt` in the exchange folder: what each file holds (issue #507).
    public static let readme = """
        Capybara – exchange with Claude (format capybara.export version 2)

        What lies where:
          Export/          written by Capybara, read by Claude. Don't change by hand.
          Plans/           Claude puts finished plans here (<name>.capyplan).
            Imported/      plans Capybara has taken over.
            Rejected/      rejected plans, next to each <file>.errors.txt with the reasons.
          Athletes/<Name>/ one coached athlete, again with Export/ and Plans/ inside.
          FIT/             copies of the FIT files sent to Strava (four weeks).
          Claude Desktop/  the Capybara extension for Claude Desktop and its guide.
          Coach/           coach-notes.json: the notebook Claude keeps and Capybara shows.

        Export/capybara-context.json
          Everything for planning, compact: profile, current 1RMs, exercise library, interval
          templates, running and planned blocks, and the last finished block in full.
          Claude reads this file to plan. On the iPhone this is the file that is shared.

        Export/capybara-history.json
          The whole history (all blocks, all 1RM values), compact, without raw ride data.
          For analysis with code. Written when the app is left and on "Export now".

        Imported activities (Strava archive, bike computer): table "activities" with key figures
          per activity, without data streams; the last 8 weeks in the context file, all of them in
          the history. Sessions ridden in Capybara are not in it but with their blocks.

        Training load (object "trainingLoad"): one shared load for strength and bike per session,
          plus fitness, fatigue and form per week and a comparison per block. The calculation
          rules are under "rules".

        Focus (object "focus"): what counts right now, a position with goal and floor and weekly
          targets per main lift and for the bike, plus now and best per exercise and the last 12
          weeks. "now" of a main lift is the app's running 1RM estimate, "nowBand" its spread
          (± kg), "recent" the best value of the last six weeks, "best" the highest level of the
          estimate. For the bike, "now" is the FTP estimate from heart rate as a 20-minute value
          (FTP ÷ 0.95) with "nowBand" (± W), otherwise the best 20 minutes of the last six weeks;
          "recent" and the blocks' "best20minW" only show what was ridden, not the form. Watts per
          heartbeat of the same session scatter by about 2.4 % per ride; only from 6 % (two rides)
          or 4 % (mean of two each) is that more than the form of the day.
          Claude sets it as a plan with "kind": "focus", the app takes it over after a preview.

        FTP estimate ("profile.thresholdEstimate"): what the rides show about the FTP without a
          test, as a value with a range ("watts", "low", "high"), from heart rate at steady power
          and the best 20 minutes ("floorWatts"). The entered FTP doesn't change it.
          "carriedFrom": carried forward for up to two years without a clear line; after 90 days
          "heartRateWatts" drops by 0.5 % per week (at most 10 % in the first year), the range
          grows each week.

        Load curve ("profile.loadCurves"): per main lift, how far long sets deviate from the RPE
          chart, learned from all sets from RPE 7 up. From 20 measured days ("personal") the app
          calculates plan weights and e1RM with it; the 1RM is then a true single.

        Learned factors ("profile.learnedFactors"): per variation, which factor its sets show
          against the running estimate of the base exercise; "proposed" when the app suggests a
          new one.

        Weekly series ("weeklySeries") and training load per week and block: the last 26 weeks in
          the context file, everything older than 8 weeks in the history.

        Both files carry "generation" and "exportedAt". "historyGeneration" in the context file
        names the matching history, "historyCurrent" says whether it is up to date.
        Tables (sets, exercises, 1RMs) are rows; the column names are in "columns".

        Plans from Claude: put <name>.capyplan into Plans/ (format capybara.plan version 1).
        Imported plans end up in Plans/Imported/, rejected ones in Plans/Rejected/.

        Coached athletes: one subfolder Athletes/<Name>/ each, with Export/ and Plans/. A plan for
        a coached athlete belongs in that athlete's Plans/ and carries "athleteId" = profile.id
        from that athlete's context file. Plans in the main Plans/ are for your own profile.

        Claude Desktop/ (main folder only): the Capybara extension for Claude Desktop on the Mac
          (capybara.mcpb) and the planning guide, matching the installed app. When a new version
          arrives, double-click capybara.mcpb on the Mac and choose "Install".
          version.txt names the version.

        Description: docs/interchange/export-v2.md in the Capybara repository.
        """

    /// Issue #579: the README of a coached athlete's folder `Athletes/<name>/`.
    public static func readme(coachedAthlete name: String, id: UUID) -> String {
        """
        Capybara – coached athlete: \(name)

        This folder belongs to \(name) (profile.id \(id.uuidString)), not to your own profile.
        A plan for \(name) goes into Plans/ here and carries "athleteId": "\(id.uuidString)".
        The app rejects plans without it or for someone else.

        """ + readme
    }
}
