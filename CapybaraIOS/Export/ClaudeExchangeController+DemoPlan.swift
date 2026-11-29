#if DEBUG
import Foundation
import SwiftData
import CapybaraTraining

/// DEBUG `-openReplacementPlan` (with `-seedDemoData`): the import preview of a plan that updates
/// a block that hasn't begun (issue #720), for the design shots. The demo has no exchange folder,
/// so the plan is made here: the demo draft's strength days, five weeks later, are imported as a
/// block the way Claude writes one (a cycle per week), and the same plan with a few changes and
/// that block's id in `replacesBlockId` is put on offer.
extension ClaudeExchangeController {
    private static let demoPlanName = "Demo Claude block"

    func offerDemoReplacementPlan() {
        guard CommandLine.arguments.contains("-openReplacementPlan"), pendingPlan == nil,
              var plan = demoPlan() else { return }
        let existing = (try? container.mainContext.fetch(FetchDescriptor<TrainingBlock>())) ?? []
        var blockID = existing.first { $0.name == Self.demoPlanName }?.id
        if blockID == nil {
            let first = evaluate(Self.json(plan), fileName: "demo.capyplan", source: .file, target: nil)
            guard case .ready(let validated, _) = first.verdict, let profileID = first.target?.profileID else {
                // Shows why the demo plan was rejected.
                pendingPlan = first
                return
            }
            blockID = try? InterchangePlanImporter.importPlan(validated, profileID: profileID, container: container)
        }
        guard let blockID else { return }
        plan["replacesBlockId"] = blockID.uuidString
        Self.change(&plan)
        pendingPlan = evaluate(Self.json(plan), fileName: "demo-update.capyplan", source: .file, target: nil)
    }

    private static func json(_ plan: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: plan)) ?? Data()
    }

    /// The demo draft's strength days as a plan of one week per three days, 35 days later.
    private func demoPlan() -> [String: Any]? {
        let calendar = Calendar.current
        let blocks = (try? container.mainContext.fetch(FetchDescriptor<TrainingBlock>())) ?? []
        guard let draft = blocks.first(where: { $0.name == DemoSeed.planningBlockName }) else { return nil }
        let days = draft.allDays.filter { !$0.isCycling }.sorted { $0.date < $1.date }
        guard !days.isEmpty else { return nil }
        var weekdays: Set<Int> = []
        var weeks: [[String: Any]] = []
        var weekDays: [[String: Any]] = []
        for day in days {
            guard let date = calendar.date(byAdding: .day, value: 35, to: day.date) else { continue }
            weekdays.insert(calendar.component(.weekday, from: date))
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            let name = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
            weekDays.append(["date": name, "exercises": day.sortedExercises.compactMap { Self.slot($0) }])
            if weekDays.count == 3 {
                weeks.append(["name": "W\(weeks.count + 1)", "days": weekDays])
                weekDays = []
            }
        }
        if !weekDays.isEmpty { weeks.append(["name": "W\(weeks.count + 1)", "days": weekDays]) }
        let mainLifts = days.flatMap(\.sortedExercises).compactMap(\.exercise).filter { $0.kind == .mainLift }
        var startMaxes: [[String: Any]] = []
        var seen: Set<UUID> = []
        for lift in mainLifts where seen.insert(lift.id).inserted {
            startMaxes.append(["exerciseId": lift.id.uuidString, "valueKg": lift.name == "Squat" ? 140.0 : 100.0])
        }
        return [
            "format": InterchangePlan.formatIdentifier,
            "formatVersion": InterchangePlan.currentFormatVersion,
            "createdBy": "Claude",
            "block": [
                "name": Self.demoPlanName,
                "note": "Peaking towards the test day.",
                "trainingWeekdays": weekdays.sorted(),
                "startOneRepMaxes": startMaxes
            ] as [String: Any],
            "weeks": weeks
        ]
    }

    private static func slot(_ planned: PlannedExercise) -> [String: Any]? {
        guard let exercise = planned.exercise else { return nil }
        let plans = planned.resolvedSetPlans
        guard !plans.isEmpty else { return nil }
        let plansAgainstOneRepMax = exercise.kind == .mainLift || exercise.oneRMBaseExerciseId != nil
        let sets: [[String: Any]] = plans.map { plan in
            var set: [String: Any] = ["rpe": min(10, max(6, (plan.rpe * 2).rounded() / 2))]
            if exercise.target == .time {
                set["durationSeconds"] = plan.durationSeconds ?? 45
            } else {
                set["reps"] = min(50, max(1, plan.reps))
            }
            if !plansAgainstOneRepMax, exercise.load == .loaded {
                set["weight"] = plan.weight ?? 20
            }
            return set
        }
        return ["exerciseId": exercise.id.uuidString, "sets": sets]
    }

    /// What Claude changed: a higher squat 1RM, a set more on the first exercise of the first
    /// day, the second day's last exercise gone, a note on the third, and the last day dropped.
    private static func change(_ plan: inout [String: Any]) {
        if var block = plan["block"] as? [String: Any], var maxes = block["startOneRepMaxes"] as? [[String: Any]],
           !maxes.isEmpty {
            maxes[0]["valueKg"] = 145.0
            block["startOneRepMaxes"] = maxes
            plan["block"] = block
        }
        guard var weeks = plan["weeks"] as? [[String: Any]], !weeks.isEmpty,
              var days = weeks[0]["days"] as? [[String: Any]] else { return }
        if var exercises = days[0]["exercises"] as? [[String: Any]], !exercises.isEmpty,
           var sets = exercises[0]["sets"] as? [[String: Any]], let last = sets.last {
            sets.append(last)
            exercises[0]["sets"] = sets
            days[0]["exercises"] = exercises
        }
        if days.count > 1, var exercises = days[1]["exercises"] as? [[String: Any]], exercises.count > 1 {
            exercises.removeLast()
            days[1]["exercises"] = exercises
        }
        if days.count > 2 { days[2]["note"] = "Keep a rep in reserve on every set." }
        weeks[0]["days"] = days
        if weeks.count > 1, var lastDays = weeks[weeks.count - 1]["days"] as? [[String: Any]], lastDays.count > 1 {
            lastDays.removeLast()
            weeks[weeks.count - 1]["days"] = lastDays
        }
        plan["weeks"] = weeks
    }
}
#endif
