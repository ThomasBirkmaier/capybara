import CapybaraTraining
import Foundation

/// `validate_plan`, `patch_plan` and `save_plan` on drafts (issue #649), and since #1140
/// `show_draft`: a day named by its date or id, every failing change at once, the summary cut to
/// what a patch touched, and a loaded revision checked and saved as only the days that differ.
extension CapybaraTools {

    static let patchPlanTool = Tool(
        name: "patch_plan",
        description: """
            Changes a draft from validate_plan or load_block at a few places and checks it again: each \
            change is a JSON Pointer path (e.g. /weeks/2/days/0/exercises/1/sets/3/rpe) with op set \
            (default; "-" appends to an array), insert (into an array before the index) or remove. Name a \
            day by date (with sessionType when two lie on it) or a revision's dayId instead of its index; \
            path is then relative to that day ("" the whole day, /note, /exercises/0/sets/1/rpe). Every \
            failing change is named at once and then nothing changes. Returns the new verdict, its summary \
            cut to the touched days (fullSummary for all), and the new draft id.
            """,
        inputSchema: schema([
            "draft": property("string", "The draft id from validate_plan, load_block or an earlier patch_plan."),
            "changes": .object([
                "type": "array",
                "description": "The changes, applied in order.",
                "items": .object([
                    "type": "object",
                    "properties": .object([
                        "path": property("string", "JSON Pointer into the plan, or into the day date or dayId names."),
                        "op": .object(["type": "string", "enum": ["set", "insert", "remove"]]),
                        "value": .object(["description": "The new value (any JSON); not for remove."]),
                        "date": property("string", "The day of this date, yyyy-MM-dd; path is then relative to it."),
                        "sessionType": .object([
                            "type": "string", "enum": ["strength", "cycling"],
                            "description": "With date: which of two days on it."
                        ]),
                        "dayId": property("string", "A revision's day by its id; path is then relative to it.")
                    ]),
                    "required": ["path"]
                ])
            ]),
            "fullSummary": property("boolean", "The whole summary instead of the touched days'. Default false.")
        ], required: ["draft", "changes"])
    )

    static let showDraftTool = Tool(
        name: "show_draft",
        description: """
            Shows a draft from validate_plan, patch_plan or load_block without checking it. Without more: an \
            overview, each day with its path, date, kind and name (a loaded revision also says which days \
            changed). date (with sessionType when two lie on it) or dayId: that day as JSON with its path; \
            path: the value there; full: the whole plan. effective: what save_plan would save of a loaded \
            revision (only the days that differ).
            """,
        inputSchema: schema([
            "draft": property("string", "The draft id."),
            "date": property("string", "The day of this date, yyyy-MM-dd."),
            "sessionType": .object([
                "type": "string", "enum": ["strength", "cycling"], "description": "With date: which of two days on it."
            ]),
            "dayId": property("string", "A revision's day by its id."),
            "path": property("string", "A JSON Pointer into the plan."),
            "full": property("boolean", "The whole plan."),
            "effective": property("boolean", "A loaded revision as it would be saved.")
        ], required: ["draft"])
    )

    /// What a plan tool works on: the working plan, a loaded revision's baseline, and for
    /// `patch_plan` what the patch touched.
    struct PlanInput {
        var working: Data
        var baseline: [String: JSONValue]?
        var patch: DraftPatch.Result?
    }

    /// `validate_plan`, `patch_plan` and `save_plan`: all resolve the athlete from the plan itself
    /// (`show_draft` and `load_block` go on to their own). Issue #649: the first two store the checked plan as a draft and answer with its id. Since
    /// #1140 they check (and `save_plan` saves) the draft's effective plan, and `patch_plan` cuts the
    /// summary to the touched days unless `fullSummary`.
    func planTool(
        _ name: String, arguments: JSONValue, athletes: ExchangeAthletes, athlete: String?
    ) throws(ExchangeError) -> JSONValue {
        if name == "show_draft" { return try showDraft(arguments, athletes: athletes, athlete: athlete) }
        if name == "load_block" { return try loadBlock(arguments, athletes: athletes, athlete: athlete) }
        let input = try planInput(name, arguments, athletes: athletes, athlete: athlete)
        let effective = PlanDrafts.effectivePlan(PlanDrafts.Draft(plan: input.working, baseline: input.baseline))
        let target = try athletes.resolve(athlete, planAthleteID: InterchangeAthlete.peekAthleteID(in: effective))
        let tools = PlanTools(folder: target, calendar: calendar)
        if name == "save_plan" {
            return try tools.save(effective, fileName: arguments["fileName"]?.stringValue, now: now())
        }
        let verdict = try tools.validate(effective, now: now())
        guard case .object(var members) = verdict.value else { return verdict.value }
        members["draft"] = .string(drafts.store(input.working, baseline: input.baseline))
        members["next"] = .string(verdict.isValid
            ? "Valid. After the athlete's go: save_plan with this draft id."
            : "Fix every error with patch_plan on this draft id (only the changed values), then check again.")
        if let patch = input.patch, let dates = patch.dates, arguments["fullSummary"]?.boolValue != true,
           let summary = members["summary"] {
            let scope = PlanTools.SummaryScope(dates: dates, weekNames: patch.weekNames, calendar: calendar)
            members["summary"] = PlanTools.scoped(summary, to: scope)
            members["summaryScope"] = .object([
                "dates": .array(dates.sorted().map(JSONValue.string)),
                "hint": .string(PlanTools.summaryScopeHint)
            ])
        }
        return .object(members)
    }

    /// The plan as file bytes: from `draft` (issue #649), patched by `changes` for `patch_plan`;
    /// otherwise the `plan` argument — a JSON object is re-encoded, a string is taken as JSON text.
    private func planInput(
        _ name: String, _ arguments: JSONValue, athletes: ExchangeAthletes, athlete: String?
    ) throws(ExchangeError) -> PlanInput {
        if let id = arguments["draft"]?.stringValue, !id.isEmpty {
            let stored = try drafts.draft(id)
            guard name == "patch_plan" else { return PlanInput(working: stored.plan, baseline: stored.baseline) }
            let target = try athletes.resolve(athlete, planAthleteID: InterchangeAthlete.peekAthleteID(in: stored.plan))
            let result = try patchedDraft(
                stored, id: id.trimmingCharacters(in: .whitespacesAndNewlines), changes: arguments["changes"],
                data: try? target.load()
            )
            return PlanInput(working: result.plan.encoded(), baseline: stored.baseline, patch: result)
        }
        guard name != "patch_plan" else { throw ExchangeError("\"draft\" is required: the id from validate_plan.") }
        switch arguments["plan"] {
        case .object?: return PlanInput(working: arguments["plan"]?.encoded() ?? Data())
        case .string(let text)?: return PlanInput(working: Data(text.utf8))
        default:
            throw ExchangeError("""
                Pass "draft" (the id validate_plan returned) or "plan" (the plan as a JSON object or JSON text).
                """)
        }
    }

    /// `patch_plan`: the draft with every change applied in order (`DraftPatch`).
    private func patchedDraft(
        _ stored: PlanDrafts.Draft, id: String, changes: JSONValue?, data: ExchangeData?
    ) throws(ExchangeError) -> DraftPatch.Result {
        guard case .array(let changes)? = changes, !changes.isEmpty else {
            throw ExchangeError("\"changes\" must list at least one change.")
        }
        let plan: JSONValue
        do {
            plan = try JSONValue.decode(stored.plan)
        } catch {
            throw ExchangeError(
                "The draft is no JSON, so it can't be patched. Pass the whole plan to validate_plan."
            )
        }
        let patch = DraftPatch(
            exportDays: DraftDays.exportDays(data, calendar: calendar), data: data, loaded: stored.baseline != nil
        )
        return try patch.apply(changes, to: plan, draftId: id)
    }

    // MARK: - show_draft

    func showDraft(
        _ arguments: JSONValue, athletes: ExchangeAthletes, athlete: String?
    ) throws(ExchangeError) -> JSONValue {
        guard let id = arguments["draft"]?.stringValue, !id.isEmpty else {
            throw ExchangeError("\"draft\" is required: the id from validate_plan, patch_plan or load_block.")
        }
        let stored = try drafts.draft(id)
        let effective = arguments["effective"]?.boolValue == true && stored.baseline != nil
        let plan: JSONValue
        do {
            plan = try JSONValue.decode(effective ? PlanDrafts.effectivePlan(stored) : stored.plan)
        } catch {
            throw ExchangeError("The draft is no JSON. Pass the whole plan to validate_plan.")
        }
        let target = try athletes.resolve(athlete, planAthleteID: InterchangeAthlete.peekAthleteID(in: stored.plan))
        let data = try? target.load()
        let exportDays = DraftDays.exportDays(data, calendar: calendar)
        let days = DraftDays(plan, exportDays: exportDays)
        // The effective plan leaves the unchanged days out, so its places differ from the draft's:
        // every path shown is the day's place in the draft, the one patch_plan changes.
        var working: [String: String] = [:]
        if effective, let draftPlan = try? JSONValue.decode(stored.plan) {
            working = Self.workingPointers(days, in: DraftDays(draftPlan, exportDays: exportDays))
        }
        var members: [String: JSONValue] = [
            "draft": .string(id.trimmingCharacters(in: .whitespacesAndNewlines)),
            "effective": effective ? .bool(true) : .null
        ]
        let date = arguments["date"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        let dayId = arguments["dayId"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        if date != nil || dayId != nil {
            let pointer = try days.locate(date: date, sessionType: arguments["sessionType"]?.stringValue, dayId: dayId)
            members["path"] = .string(working[pointer] ?? pointer)
            members["day"] = days.entry(at: pointer)?.day ?? .null
        } else if let path = arguments["path"]?.stringValue, !path.isEmpty {
            members["path"] = .string(path)
            members["value"] = try DraftDays.value(at: path, in: plan)
        } else if arguments["full"]?.boolValue == true {
            members["plan"] = plan
        } else {
            let overview = draftOverview(
                plan, baseline: effective ? nil : stored.baseline, days: days, data: data, paths: working
            )
            members.merge(overview) { current, _ in current }
        }
        return .compact(members)
    }

    /// Each day of an effective revision (`days`) by its place in the working draft: a day with an
    /// id by that id, a new day by its order among the new days (the effective plan keeps them all).
    static func workingPointers(_ days: DraftDays, in draft: DraftDays) -> [String: String] {
        let draftEntries = draft.entries
        var newDays = draftEntries.filter { $0.dayId == nil }.makeIterator()
        var pointers: [String: String] = [:]
        for entry in days.entries {
            if let id = entry.dayId?.uppercased() {
                if let match = draftEntries.first(where: { $0.dayId?.uppercased() == id }) {
                    pointers[entry.pointer] = match.pointer
                }
            } else if let match = newDays.next() {
                pointers[entry.pointer] = match.pointer
            }
        }
        return pointers
    }

    static let draftDayColumns = ["path", "date", "weekday", "kind", "name", "sets", "minutes"]
    static let revisionDayColumns = ["path", "dayId", "date", "kind", "name", "changed"]

    /// A draft at a glance: a block plan's weeks with each day's path, date, weekday, kind, name and
    /// sets or minutes; a plan of days with each day's path, id, date, kind, name and, for a loaded
    /// revision, whether it differs from the day as loaded (`changed`, `changedDays`). `paths` gives
    /// a day's place in the working draft where it differs from its place in `plan`.
    func draftOverview(
        _ plan: JSONValue, baseline: [String: JSONValue]?, days: DraftDays, data: ExchangeData?,
        paths: [String: String] = [:]
    ) -> [String: JSONValue] {
        let entries = days.entries
        if days.isBlockPlan, case .array(let weeks)? = plan["weeks"] {
            let values: [JSONValue] = weeks.enumerated().map { index, week in
                let rows: [[JSONValue]] = entries.filter { $0.weekIndex == index }.map { entry in
                    [
                        .string(paths[entry.pointer] ?? entry.pointer), .text(entry.date), .text(weekday(entry.date)),
                        .string(entry.isRide ? "ride" : "strength"), .string(days.name(entry, data: data)),
                        entry.isRide ? .null : .integer(Self.setCount(entry.day)),
                        entry.isRide ? .integer(Self.rideMinutes(entry.day)) : .null
                    ]
                }
                return .compact([
                    "index": .integer(index),
                    "name": .string(DraftPatch.weekName(index, in: plan)),
                    "deload": week["deload"]?.boolValue == true ? .bool(true) : .null,
                    "days": ExchangeQueries.table(columns: Self.draftDayColumns, rows: rows)
                ])
            }
            return [
                "kind": .string(plan["kind"]?.stringValue ?? "block"),
                "block": plan["block"]?["name"] ?? .null,
                "weeks": .array(values)
            ]
        }
        let rows: [[JSONValue]] = entries.map { entry in
            var changed: JSONValue = .null
            if let baseline {
                let loaded = entry.dayId.flatMap { baseline[$0] ?? baseline[$0.uppercased()] }
                changed = loaded == entry.day ? .null : .bool(true)
            }
            return [
                .string(paths[entry.pointer] ?? entry.pointer), .text(entry.dayId), .text(entry.date),
                .string(entry.isRide ? "ride" : "strength"), .string(days.name(entry, data: data)), changed
            ]
        }
        let blockId = plan["blockId"]?.stringValue
        let block = data?.blocks.first { $0.id.uuidString.uppercased() == blockId?.uppercased() }
        return [
            "kind": .string(plan["kind"]?.stringValue ?? "block"),
            "block": .text(block?.name),
            "blockId": .text(blockId),
            "days": ExchangeQueries.table(columns: Self.revisionDayColumns, rows: rows),
            "changedDays": baseline == nil ? .null : .integer(rows.filter { $0.last == .bool(true) }.count)
        ]
    }

    private func weekday(_ date: String?) -> String? {
        guard let date, let day = ExchangeDates.parseDay(date, calendar: calendar) else { return nil }
        let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let weekday = calendar.component(.weekday, from: day)
        return names.indices.contains(weekday - 1) ? names[weekday - 1] : nil
    }

    private static func setCount(_ day: JSONValue) -> Int {
        guard case .array(let slots)? = day["exercises"] else { return 0 }
        return slots.reduce(0) { total, slot in
            if case .array(let sets)? = slot["sets"] { return total + sets.count }
            return total
        }
    }

    /// A ride written in segments, in minutes; nil for a library ride (its template has them).
    private static func rideMinutes(_ day: JSONValue) -> Int? {
        guard case .array(let segments)? = day["cycling"]?["segments"], !segments.isEmpty else { return nil }
        let seconds = segments.compactMap { $0["seconds"]?.doubleValue }.reduce(0, +)
        return Int((seconds / 60).rounded())
    }
}
