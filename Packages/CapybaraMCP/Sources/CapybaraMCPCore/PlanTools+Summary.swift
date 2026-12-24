import CapybaraTraining
import Foundation

/// The summary parts the block, week and revision verdicts share.
extension PlanTools {

    /// Issue #856: per new ride template, whether its rides are compared with the earlier ones
    /// of the template whose rides they continue (`comparableWith`) or start a new version
    /// (`newVersion`); neither for a template of its own. null without new templates.
    static func templateVersions(_ templates: [RideTemplate]?, custom: [RideTemplate]) -> JSONValue {
        let versions = InterchangeTemplateVersion.versions(of: templates ?? [], custom: custom)
        guard !versions.isEmpty else { return .null }
        return .array(versions.map { version in
            .compact([
                "id": .string(version.id),
                "comparableWith": .text(version.comparableWith),
                "newVersion": version.newVersion ? .bool(true) : .null
            ])
        })
    }

    /// Issue #720: the block the plan replaces (`replacesBlockId`) or that the app will offer to
    /// update instead of creating a new one; null without one.
    static func replacement(_ replacement: InterchangeBlockReplacement?) -> JSONValue {
        guard let replacement else { return .null }
        let note = replacement.isExplicit
            ? "Capybara updates this block in place (it hasn't begun); its id stays."
            : "The app also offers to update this block instead of creating a second one. To replace it "
                + "for sure, set \"replacesBlockId\" to its id."
        return .object([
            "blockId": .string(replacement.blockId.uuidString),
            "block": .string(replacement.blockName),
            "explicit": .bool(replacement.isExplicit),
            "note": .string(note)
        ])
    }

    /// Issue #1075: the block a block plan replaces for sure (`replacesBlockId`), whose days leave
    /// the context; an offered update doesn't.
    static func replacedBlock(_ validated: InterchangeValidatedPlan?) -> UUID? {
        guard let replacement = validated?.replacement, replacement.isExplicit else { return nil }
        return replacement.blockId
    }

    /// Issue #1075: a block plan's `summary.context`.
    func blockContext(
        _ plan: InterchangePlan, validated: InterchangeValidatedPlan?, exchange: ExchangeData, now: Date
    ) -> JSONValue {
        PlanContextBuilder(data: exchange, calendar: calendar, now: now, planTemplates: plan.rideTemplates ?? [])
            .block(plan, replacing: Self.replacedBlock(validated), library: exchange.planLibrary)
    }

    /// Issue #1075: a revision's `summary.context`.
    func revisionContext(
        _ revision: InterchangeValidatedBlockRevision, exchange: ExchangeData, now: Date
    ) -> JSONValue {
        PlanContextBuilder(
            data: exchange, calendar: calendar, now: now, planTemplates: revision.plan.rideTemplates ?? []
        )
            .revision(revision)
    }

    /// Issue #1062: the columns of the summary's `rides`.
    static let rideColumns = [
        "week", "date", "name", "targetW", "scalePercent", "lastRiddenDate", "lastRiddenW", "changePercent"
    ]

    /// Issue #1062: a ride a plan writes, with its week's name and what that week still scales
    /// (an existing week of an older export).
    struct PlannedRide {
        var week: String
        var date: Date
        var session: InterchangeCyclingSession
        var weekPercent: Int?
    }

    /// Issue #1062: each ride a plan writes with its target in watts and the last ride of the same
    /// workout, so Claude reads the watts before it saves; null without rides.
    static func rides(
        _ rides: [PlannedRide],
        plan templates: [RideTemplate]?, library: InterchangePlanLibrary, calendar: Calendar
    ) -> JSONValue {
        guard !rides.isEmpty else { return .null }
        let rows: [[JSONValue]] = rides.map { ride in
            let line = RideTargetCheck.line(
                ride.session, profile: library.powerProfile,
                templates: (templates ?? []) + library.customRideTemplates,
                weekPercent: ride.weekPercent ?? 0, last: library.lastRiddenTargets
            )
            return [
                .string(ride.week), .string(ExchangeDates.day(ride.date, calendar: calendar)), .string(line.name),
                .integer(line.watts), .integer(line.percent),
                .text(line.last.map { ExchangeDates.day($0.date, calendar: calendar) }), .integer(line.last?.watts),
                .decimal(line.changePercent.map { ($0 * 10).rounded() / 10 })
            ]
        }
        return ExchangeQueries.table(columns: rideColumns, rows: rows)
    }

    /// Issue #1062: a block plan's rides in order, with their week's name (a block plan's weeks
    /// scale no rides).
    static func planRides(
        _ plan: InterchangePlan
    ) -> [PlannedRide] {
        var rides: [PlannedRide] = []
        for (index, week) in plan.weeks.enumerated() {
            let name = InterchangePlanValidator.weekName(week, index: index)
            for day in week.days where day.isRide {
                guard let session = day.cycling else { continue }
                rides.append(PlannedRide(week: name, date: day.date, session: session, weekPercent: nil))
            }
        }
        return rides
    }

    /// Issue #942: the start time a plan gives a day (`"HH:mm"`), `"none"` when it takes it away,
    /// null when it stays.
    static func startTime(changes: Bool, to minute: Int?) -> JSONValue {
        guard changes else { return .null }
        return .string(minute.map(PlannedStartTime.text) ?? "none")
    }

    static func issues(_ issues: [InterchangePlanIssue]) -> JSONValue {
        .array(issues.map { issue in
            .compact([
                "path": issue.path.isEmpty ? .null : .string(issue.path),
                "message": .string(issue.message),
                "code": .string(issue.code.rawValue)
            ])
        })
    }
}

// MARK: - Decision limits

extension PlanTools {
    /// Testing round 2 of #1117: the notebook's decisions with a limit, when the athlete's own
    /// notebook can be read; else none.
    func limitedDecisions() -> [CoachNotes.Decision] {
        guard let stored = try? CoachNotesTools(folder: folder, calendar: calendar).load(), stored.isOwn
        else { return [] }
        return stored.notes.decisions.filter { $0.limit != nil }
    }

    /// A revision's rides and new strength days over a decision's limit.
    func revisionLimitBreaches(
        _ revision: InterchangeValidatedBlockRevision, rides: [PlannedRide], library: InterchangePlanLibrary
    ) -> JSONValue {
        limitBreaches(
            rides: rides,
            slots: revision.operations.compactMap { operation in
                guard case .exercises(let slots)? = operation.content else { return nil }
                return (operation.newDate, slots)
            },
            decisions: limitedDecisions(), templates: revision.plan.rideTemplates, library: library
        )
    }

    /// The plan's rides and strength sets over a decision in force on their day: a ride of the
    /// capped workout above its watts, an exercise's sets above its kg or RPE. Null without any.
    func limitBreaches(
        rides: [PlannedRide], slots: [(date: Date, slots: [InterchangePlan.Slot])],
        decisions: [CoachNotes.Decision], templates: [RideTemplate]?, library: InterchangePlanLibrary
    ) -> JSONValue {
        guard !decisions.isEmpty else { return .null }
        let check = LimitCheck(decisions: decisions, calendar: calendar)
        let found = rides.flatMap { check.ride($0, templates: templates, library: library) }
            + slots.flatMap { check.strength($0.slots, on: $0.date, library: library) }
        return found.isEmpty ? .null : .array(found.map(JSONValue.string))
    }

    /// The decisions with a limit, checked one session at a time.
    struct LimitCheck {
        let decisions: [CoachNotes.Decision]
        let calendar: Calendar

        func inForce(_ date: Date) -> [(decision: CoachNotes.Decision, limit: CoachNotes.Limit)] {
            let day = ExchangeDates.day(date, calendar: calendar)
            return decisions.compactMap { decision in
                guard let limit = decision.limit, decision.date <= day,
                      decision.until.map({ $0 >= day }) ?? true else { return nil }
                return (decision, limit)
            }
        }

        func text(_ what: String, date: Date, _ decision: CoachNotes.Decision) -> String {
            "\(what) on \(ExchangeDates.day(date, calendar: calendar)) goes over decision \(decision.id) "
                + "(\"\(decision.title)\")"
        }

        func ride(_ ride: PlannedRide, templates: [RideTemplate]?, library: InterchangePlanLibrary) -> [String] {
            inForce(ride.date).compactMap { entry in
                guard let cap = entry.limit.maxWatts, ride.session.templateId == entry.limit.templateId else {
                    return nil
                }
                let line = RideTargetCheck.line(
                    ride.session, profile: library.powerProfile,
                    templates: (templates ?? []) + library.customRideTemplates,
                    weekPercent: ride.weekPercent ?? 0, last: [:]
                )
                guard let watts = line.watts, watts > cap else { return nil }
                return text("\(line.name) at \(watts) W (at most \(cap) W)", date: ride.date, entry.decision)
            }
        }

        func strength(_ slots: [InterchangePlan.Slot], on date: Date, library: InterchangePlanLibrary) -> [String] {
            inForce(date).compactMap { entry in
                guard let exercise = entry.limit.exerciseId else { return nil }
                let sets = slots.filter { $0.exerciseId == exercise }.flatMap(\.sets)
                var parts: [String] = []
                if let cap = entry.limit.maxRPE, case let count = sets.count(where: { $0.rpe > cap }), count > 0 {
                    parts.append("\(count) sets over RPE \(cap)")
                }
                if let cap = entry.limit.maxKg, case let count = sets.count(where: { ($0.weight ?? 0) > cap }),
                   count > 0 {
                    parts.append("\(count) sets over \(cap) kg")
                }
                guard !parts.isEmpty else { return nil }
                let name = library.exercises.first { $0.id == exercise }?.name ?? "The exercise"
                return text("\(name) with " + parts.joined(separator: ", "), date: date, entry.decision)
            }
        }
    }
}
