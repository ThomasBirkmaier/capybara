import CapybaraTraining
import Foundation

/// The tools the server offers Claude (issue #524): their names, descriptions and input schemas,
/// and the dispatch from a `tools/call` to `ExchangeQueries`, `ExchangeStatus` and `PlanTools`.
/// Issue #579: every tool takes an optional `athlete` (`list_athletes`) and then reads and writes
/// that coached athlete's folder `Athletes/<folder>/` instead of the own one.
public struct CapybaraTools {
    public struct Tool {
        public var name: String
        public var description: String
        public var inputSchema: JSONValue
    }

    public let folder: ExchangeFolder
    public let calendar: Calendar
    /// Issue #620: the planning guide and format docs packed with the extension.
    public let guides: GuideLibrary
    /// Issue #649: the plans checked so far, by id.
    public let drafts: PlanDrafts
    /// The clock plan validation uses; injectable for tests.
    public var now: () -> Date = { Date() }

    /// Issue #649: the default range of `weekly_series` and `training_load` (16 weeks).
    public static let defaultSeriesDays = 112

    public init(
        folder: ExchangeFolder, calendar: Calendar = .current, guides: GuideLibrary = GuideLibrary(folder: nil),
        drafts: PlanDrafts = PlanDrafts()
    ) {
        self.folder = folder
        self.calendar = calendar
        self.guides = guides
        self.drafts = drafts
    }

    // MARK: - Definitions

    public static let tools: [Tool] = dataTools + rideTools + notebookTools

    private static let dataTools: [Tool] = [
        Tool(
            name: "planning_guide",
            description: """
                The athlete's current planning and coaching guide for Capybara (German), packed with this \
                extension. Without arguments: the core (role, tools, notebook, basic rules). Call that first \
                in every conversation and follow it; it replaces older guides in the project. With topic: the \
                rules for one task, read once before starting it.
                """,
            inputSchema: .object([
                "type": "object",
                "properties": .object([
                    "topic": .object([
                        "type": "string",
                        "enum": .array(GuideLibrary.topics.map(JSONValue.string)),
                        "description": """
                            block (plan a block), methods (which kind of block suits which goal), concurrent \
                            (strength and bike in one week), injury \
                            (complaints, illness, breaks, coming back), week (lay out the coming week), review \
                            (evaluate a block), coach (review a session, look back on the week), history (old \
                            records), log (scanned weekly sheet).
                            """
                    ])
                ]),
                "required": [],
                "additionalProperties": false
            ])
        ),
        Tool(
            name: "format_doc",
            description: """
                One format description the guide refers to, as Markdown. plan-v1 is the capybara.plan file: \
                pass the section the task needs (block, week, history, log, focus, revision or example), as the \
                guide says. \
                export-v2 and export-v1 describe the export files, needed only to read them without this server.
                """,
            inputSchema: .object([
                "type": "object",
                "properties": .object([
                    "name": .object([
                        "type": "string",
                        "enum": .array(GuideLibrary.formatDocs.map(JSONValue.string)),
                        "description": "plan-v1, export-v2 or export-v1."
                    ]),
                    "section": .object([
                        "type": "string",
                        "enum": .array(GuideLibrary.planSections.map { JSONValue.string($0.name) }),
                        "description": """
                            plan-v1 only: block (block plan with rides), week (week plan), history (past \
                            training), log (weekly sheet), focus (the athlete's focus), revision (changing the \
                            open days of an open block), example (an annotated block plan). Default: all.
                            """
                    ]),
                    "skipShared": property("boolean", """
                        With section: leave out the parts it shares with section block (Ground rules, \
                        Structure), when that was read before in this conversation.
                        """)
                ]),
                "required": ["name"],
                "additionalProperties": false
            ])
        ),
        Tool(
            name: "export_status",
            description: """
                How fresh the Capybara export is (exportedAt of the context and history files), which plans \
                wait in the folder, were imported or were rejected (the newest five each, the newest rejected one \
                with the app's error report), and attention: what a coach would bring up now, computed from the \
                export and the notebook (missing focus, complaints due for a re-check, sessions off their plan, \
                long gaps, decisions not in a plan, how the athlete feels not asked lately), and extension: the \
                running extension's version and what it changed. Call this first.
                """,
            inputSchema: schema([:])
        ),
        Tool(
            name: "list_athletes",
            description: """
                The athletes in the exchange folder: the own profile and every coached athlete the user plans \
                for, with name, id and folder. Pass "athlete" to the other tools to work with a coached athlete.
                """,
            inputSchema: .object([
                "type": "object", "properties": .object([:]), "required": [], "additionalProperties": false
            ])
        ),
        Tool(
            name: "profile",
            description: """
                Everything about the athlete a plan starts from: power profile (FTP, MAP, max heart rate, test \
                date, and the app's running FTP estimate with its range from the heart rate at steady power), \
                current 1RMs, the app's running 1RM estimate per main lift with its spread (what the \
                athlete lifts right now going by every rated set), the learned load curve per main lift \
                (loadCurves: long sets against the chart, fatigue per set and how much the RPE rises per set \
                at the same weight, read with loadCurvesHint), the categories for new exercises, the \
                running, planned and last closed block with id and trainingWeekdays, the typical session \
                (median length, time to the first set, \
                gap between sets, sets) and the recent rides' bests. Call it with export_status at the start.
                """,
            inputSchema: schema([:])
        ),
        Tool(
            name: "focus",
            description: """
                The athlete's focus (issue #658) and where they stand against it: the newest focus (current, with \
                from and begun when it begins on a later day, and then inForce, the one in force until then); \
                per main lift and the bike \
                its stance (build, maintain, limited), note, goal and floor next to the current and best value \
                (a lift's current value is its running 1RM estimate, nowBand its spread in kg); \
                the weekly goals with how many of the last 12 weeks met them; every main lift's and the bike's \
                figures and the last 12 weeks' ride hours, rides and strength sessions. Call it before every \
                block plan and plan within the focus. Without one, propose a focus from the figures; save a \
                focus only after the athlete's go.
                """,
            inputSchema: schema([:])
        ),
        Tool(
            name: "week_details",
            description: """
                One week of a block with what a week plan, a revision or a weekly sheet needs: blockId, weekId, \
                sheetCode and \
                per day dayId, checksum, date, startTime (HH:mm, when planned), status, sheetDay (n-th strength \
                day), timing, the exercises in short and the ride with its highest target in watts (targetW) \
                and the last ride of the same workout before it (lastRidden [date, W], changePercent, jump \
                above 3 %); since #1071 the two days before and after the week from any block with imported \
                activities (around), free rides and imported activities inside it (otherThisWeek) and the \
                sessions skipped or still open in the seven days before it (missedBefore), each with kind, \
                status, RPE, minutes, load and legs. Days go by date; a day whose time has come carries its \
                RPE, load and findings, and totals sum up the week (done, skipped, missed, sets, minutes, \
                load): call this first to review a week. Default: the running block and the week the app \
                shows as current.
                """,
            inputSchema: schema([
                "block": property("string", "Block name (or part of it), id, or the block part of a sheet code."),
                "week": property("string", """
                    Week id, name, 1-based number (2 or W2), a date in it (yyyy-MM-dd), or current, next, previous.
                    """)
            ])
        ),
        Tool(
            name: "ride_templates",
            description: """
                The interval library for ride days: id, name, category, minutes, segment count and basedOn as \
                a table. Pass id for one template's segments (relative targets). A block plan or revision may \
                add missing templates under rideTemplates (plan-v1, section block); basedOn keeps a variant \
                comparable with its base.
                """,
            inputSchema: schema([
                "id": property("string", "One template's id."),
                "category": property(
                    "string",
                    "Only this category: endurance, sweetSpot, threshold, vo2max, anaerobic, sprint, test, custom."
                )
            ])
        ),
        Tool(
            name: "list_exercises",
            description: """
                The exercise library as a table: id, name, kind, target, load, category, muscles (share in \
                percent), systemic load per hard set (0.05 lateral raise … 1.0 squat), base exercise, 1RM factor \
                and current 1RM. Without a filter only the main lifts and the \
                exercises of the recent and planned blocks; search with query, category, kind or muscle, or pass \
                all. Search here before every new exercise: the library likely has it under an English name.
                """,
            inputSchema: schema([
                "query": property(
                    "string", "Part of the exercise name or its words in any order, case-insensitive (English names)."
                ),
                "muscle": property(
                    "string",
                    """
                    Only exercises training this muscle group (at least 15 %), most first: chest, shoulders, triceps, \
                    biceps, forearms, lats_upper_back, lower_back_erectors, traps_neck, core, quads, hamstrings, \
                    glutes, calves.
                    """
                ),
                "category": property("string", "Only this category (a name from profile's categories)."),
                "kind": property(
                    "string", "Only this kind: main_lift, variation, accessory, warm_up, mobility, stretch, rehab."
                ),
                "all": property("boolean", "The whole library (default false).")
            ])
        ),
        Tool(
            name: "exercise_history",
            description: """
                Every day an exercise was planned or logged in a date range (default: the last 6 weeks up to \
                today; pass a later to for the days still planned, their sets carry plannedKg), oldest first: \
                planned sets (with the weight the app planned), logged sets with the app's e1RM per reliable \
                set (RPE ≥ 7, 1–8 reps, loaded exercises), the sets of it before each that day and the \
                reading with them (measuredKg), whether the day was rated per set, the day-form answer and \
                the day's best e1RM; the best over the range counts only days it was done itself, not a \
                substitute's. Reads the whole history, so it reaches back to the first block.
                """,
            inputSchema: schema([
                "exercise": property("string", "Exercise name (or a unique part of it) or id."),
                "from": property("string", "First day, yyyy-MM-dd."),
                "to": property("string", "Last day, yyyy-MM-dd; default today, may lie ahead for planned days.")
            ], required: ["exercise"])
        ),
        Tool(
            name: "weekly_series",
            description: """
                One row per week across all blocks, the same numbers as the app's Statistics: per main lift \
                the week's best e1RM, hard sets (done and planned), first-set/planned RPE and the running 1RM \
                estimate after the week's last measured day with its band (estimateKg, estimateBand: read \
                progress from these, a single day's form varies more); for rides count, minutes, kJ and \
                average power; per week the hard sets per muscle (direct muscles 1, others with a share of at \
                least 15 % 0.5) and the systemic load (Σ exercise load × RPE weight), done and planned. \
                Tables: liftColumns once, then per lift one array per week; flags (deload) are 0/1. Default \
                range: the last 16 weeks; pass from for older weeks (the answer counts what it left out).
                """,
            inputSchema: schema([
                "exercise": property("string", "Only this main lift (name or id)."),
                "from": property("string", "First week start, yyyy-MM-dd."),
                "to": property("string", "Last week start, yyyy-MM-dd."),
                "includeRides": property("boolean", "Include the ride weeks (default true; ignored with exercise)."),
                "includeMuscles": property(
                    "boolean", "Include hard sets per muscle and systemic load (default true; ignored with exercise)."
                )
            ])
        ),
        Tool(
            name: "training_load",
            description: """
                One training load for strength and bike (issue #594), the same numbers as the app's Progress \
                tab: per week strength, ride and total load, sessions, ride minutes and the fitness (42 d), \
                fatigue (7 d) and form curve; totals over the range; every block compared (ride hours and load \
                per week, strength load per week, best 5- and 20-min power) for the blocks in the range. Tables \
                (columns, rows; flags such as imported are 0/1). Form measures load, not readiness. Default \
                range: the last 16 weeks; pass from for more.
                """,
            inputSchema: schema([
                "from": property("string", "First week start, yyyy-MM-dd."),
                "to": property("string", "Last week start, yyyy-MM-dd."),
                "includeSessions": property("boolean", "Also list each session's load (default false).")
            ])
        ),
        Tool(
            name: "list_activities",
            description: """
                Imported activities (Strava archive, bike computer; issue #592) in a date range (default: the \
                last 8 weeks), oldest first: sport, name, description, moving and elapsed time, distance, \
                climbing, average and max power and heart rate, cadence, energy; plus totals per sport. Rides \
                trained in Capybara are not included (block_review, weekly_series).
                """,
            inputSchema: schema([
                "sport": property("string", """
                    Only this sport: ride, indoorRide, run, walk, hike, swim, strength, other, or cycling for \
                    both kinds of ride.
                    """),
                "from": property("string", "First day, yyyy-MM-dd."),
                "to": property("string", "Last day, yyyy-MM-dd; default today.")
            ])
        ),
        Tool(
            name: "list_blocks",
            description: "Every block, oldest first, with id, status, dates, weeks and days done or skipped.",
            inputSchema: schema([:])
        ),
        Tool(
            name: "block_review",
            description: """
                Call this first to review a block. Plan against what was done: per week days (missed, \
                dropped), sets and the RPE against the plan, per exercise planned vs performed sets, mean \
                planned vs logged RPE of the sets done and their mean delta, tonnage, session length, rides \
                (imported ones too), missed sessions by weekday and day notes. A \
                main lift's change is "estimate": the running 1RM estimate (± band) after its first and last \
                measured day of the block, as on the app's block page; the weekly best e1RMs only beside it. \
                For a variation also its 1RM factor next to the observed one (mean weekly best e1RM / base \
                1RM), the basis for a plan's exerciseAdjustments. Default: the running block, else the last \
                started one. For the running block or the default also "readiness": the signs for a deload \
                as figures (estimate now vs 3 weeks ago, first-set RPE minus plan, form, missed sessions).
                """,
            inputSchema: schema(["block": property("string", "Block name (or part of it) or id.")])
        ),
        Tool(
            name: "session_review",
            description: """
                Call this first when the athlete asks how a session went or to review one: everything for \
                it in one call. Per exercise sets planned and done, the RPE against the plan, the day's best \
                e1RM, the running estimate before and after the day, a record, the day-form answer, the last \
                time and the note; every set (sets) with planned and lifted kg, RPE and its delta, the sets \
                before it, e1RM and rest; length against the usual session; for a ride time in target, the \
                target against the last time, the athlete's turn-down, heart-rate brake, load, strength \
                before, RPE and note. Around it: the other session that day (sameDay), the 72 hours before \
                (imports too), the next sessions, the journal around the day and open complaints; findings \
                and dataNotes (what the data can't say). Default: the newest session that began.
                """,
            inputSchema: schema(["day": property("string", "The day's id or date (yyyy-MM-dd).")])
        ),
        planDaysTool,
        Tool(
            name: "compare_blocks",
            description: """
                Every block that has begun side by side, oldest first (issue #1074): mean reps of the main \
                lifts and variations (the kind of block), mean planned and logged RPE, strength sessions done, \
                planned and skipped, ride hours per week; per block and main lift hard sets per week (deload \
                weeks left out) and the running 1RM estimate at start and end with its band. Tables \
                (columns once, rows as arrays). Use it before planning to see what earlier blocks did.
                """,
            inputSchema: schema(["from": property("string", "Only blocks starting on or after, yyyy-MM-dd.")])
        ),
        Tool(
            name: "validate_plan",
            description: """
                Checks a capybara.plan (block plan, week plan with "kind": "week", past training with \
                "kind": "history", the sets of a hand-filled weekly sheet with "kind": "log", or a revision of \
                an open block with "kind": "revision") with exactly the rules of the app's import, \
                against the library and blocks of the latest export. Returns every error and warning at once and a \
                draft id: fix findings with patch_plan and save with \
                save_plan by that id, never by sending the plan again. Writes nothing into the folder. \
                summary.replaces names the block a block plan replaces ("replacesBlockId", only while that \
                block hasn't begun) or that the app offers to update instead. summary.rides lists every ride \
                the plan writes with its target in watts and the last ride of the same workout: read it \
                before saving. summary.context gives the numbers around the plan (weeks with hard and free \
                days and load against the last four, each day's minutes and load, heavy legs next to a hard \
                ride, main-lift sets in kg): show them in the proposal. With draft instead of plan it checks \
                a draft again and gives the whole summary.
                """,
            inputSchema: schema([
                "plan": planProperty,
                "draft": property("string", "A draft id from validate_plan, patch_plan or load_block, instead of plan.")
            ])
        ),
        patchPlanTool,
        showDraftTool,
        loadBlockTool,
        Tool(
            name: "save_plan",
            description: """
                Validates a plan once more and, only when it has no errors, saves it as <name>.capyplan in \
                Plans/ of the exchange folder, where Capybara offers it for import. Pass the draft id from \
                validate_plan or patch_plan (plan only without a draft). Never overwrites a file. Only call \
                this after the athlete said go.
                """,
            inputSchema: schema([
                "draft": property("string", "The draft id from validate_plan or patch_plan."),
                "plan": planProperty,
                "fileName": property(
                    "string",
                    "File name without extension; default: the block name (history: its first day; "
                        + "log: block and week)."
                )
            ])
        )
    ]

    private static let planProperty: JSONValue = .object([
        "type": ["object", "string"],
        "description": "The plan as a JSON object (or as JSON text), format capybara.plan version 1."
    ])

    static func property(_ type: String, _ description: String) -> JSONValue {
        .object(["type": .string(type), "description": .string(description)])
    }

    /// Issue #579: which athlete a tool works with.
    private static let athleteProperty = property("string", """
        A coached athlete (name or id from list_athletes). Default: the own profile; for validate_plan and \
        save_plan the athlete the plan's athleteId names.
        """)

    /// Every tool's input schema, with the optional `athlete` (issue #579).
    static func schema(_ properties: [String: JSONValue], required: [String] = []) -> JSONValue {
        var properties = properties
        properties["athlete"] = athleteProperty
        return .object([
            "type": "object",
            "properties": .object(properties),
            "required": .array(required.map(JSONValue.string)),
            "additionalProperties": false
        ])
    }
}

// MARK: - Calls

extension CapybaraTools {
    /// Runs one tool. Bad arguments and unreadable files throw an `ExchangeError` for Claude.
    public func call(_ name: String, arguments given: JSONValue) throws(ExchangeError) -> JSONValue {
        let arguments = try Self.checkedArguments(given, for: name)
        let athletes = ExchangeAthletes(root: folder)
        let athlete = arguments["athlete"]?.stringValue
        switch name {
        case "planning_guide", "format_doc":
            return .string(try guideTool(name, arguments: arguments))
        case "export_status":
            let target = try athletes.resolve(athlete)
            return try exportStatus(target)
        case "list_athletes":
            return try athletes.list()
        case "profile", "focus", "week_details", "ride_templates", "list_exercises":
            return try planningTool(name, arguments: arguments, in: athletes.resolve(athlete))
        case "coach_notes", "update_coach_notes":
            return try notesTool(name, arguments: arguments, in: athletes.resolve(athlete))
        case "exercise_history", "weekly_series", "training_load":
            return try seriesTool(name, arguments: arguments, in: athletes.resolve(athlete))
        case "list_activities", "ride_history":
            return try rideTool(name, arguments: arguments, in: athletes.resolve(athlete))
        case "list_blocks", "block_review", "compare_blocks", "session_review", "plan_days":
            return try blockTool(name, arguments: arguments, in: athletes.resolve(athlete))
        case "validate_plan", "patch_plan", "save_plan", "show_draft", "load_block":
            return try planTool(name, arguments: arguments, athletes: athletes, athlete: athlete)
        default:
            throw ExchangeError("Unknown tool \(name).")
        }
    }

    /// `export_status` with `attention` (issue #1072), computed from the export it reads and the
    /// athlete's notebook.
    private func exportStatus(_ target: ExchangeFolder) throws(ExchangeError) -> JSONValue {
        let notebook = notebook(in: target)
        let waiting = waitingExtensionVersion()
        let clock = now()
        let status = try ExchangeStatus(folder: target).status(
            coachedAthletes: target === folder ? folder.athleteFolderNames() : []
        ) { data in
            ExchangeQueries(data: data, calendar: calendar, now: clock)
                .attention(notebook: notebook, waitingExtension: waiting)
        }
        // Issue #1140: which extension answers, and what its version changed.
        guard case .object(var members) = status else { return status }
        members["extension"] = .object([
            "version": .string(MCPServer.version), "changes": .string(MCPServer.changes)
        ])
        return .object(members)
    }

    /// `list_activities` (issue #592) and `ride_history` (issue #873): imported activities and the
    /// rides of one unit.
    private func rideTool(
        _ name: String, arguments: JSONValue, in target: ExchangeFolder
    ) throws(ExchangeError) -> JSONValue {
        if name == "ride_history" { return try rideHistory(arguments, in: target) }
        let queries = try makeQueries(target)
        let range = try queries.range(
            from: arguments["from"]?.stringValue, to: arguments["to"]?.stringValue,
            defaultDays: InterchangeCompactExport.contextActivityDays
        )
        return try queries.activities(sport: arguments["sport"]?.stringValue, in: range)
    }

    /// `planning_guide` and `format_doc` (issue #620): the Markdown packed with the extension.
    private func guideTool(_ name: String, arguments: JSONValue) throws(ExchangeError) -> String {
        if name == "planning_guide" {
            if let topic = arguments["topic"], !topic.isNull {
                guard let name = topic.stringValue else { throw ExchangeError("\"topic\" must be a text.") }
                return try guides.topic(name)
            }
            return try guides.guide(version: MCPServer.version, waitingVersion: waitingExtensionVersion())
        }
        return try guides.formatDoc(
            arguments["name"]?.stringValue, section: arguments["section"]?.stringValue,
            skipShared: arguments["skipShared"]?.boolValue == true
        )
    }

    /// Issue #620: the version of the extension the app left in `Claude Desktop/` of the exchange
    /// folder, when it should replace this one: stamp against stamp, never a downgrade (review M2).
    private func waitingExtensionVersion() -> String? {
        guard let waiting = folder.waitingExtensionStamp(),
              InterchangeClaudeExtension.offersUpdate(
                  runningVersion: MCPServer.version, runningStamp: guides.packedStamp(), waitingStamp: waiting
              ) else { return nil }
        return InterchangeClaudeExtension.version(ofStamp: waiting)
    }

    /// `coach_notes` and `update_coach_notes` (issue #662): the athlete's notebook.
    private func notesTool(
        _ name: String, arguments: JSONValue, in target: ExchangeFolder
    ) throws(ExchangeError) -> JSONValue {
        let notes = CoachNotesTools(folder: target, calendar: calendar)
        if name == "coach_notes" { return try notes.read(arguments, now: now()) }
        return try notes.update(arguments["changes"], now: now())
    }

    /// `profile`, `week_details` and `ride_templates` (issue #649), `focus` (issue #658) and
    /// `list_exercises`.
    private func planningTool(
        _ name: String, arguments: JSONValue, in target: ExchangeFolder
    ) throws(ExchangeError) -> JSONValue {
        let queries = try makeQueries(target)
        switch name {
        case "profile":
            return queries.profile()
        case "focus":
            return queries.focus()
        case "week_details":
            return try queries.weekDetails(
                queries.resolveBlock(arguments["block"]?.stringValue), week: arguments["week"]?.stringValue,
                notebook: notebook(in: target)
            )
        case "ride_templates":
            return try queries.rideTemplates(
                id: arguments["id"]?.stringValue, category: arguments["category"]?.stringValue
            )
        default:
            return queries.exercises(
                matching: arguments["query"]?.stringValue, category: arguments["category"]?.stringValue,
                kind: arguments["kind"]?.stringValue, muscle: arguments["muscle"]?.stringValue,
                all: arguments["all"]?.boolValue ?? false
            )
        }
    }

    private func makeQueries(_ target: ExchangeFolder) throws(ExchangeError) -> ExchangeQueries {
        ExchangeQueries(data: try target.load(), calendar: calendar, now: now())
    }

    private func exerciseHistory(_ arguments: JSONValue, in target: ExchangeFolder) throws(ExchangeError) -> JSONValue {
        guard let name = arguments["exercise"]?.stringValue else { throw ExchangeError("\"exercise\" is required.") }
        let queries = try makeQueries(target)
        let exercise = try queries.resolveExercise(name)
        let range = try queries.range(
            from: arguments["from"]?.stringValue, to: arguments["to"]?.stringValue, defaultDays: 42
        )
        return queries.exerciseHistory(exercise, in: range)
    }

    /// `exercise_history`, and `weekly_series` and `training_load`, both per week over a range of dates.
    private func seriesTool(
        _ name: String, arguments: JSONValue, in target: ExchangeFolder
    ) throws(ExchangeError) -> JSONValue {
        if name == "exercise_history" { return try exerciseHistory(arguments, in: target) }
        if name == "weekly_series" { return try weeklySeries(arguments, in: target) }
        let queries = try makeQueries(target)
        let range = try seriesRange(arguments, queries: queries)
        return queries.trainingLoad(in: range, includeSessions: arguments["includeSessions"]?.boolValue ?? false)
    }

    private func weeklySeries(_ arguments: JSONValue, in target: ExchangeFolder) throws(ExchangeError) -> JSONValue {
        let queries = try makeQueries(target)
        var exercise: ExchangeData.Exercise?
        if let name = arguments["exercise"]?.stringValue, !name.isEmpty {
            exercise = try queries.resolveExercise(name)
        }
        let range = try seriesRange(arguments, queries: queries)
        return queries.weeklySeries(
            exercise: exercise, in: range, includeRides: arguments["includeRides"]?.boolValue ?? true,
            includeMuscles: arguments["includeMuscles"]?.boolValue ?? true
        )
    }
}
