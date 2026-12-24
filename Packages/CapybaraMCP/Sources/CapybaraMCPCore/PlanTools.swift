import CapybaraTraining
import Foundation

/// Checking and saving a `capybara.plan` (issue #524) with the app's own validators, against the
/// library and blocks of the context file. Saving writes one new `.capyplan` into the exchange
/// folder's `Plans/` (issue #625), which the app then offers to import — it never overwrites a
/// file and never touches the
/// export files.
public struct PlanTools {
    public static let fileExtension = "capyplan"

    public let folder: ExchangeFolder
    public let calendar: Calendar

    public init(folder: ExchangeFolder, calendar: Calendar = .current) {
        self.folder = folder
        self.calendar = calendar
    }

    /// The verdict of the app's validator, as JSON.
    public struct Verdict {
        public var isValid: Bool
        public var value: JSONValue
        /// For a block plan, its block name (the default file name).
        public var suggestedName: String
    }

    public func validate(_ planData: Data, now: Date = Date()) throws(ExchangeError) -> Verdict {
        let exchange = try folder.load()
        switch InterchangePlanKind.detect(planData) {
        case .block:
            return blockVerdict(planData, exchange: exchange, now: now)
        case .week:
            return weekVerdict(planData, exchange: exchange, now: now)
        case .history:
            return historyVerdict(planData, exchange: exchange, now: now)
        case .log:
            return logVerdict(planData, exchange: exchange, now: now)
        case .focus:
            return focusVerdict(planData, exchange: exchange, now: now)
        case .revision:
            return revisionVerdict(planData, exchange: exchange, now: now)
        }
    }

    /// Validates and, only without errors, writes `<name>.capyplan` into the folder's `Plans/`.
    public func save(_ planData: Data, fileName: String?, now: Date = Date()) throws(ExchangeError) -> JSONValue {
        let verdict = try validate(planData, now: now)
        guard verdict.isValid else {
            return .object([
                "saved": false,
                "reason": "The plan has errors and was not saved. Fix every error and save again.",
                "validation": verdict.value
            ])
        }
        let clashes = newExerciseClashes(planData)
        guard clashes.isEmpty else {
            return .object([
                "saved": false,
                "reason": .string(
                    "A plan waiting in the folder already declares "
                        + clashes.map { "\"\($0.exercise)\" (\($0.file))" }.joined(separator: ", ")
                        + " in newExercises. Once that plan is imported, this one would be rejected for creating "
                        + "the exercise a second time. Put these blocks into the waiting file instead "
                        + "(a history file holds several blocks), or save this plan after the app imported "
                        + "the other one and the export lists the exercise."
                ),
                "validation": verdict.value
            ])
        }
        let target = uniqueURL(for: Self.sanitized(fileName ?? verdict.suggestedName))
        do {
            try FileManager.default.createDirectory(at: folder.plansURL, withIntermediateDirectories: true)
            try planData.write(to: target, options: .atomic)
        } catch {
            throw ExchangeError("Could not write \(target.lastPathComponent): \(error.localizedDescription)")
        }
        // Issue #649: Claude has seen the verdict already; the answer only says where the file went.
        // The check just ran against the latest export; its warnings may be new since validate_plan.
        let warnings = verdict.value["warnings"]
        return .compact([
            "saved": true,
            "file": .string(target.lastPathComponent),
            "folder": .string(target.deletingLastPathComponent().path),
            "warnings": warnings == .array([]) ? .null : warnings ?? .null,
            "next": "Capybara offers the plan with a preview once the file reached the iPhone."
        ])
    }

    // MARK: - Waiting plans

    /// The `newExercises` of `planData` that a plan already waiting in the folder declares too
    /// (same name, trimmed and case-insensitive like the app). The app imports waiting files one
    /// by one, so the second file would be rejected once the first one created the exercise.
    func newExerciseClashes(_ planData: Data) -> [(exercise: String, file: String)] {
        let names = Self.newExerciseNames(in: planData)
        guard !names.isEmpty else { return [] }
        let waiting = ExchangeStatus(folder: folder).waitingPlans()
        var clashes: [(exercise: String, file: String)] = []
        for file in waiting.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let data = try? Data(contentsOf: file) else { continue }
            let declared = Set(Self.newExerciseNames(in: data).map { Self.normalized($0) })
            for name in names where declared.contains(Self.normalized(name)) {
                clashes.append((exercise: name, file: file.lastPathComponent))
            }
        }
        return clashes
    }

    static func newExerciseNames(in planData: Data) -> [String] {
        guard let plan = try? JSONValue.decode(planData), case .array(let exercises)? = plan["newExercises"]
        else { return [] }
        return exercises.compactMap { $0["name"]?.stringValue }
    }

    private static func normalized(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    // MARK: - Verdicts

    private func blockVerdict(_ planData: Data, exchange: ExchangeData, now: Date) -> Verdict {
        let validation = InterchangePlanValidator.validate(
            data: planData, library: exchange.planLibrary, now: now, calendar: calendar
        )
        // Issue #658: hints where the block doesn't fit the athlete's focus, never errors.
        var hints: [InterchangePlanIssue] = []
        if let plan = validation.validatedPlan?.plan, let focus = exchange.context.focus?.current?.focus {
            hints = FocusPlanCheck.hints(for: plan, focus: focus, library: exchange.planLibrary)
        }
        var members: [String: JSONValue] = [
            "kind": "block",
            "valid": .bool(validation.errors.isEmpty),
            "errors": Self.issues(validation.errors),
            "warnings": Self.issues(validation.warnings + hints)
        ]
        var name = "plan"
        if let plan = validation.validatedPlan?.plan {
            name = plan.block.name
            let days = plan.weeks.flatMap(\.days)
            members["summary"] = .compact([
                "block": .string(plan.block.name),
                "weeks": .integer(plan.weeks.count),
                "days": .integer(days.count),
                "firstDay": .text(days.map(\.date).min().map { ExchangeDates.day($0, calendar: calendar) }),
                "lastDay": .text(days.map(\.date).max().map { ExchangeDates.day($0, calendar: calendar) }),
                "factorChanges": Self.factorChanges(validation.validatedPlan?.factorChanges ?? []),
                "replaces": Self.replacement(validation.validatedPlan?.replacement),
                "rideTemplates": Self.templateVersions(
                    plan.rideTemplates, custom: exchange.planLibrary.customRideTemplates
                ),
                "muscleWeeks": exchange.planMuscleWeeks(plan),
                "rides": Self.rides(
                    Self.planRides(plan), plan: plan.rideTemplates, library: exchange.planLibrary, calendar: calendar
                ),
                "limitBreaches": limitBreaches(
                    rides: Self.planRides(plan), slots: days.map { ($0.date, $0.exercises ?? []) },
                    decisions: limitedDecisions(), templates: plan.rideTemplates, library: exchange.planLibrary
                ),
                // Issue #1075: the numbers around the plan, no verdict.
                "context": blockContext(plan, validated: validation.validatedPlan, exchange: exchange, now: now),
                "muscleNote": exchange.context.columns.exercises.contains("systemicLoad") ? .null
                    : .string("This export has no systemic load yet, so the weeks count kind defaults; "
                        + "update Capybara and tap \"Export now\".")
            ])
        }
        return Verdict(isValid: validation.errors.isEmpty, value: .object(members), suggestedName: name)
    }

    private func weekVerdict(_ planData: Data, exchange: ExchangeData, now: Date) -> Verdict {
        let validation = InterchangeWeekPlanValidator.validate(
            data: planData, state: exchange.weekPlanState, now: now, calendar: calendar
        )
        switch validation {
        case .valid(let plan):
            let changes: [JSONValue] = plan.changes.map { change in
                .compact([
                    "dayId": .string(change.dayId.uuidString),
                    "ride": .text(change.rideName),
                    "from": .string(ExchangeDates.day(change.oldDate, calendar: calendar)),
                    "to": .string(ExchangeDates.day(change.newDate, calendar: calendar)),
                    "newNote": .text(change.newNote),
                    "startTime": Self.startTime(changes: change.changesStart, to: change.newStartMinute)
                ])
            }
            // Testing round 2: the whole week after the plan, with each ride's watts.
            let after = ExchangeQueries(data: exchange, calendar: calendar, now: now).weekAfterPlan(plan)
            let value: JSONValue = .object([
                "kind": "week", "valid": true, "errors": [], "warnings": Self.issues(plan.warnings),
                "summary": .compact([
                    "block": .string(plan.blockName), "week": .string(plan.weekName), "changes": .array(changes),
                    "weekAfter": after?.week ?? .null,
                    "pastBlockEnd": after.map { $0.notes.isEmpty ? .null : .array($0.notes.map(JSONValue.string)) }
                        ?? .null,
                    "factorChanges": Self.factorChanges(plan.factorChanges),
                    "context": PlanContextBuilder(data: exchange, calendar: calendar, now: now).week(plan)
                ])
            ])
            return Verdict(isValid: true, value: value, suggestedName: "\(plan.blockName) \(plan.weekName)")
        case .invalid(let errors, let warnings):
            let value: JSONValue = .object([
                "kind": "week", "valid": false, "errors": Self.issues(errors), "warnings": Self.issues(warnings)
            ])
            return Verdict(isValid: false, value: value, suggestedName: "week plan")
        }
    }

    /// Issue #762: a revision of the running block, checked against the context file's blocks (the
    /// days' fingerprints) and library. The summary lists per touched day what it does.
    private func revisionVerdict(_ planData: Data, exchange: ExchangeData, now: Date) -> Verdict {
        let library = exchange.planLibrary
        let validation = InterchangeBlockRevisionValidator.validate(
            data: planData, state: exchange.weekPlanState, library: library, now: now, calendar: calendar
        )
        switch validation {
        case .valid(let revision):
            let days = revision.operations.map { revisionDay($0, of: revision, library: library) }
            let weeks = exchange.weekPlanState.blocks.first { $0.id == revision.blockId }?.weeks ?? []
            let rides = revision.operations.compactMap { operation -> PlannedRide? in
                guard case .ride(let session)? = operation.content else { return nil }
                let index = operation.weekIndex
                let name = revision.weekNames.indices.contains(index) ? revision.weekNames[index] : "W\(index + 1)"
                return PlannedRide(
                    week: name, date: operation.newDate, session: session,
                    weekPercent: weeks.indices.contains(index) ? weeks[index].rideScalePercent : nil
                )
            }
            let value: JSONValue = .object([
                "kind": "revision", "valid": true, "errors": [], "warnings": Self.issues(revision.warnings),
                "summary": .compact([
                    "block": .string(revision.blockName),
                    "days": .array(days),
                    "newWeeks": revision.newWeekNames.isEmpty
                        ? .null : .array(revision.newWeekNames.map { .string($0) }),
                    // Issue #855: the weeks that go, and where the block ends afterwards.
                    "removedWeeks": revision.removedWeekNames.isEmpty
                        ? .null : .array(revision.removedWeekNames.map { .string($0) }),
                    "lastDay": .text(revision.lastDay.map { ExchangeDates.day($0, calendar: calendar) }),
                    "untouchedTrainedOrPastDays": .integer(revision.lockedDayCount),
                    "endsBlock": revision.endsBlock ? .bool(true) : .null,
                    "factorChanges": Self.factorChanges(revision.factorChanges),
                    "rideTemplates": Self.templateVersions(
                        revision.plan.rideTemplates, custom: library.customRideTemplates
                    ),
                    "rides": Self.rides(
                        rides, plan: revision.plan.rideTemplates, library: library, calendar: calendar
                    ),
                    "limitBreaches": revisionLimitBreaches(revision, rides: rides, library: library),
                    "context": revisionContext(revision, exchange: exchange, now: now),
                    "note": "Show the athlete these changes and save only what they agreed to."
                ])
            ])
            return Verdict(isValid: true, value: value, suggestedName: "\(revision.blockName) revision")
        case .invalid(let errors, let warnings):
            let value: JSONValue = .object([
                "kind": "revision", "valid": false, "errors": Self.issues(errors), "warnings": Self.issues(warnings)
            ])
            return Verdict(isValid: false, value: value, suggestedName: "revision")
        }
    }

    /// One touched day of a revision in the summary: what happens to it, and its new exercises or ride.
    private func revisionDay(
        _ operation: InterchangeValidatedBlockRevision.Operation, of revision: InterchangeValidatedBlockRevision,
        library: InterchangePlanLibrary
    ) -> JSONValue {
        var exercises: JSONValue = .null
        var ride: JSONValue = .null
        switch operation.content {
        case .exercises(let slots):
            let newNames = Dictionary(
                (revision.plan.newExercises ?? []).map { ($0.key, $0.name) }, uniquingKeysWith: { first, _ in first }
            )
            exercises = .array(slots.map { slot in
                let name = slot.exerciseId.flatMap { library.exercise(id: $0)?.name }
                    ?? slot.newExerciseKey.flatMap { newNames[$0] } ?? ""
                return .string("\(name) \(slot.sets.count)×")
            })
        case .ride(let session):
            ride = .string(session.name.isEmpty ? session.templateId ?? "" : session.name)
        case nil:
            break
        }
        return .compact([
            "change": .string(operation.kind.rawValue),
            "dayId": .text(operation.dayId?.uuidString),
            "week": .string(revision.weekNames[operation.weekIndex]),
            "from": .text(operation.oldDate.map { ExchangeDates.day($0, calendar: calendar) }),
            "to": .text(operation.kind == .remove ? nil : ExchangeDates.day(operation.newDate, calendar: calendar)),
            "newNote": .text(operation.newNote),
            "startTime": Self.startTime(
                changes: operation.kind != .remove && operation.changesStart, to: operation.newStartMinute
            ),
            "exercises": exercises,
            "ride": ride
        ])
    }

    /// Issue #590: past training with its performed sets, checked against the library and every
    /// block of the export (context and history file), which it may not overlap.
    private func historyVerdict(_ planData: Data, exchange: ExchangeData, now: Date) -> Verdict {
        let library = exchange.planLibrary
        let validation = InterchangeHistoryValidator.validate(
            data: planData, library: library, now: now, calendar: calendar
        )
        var members: [String: JSONValue] = [
            "kind": "history",
            "valid": .bool(validation.errors.isEmpty),
            "errors": Self.issues(validation.errors),
            "warnings": Self.issues(validation.warnings)
        ]
        var name = "history"
        if let validated = validation.validatedHistory {
            let summary = InterchangeHistorySummary(validated, library: library)
            name = "history " + (summary.firstDay.map { ExchangeDates.day($0, calendar: calendar) } ?? "")
            members["summary"] = .compact([
                "blocks": .array(summary.blocks.map { block in
                    .object([
                        "name": .string(block.name),
                        "firstDay": .string(ExchangeDates.day(block.firstDay, calendar: calendar)),
                        "lastDay": .string(ExchangeDates.day(block.lastDay, calendar: calendar)),
                        "weeks": .integer(block.weeks),
                        "trainedDays": .integer(block.trainedDays),
                        "skippedDays": .integer(block.skippedDays),
                        "sets": .integer(block.sets)
                    ])
                }),
                "sets": .integer(summary.totalSets),
                "newExercises": .array(summary.newExerciseNames.map { .string($0) }),
                "topSets": .array(summary.topSets.map { top in
                    .object([
                        "exercise": .string(top.exerciseName),
                        "kg": .decimal(top.weightKg),
                        "reps": .integer(top.reps),
                        "day": .string(ExchangeDates.day(top.date, calendar: calendar))
                    ])
                })
            ])
        }
        return Verdict(isValid: validation.errors.isEmpty, value: .object(members), suggestedName: name)
    }

    /// Issue #589: the sets of a hand-filled weekly sheet for open days of one week, checked
    /// against the context file's blocks and library.
    private func logVerdict(_ planData: Data, exchange: ExchangeData, now: Date) -> Verdict {
        let validation = InterchangeTrainingLogValidator.validate(
            data: planData, state: exchange.weekPlanState, library: exchange.planLibrary, now: now, calendar: calendar
        )
        switch validation {
        case .valid(let log):
            let days: [JSONValue] = log.days.map { day in
                .compact([
                    "dayId": .string(day.dayId.uuidString),
                    "date": .string(ExchangeDates.day(day.date, calendar: calendar)),
                    "movedFrom": .text(day.movesDate ? ExchangeDates.day(day.plannedDate, calendar: calendar) : nil),
                    "skipped": day.isSkipped ? .bool(true) : .null,
                    "exercises": .array(day.exercises.map { exercise in
                        .compact([
                            "exercise": .string(exercise.name),
                            "extra": exercise.isExtra ? .bool(true) : .null,
                            "sets": .integer(exercise.sets.count),
                            "uncertainSets": .integer(exercise.sets.filter(\.isUncertain).count)
                        ])
                    })
                ])
            }
            let value: JSONValue = .object([
                "kind": "log", "valid": true, "errors": [], "warnings": Self.issues(log.warnings),
                "summary": .object([
                    "block": .string(log.blockName), "week": .string(log.weekName),
                    "sets": .integer(log.setCount), "uncertainSets": .integer(log.uncertainSetCount),
                    "days": .array(days)
                ])
            ])
            return Verdict(isValid: true, value: value, suggestedName: "\(log.blockName) \(log.weekName) sheet")
        case .invalid(let errors, let warnings):
            let value: JSONValue = .object([
                "kind": "log", "valid": false, "errors": Self.issues(errors), "warnings": Self.issues(warnings)
            ])
            return Verdict(isValid: false, value: value, suggestedName: "sheet")
        }
    }

    /// Issue #658: the athlete's focus per main lift and the bike, checked against the context
    /// file's library and compared with its current focus.
    private func focusVerdict(_ planData: Data, exchange: ExchangeData, now: Date) -> Verdict {
        let validation = InterchangeFocusValidator.validate(
            data: planData, library: exchange.planLibrary, current: exchange.context.focus?.current?.focus,
            now: now, calendar: calendar
        )
        var members: [String: JSONValue] = [
            "kind": "focus",
            "valid": .bool(validation.errors.isEmpty),
            "errors": Self.issues(validation.errors),
            "warnings": Self.issues(validation.warnings)
        ]
        if let focus = validation.validatedFocus {
            let entries: [JSONValue] = focus.entries.filter(\.isChanged).map { change in
                .compact([
                    "name": .string(change.subject == .ride ? "Bike" : change.name),
                    "from": .text(change.old?.stance.rawValue),
                    "to": .string(change.new?.stance.rawValue ?? "removed")
                ])
            }
            let weekly: [JSONValue] = focus.weekly.filter(\.isChanged).map { change in
                .compact([
                    "measure": .string(change.measure.rawValue),
                    "from": .decimal(change.old),
                    "to": .decimal(change.new)
                ])
            }
            members["summary"] = .compact([
                "changedEntries": .array(entries),
                "changedWeeklyGoals": .array(weekly),
                "noteChanged": focus.noteChanged ? .bool(true) : .null,
                // Issue #1146: the day the focus begins; absent = at once.
                "startsOn": focus.focus.from.map { .string(ExchangeDates.day($0, calendar: calendar)) } ?? .null
            ])
        }
        let name = "focus " + ExchangeDates.day(now, calendar: calendar)
        return Verdict(isValid: validation.errors.isEmpty, value: .object(members), suggestedName: name)
    }

    // MARK: - File names

    /// A safe file name: letters, digits, spaces, `-`, `_` and `.`; at most 80 characters; never
    /// hidden; without a `.capyplan` the caller adds.
    static func sanitized(_ name: String) -> String {
        var base = name.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in [".capyplan.json", ".capyplan", ".json"] where base.lowercased().hasSuffix(suffix) {
            base = String(base.dropLast(suffix.count))
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_."))
        let cleaned = String(String.UnicodeScalarView(base.unicodeScalars.map { allowed.contains($0) ? $0 : "-" }))
            .trimmingCharacters(in: CharacterSet(charactersIn: " .-"))
        return cleaned.isEmpty ? "plan" : String(cleaned.prefix(80))
    }

    /// `Plans/<name>.capyplan`, or `<name> 2.capyplan` … when that file exists already.
    func uniqueURL(for name: String) -> URL {
        let plans = folder.plansURL
        var candidate = plans.appending(path: "\(name).\(Self.fileExtension)")
        var counter = 2
        // A plan iCloud keeps only in the cloud shows as `.<name>.icloud`; that name is taken too.
        while FileManager.default.fileExists(atPath: candidate.path)
            || FileManager.default.fileExists(atPath: ExchangeFolder.iCloudPlaceholder(for: candidate).path) {
            candidate = plans.appending(path: "\(name) \(counter).\(Self.fileExtension)")
            counter += 1
        }
        return candidate
    }
}
