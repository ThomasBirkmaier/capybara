import Foundation

/// Checks a block plan against the athlete's focus (issue #658) and returns hints, never errors:
/// the athlete and Claude decide, the app only points out what doesn't fit. The Claude extension
/// returns them with `validate_plan`/`save_plan`, the app's import preview lists them with the
/// other warnings.
///
/// The rules, one hint per rule and lift or goal (naming the weeks it applies to):
/// - a **limited** lift is planned heavy (a set at RPE `heavyRPE` or more, the lift itself or one
///   of its variations);
/// - a lift to **build** or **maintain** is missing from a whole week that isn't a deload (its
///   variations count);
/// - a week plans less than a **weekly goal** (ride hours from the planned segments or the
///   library template, rides, strength days).
nonisolated public enum FocusPlanCheck {
    /// From this RPE on, a set counts as heavy for a limited lift.
    public static let heavyRPE = 8.0

    public static func hints(
        for plan: InterchangePlan, focus: AthleteFocus, library: InterchangePlanLibrary
    ) -> [InterchangePlanIssue] {
        guard !focus.isEmpty, !plan.weeks.isEmpty else { return [] }
        let lifts = focus.lifts.compactMap { liftHint($0, plan: plan, library: library) }
        // Review import 8: the plan's templates first, so one it replaces counts at its new length
        // (the first match wins), as in the summary and the import.
        let templates = (plan.rideTemplates ?? []) + library.customRideTemplates
        return lifts + focus.weekly.compactMap { weeklyHint($0, plan: plan, templates: templates) }
    }

    /// The hint for one lift of the focus, nil when the plan fits it.
    static func liftHint(
        _ lift: AthleteFocus.LiftEntry, plan: InterchangePlan, library: InterchangePlanLibrary
    ) -> InterchangePlanIssue? {
        let name = library.exercise(id: lift.exerciseId)?.name ?? "A lift in the focus"
        func trains(_ slot: InterchangePlan.Slot) -> Bool {
            baseLift(of: slot, plan: plan, library: library) == lift.exerciseId
        }
        func slots(_ week: InterchangePlan.Week) -> [InterchangePlan.Slot] {
            week.days.flatMap { $0.exercises ?? [] }.filter(trains)
        }
        switch lift.stance {
        case .limited:
            let heavy = plan.weeks.filter { week in
                slots(week).contains { slot in slot.sets.contains { $0.rpe >= heavyRPE } }
            }
            guard !heavy.isEmpty else { return nil }
            let note = lift.note.map { " (\($0))" } ?? ""
            return .warning(
                .focusLimitedPlannedHeavy, path: "",
                "\(name) is limited in the focus\(note), but \(weekList(heavy)) plan it at RPE "
                    + "\(formatted(heavyRPE)) or higher."
            )
        case .build, .maintain:
            let missing = plan.weeks.filter { $0.deload != true && slots($0).isEmpty }
            guard !missing.isEmpty else { return nil }
            let stance = lift.stance == .build ? "build" : "maintain"
            return .warning(
                .focusLiftMissing, path: "",
                "The focus says \(stance) \(name), but \(weekList(missing)) have no \(name) "
                    + "and aren't deload weeks."
            )
        }
    }

    /// The hint for one weekly goal, nil when every week plans enough.
    static func weeklyHint(
        _ goal: AthleteFocus.WeeklyGoal, plan: InterchangePlan, templates: [RideTemplate]
    ) -> InterchangePlanIssue? {
        let short = plan.weeks.compactMap { week -> String? in
            let value = planned(goal.measure, in: week, templates: templates)
            return value + 1e-9 < goal.minimum ? "\(week.name) \(amount(value, goal.measure))" : nil
        }
        guard !short.isEmpty else { return nil }
        return .warning(
            .focusWeeklyGoalShort, path: "",
            "The focus asks for at least \(amount(goal.minimum, goal.measure)) every week; "
                + "planned are \(short.joined(separator: ", "))."
        )
    }

    /// The main lift a slot trains: the exercise itself or the base of its variation.
    static func baseLift(
        of slot: InterchangePlan.Slot, plan: InterchangePlan, library: InterchangePlanLibrary
    ) -> UUID? {
        if let id = slot.exerciseId {
            return library.exercise(id: id)?.oneRepMaxBaseExerciseId ?? id
        }
        guard let key = slot.newExerciseKey,
              let new = plan.newExercises?.first(where: { $0.key == key }) else { return nil }
        return new.oneRepMaxBaseExerciseId
    }

    /// What `week` plans of `measure`.
    static func planned(
        _ measure: AthleteFocus.WeeklyMeasure, in week: InterchangePlan.Week, templates: [RideTemplate]
    ) -> Double {
        switch measure {
        case .rideHours:
            let seconds = week.days.filter(\.isRide).reduce(0) { total, day in
                total + plannedSeconds(day.cycling, templates: templates)
            }
            return Double(seconds) / 3_600
        case .rideSessions:
            return Double(week.days.filter(\.isRide).count)
        case .strengthSessions:
            return Double(week.days.filter { !$0.isRide && !($0.exercises ?? []).isEmpty }.count)
        }
    }

    /// A ride day's planned length: its segments, else its library template.
    static func plannedSeconds(_ session: InterchangeCyclingSession?, templates: [RideTemplate]) -> Int {
        guard let session else { return 0 }
        let written = session.segments.reduce(0) { $0 + max(0, $1.seconds) }
        if written > 0 { return written }
        guard let id = session.templateId,
              let template = RideLibrary.template(id: id, custom: templates) else { return 0 }
        return template.totalSeconds
    }

    private static func weekList(_ weeks: [InterchangePlan.Week]) -> String {
        let names = weeks.map(\.name)
        return names.count == 1 ? "week \(names[0])" : "weeks " + names.joined(separator: ", ")
    }

    static func amount(_ value: Double, _ measure: AthleteFocus.WeeklyMeasure) -> String {
        switch measure {
        case .rideHours: return "\(formatted(value)) h on the bike"
        case .rideSessions: return "\(formatted(value)) rides"
        case .strengthSessions: return "\(formatted(value)) strength sessions"
        }
    }

    /// "3", "1.5" — at most one decimal.
    static func formatted(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
    }
}
