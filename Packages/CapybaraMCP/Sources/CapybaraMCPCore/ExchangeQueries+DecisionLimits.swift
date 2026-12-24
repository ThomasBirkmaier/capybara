import CapybaraTraining
import Foundation

/// Testing round 2 of #1117: a notebook decision with a `limit` (a ride workout held at some
/// watts, an exercise capped in kg or RPE) is checked against the sessions, planned and done, so a
/// plan that drifted past it is named instead of left to Claude's eye (the 30/15 planned at 275 W
/// against "stays at 260 W").
extension ExchangeQueries {

    /// One session over a decision's limit.
    struct LimitBreach {
        let date: Date
        let dayId: UUID
        let decisionId: String
        let text: String
    }

    /// The days from this many days back to this many ahead that `attention` checks.
    static let limitWindowDays = 14

    /// The breaches of `days` against the decisions in force on each day: begun on or before it
    /// and not ended before it.
    func limitBreaches(_ notes: CoachNotes?, days: [PlacedDay]) -> [LimitBreach] {
        let limited = (notes?.decisions ?? []).filter { $0.limit != nil }
        guard !limited.isEmpty else { return [] }
        return days.flatMap { placed -> [LimitBreach] in
            let day = ExchangeDates.day(placed.day.date, calendar: calendar)
            let inForce = limited.filter { $0.date <= day && ($0.until.map { $0 >= day } ?? true) }
            return inForce.compactMap { decision in
                guard let limit = decision.limit, let finding = breach(of: limit, on: placed) else { return nil }
                return LimitBreach(
                    date: placed.day.date, dayId: placed.day.id, decisionId: decision.id,
                    text: "\(sessionName(placed.day)) on \(dayText(placed.day.date)): \(finding), over decision "
                        + "\(decision.id) (\"\(decision.title)\")"
                )
            }
        }
    }

    /// The breaches of `days` as texts; null without any.
    func limitTexts(_ notes: CoachNotes?, days: [PlacedDay]) -> JSONValue {
        let breaches = limitBreaches(notes, days: days)
        return breaches.isEmpty ? .null : .array(breaches.map { .string($0.text) })
    }

    /// What of one session goes over `limit`, in a few words; nil when nothing does.
    private func breach(of limit: CoachNotes.Limit, on placed: PlacedDay) -> String? {
        guard placed.day.status != .skipped else { return nil }
        if let template = limit.templateId, let cap = limit.maxWatts {
            return rideBreach(template: template, cap: cap, on: placed)
        }
        guard let exercise = limit.exerciseId, !ExchangeData.isRide(placed.day) else { return nil }
        return exerciseBreach(exercise, limit: limit, day: placed.day)
    }

    private func rideBreach(template: String, cap: Int, on placed: PlacedDay) -> String? {
        let day = placed.day
        guard ExchangeData.isRide(day), let ride = day.cycling, ride.templateId == template else { return nil }
        let target = rideTarget(ride, on: day.date, weekPercent: placed.cycle.rideScalePercent)
        guard let watts = target.watts, watts > cap else { return nil }
        return "target \(watts) W against at most \(cap) W"
    }

    /// The logged sets once any are, else the planned ones, against the exercise's caps.
    private func exerciseBreach(_ exercise: UUID, limit: CoachNotes.Limit, day: ExchangeData.Day) -> String? {
        let slots = (day.exercises ?? []).filter { ExchangeData.performedExerciseId($0) == exercise }
        guard !slots.isEmpty else { return nil }
        let done = slots.flatMap { data.loggedSets($0).filter(ExchangeData.isPerformed) }
        let rows = done.isEmpty ? slots.flatMap { data.plannedSets($0) } : done
        var over: [String] = []
        if let cap = limit.maxRPE {
            let count = rows.count { ($0.double("rpe") ?? 0) > cap }
            if count > 0 { over.append("\(count) of \(rows.count) sets over RPE \(Self.plain(cap))") }
        }
        if let cap = limit.maxKg {
            let count = rows.count { ($0.double("weightKg") ?? 0) > cap }
            if count > 0 { over.append("\(count) of \(rows.count) sets over \(Self.plain(cap)) kg") }
        }
        guard !over.isEmpty else { return nil }
        let name = data.exerciseName(exercise) ?? "the exercise"
        return "\(name) " + (done.isEmpty ? "planned with " : "") + over.joined(separator: ", ")
    }

    /// `attention`'s points for the sessions of the last and the next `limitWindowDays` days over
    /// a decision's limit.
    func limitItems(_ notes: CoachNotes?) -> [AttentionItem] {
        let start = calendar.startOfDay(for: now)
        let from = calendar.date(byAdding: .day, value: -Self.limitWindowDays, to: start) ?? start
        let to = calendar.date(byAdding: .day, value: Self.limitWindowDays, to: start) ?? start
        let days = countedDays.filter { $0.day.date >= from && $0.day.date <= to }
        return limitBreaches(notes, days: days).sorted { $0.date > $1.date }.map { breach in
            AttentionItem(
                kind: "limit", date: breach.date,
                text: breach.text + ". Change the plan to the decision, or the decision to the plan, with the "
                    + "athlete."
            )
        }
    }
}
