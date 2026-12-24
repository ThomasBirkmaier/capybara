import Foundation
import SwiftData

/// Issue #412: "Repeat block" — a new block from a closed one, the earlier block left untouched.
///
/// Two ways, depending on how the earlier block was built:
/// - **From week 1** (its weeks were created from week 1, or it has a single week): the block
///   form is filled with its week count, progression and deload, and its week 1 is copied. The
///   weeks are then created as for any new block (#516).
/// - **Every week** (each week was planned on its own, e.g. by Claude): every week is copied as it
///   was, deload marks included, moved to the new start by whole weeks.
///
/// Main lifts keep their RPE plan: their weights come from the 1RM, which the new block freezes
/// anew at its start, so a new 1RM raises them by itself. Other exercises with a planned weight
/// start from the weight last reached: their heaviest planned set of week 1 moves to the heaviest
/// completed set of the last ordinary week that logged them, plus one step of the new block's
/// progression when it is built from week 1; every other set and week moves by the same amount,
/// so ramps and heavy/light days keep their shape. Exercises no longer in the library, and
/// exercises only added at the gym, aren't copied.
@MainActor
public enum BlockRepeater {

    public enum Mode: Equatable, Sendable {
        case fromWeekOne, everyWeek
    }

    /// What the form shows before "Create".
    public struct Prefill {
        public var name: String
        public var weekdays: [Int]
        public var weeks: Int
        public var mainProgression: ProgressionType
        public var mainConfig: ProgressionConfig
        public var accessoryProgression: ProgressionType
        public var accessoryConfig: ProgressionConfig
        public var deload: DeloadPlan?
        public var mode: Mode
    }

    /// Hand-planned weeks (none generated from another) are copied one by one; everything else
    /// is rebuilt from week 1 and the block's rule.
    public static func mode(of source: TrainingBlock) -> Mode {
        let cycles = source.sortedCycles
        guard cycles.count > 1 else { return .fromWeekOne }
        return cycles.contains { $0.generatedFromCycleId != nil } ? .fromWeekOne : .everyWeek
    }

    public static func prefill(for source: TrainingBlock) -> Prefill {
        let cycles = source.sortedCycles
        let root = rootCycle(of: source)
        // A single week whose weeks were never created still says how long the block was meant to be.
        let plannedWeeks = cycles.count == 1 ? max(1, root?.iterations ?? 1) : cycles.count
        let deloadWeeks = cycles.enumerated().filter { $0.element.isDeloadWeek }.map { $0.offset + 1 }
        // The weeks marked in the earlier block win; the stored rule is kept.
        let deload = root?.deloadPlan.map { plan in
            DeloadPlan(weeks: deloadWeeks.isEmpty ? plan.weeks : deloadWeeks, rule: plan.rule)
        } ?? (deloadWeeks.isEmpty ? nil : DeloadPlan(weeks: deloadWeeks))
        let weeks = min(max(plannedWeeks, BlockWeeks.weeksRange.lowerBound), BlockWeeks.weeksRange.upperBound)
        return Prefill(
            name: nextName(after: source.name),
            weekdays: source.defaultTrainingWeekdays.isEmpty
                ? weekdays(of: root) : source.defaultTrainingWeekdays,
            weeks: weeks,
            mainProgression: root?.progressionType ?? .none,
            mainConfig: root?.progressionConfig ?? ProgressionConfig(),
            accessoryProgression: root?.accessoryProgressionType ?? .none,
            accessoryConfig: root?.accessoryProgressionConfig ?? ProgressionConfig(),
            deload: deload,
            mode: mode(of: source)
        )
    }

    /// "Hypertrophy" → "Hypertrophy · 2", "Hypertrophy · 2" → "Hypertrophy · 3".
    nonisolated public static func nextName(after name: String) -> String {
        let pattern = #/^(.+) · (\d+)$/#
        if let match = name.wholeMatch(of: pattern), let number = Int(match.2) {
            return "\(match.1) · \(number + 1)"
        }
        return name.isEmpty ? name : "\(name) · 2"
    }

    /// Builds the new block. `spec` carries what the form shows (name, start, weekdays and, from
    /// week 1, weeks, progression and deload); in `.everyWeek` mode only name, start and weekdays
    /// count. Saves when done (the week-1 path also saves inside `createBlock`).
    @discardableResult
    public static func repeatBlock(
        _ source: TrainingBlock,
        spec: BlockPlanner.NewBlockSpec,
        profile: AthleteProfile,
        context: ModelContext,
        snapshots: [StrengthSnapshot],
        calendar: Calendar = .current
    ) -> TrainingBlock {
        let mode = mode(of: source)
        let step = mode == .fromWeekOne && spec.accessoryProgression == .moreWeight
            ? (spec.accessoryConfig?.weightDeltaAbsolute ?? 0) : 0
        let offsets = weightOffsets(in: source, step: step)
        let block: TrainingBlock
        switch mode {
        case .fromWeekOne:
            block = BlockPlanner.createBlock(
                spec, profile: profile, context: context, snapshots: snapshots, calendar: calendar
            )
            if let from = rootCycle(of: source), let to = block.sortedCycles.first {
                let copy = CopyContext(
                    shift: weekShift(from: source, to: block, calendar: calendar),
                    offsets: offsets, context: context, calendar: calendar
                )
                copyWeekOne(from: from, to: to, copy)
            }
        case .everyWeek:
            block = BlockPlanner.insertBlock(
                spec, profile: profile, context: context, snapshots: snapshots, calendar: calendar
            )
            let copy = CopyContext(
                shift: weekShift(from: source, to: block, calendar: calendar),
                offsets: offsets, context: context, calendar: calendar
            )
            for (index, cycle) in source.sortedCycles.enumerated() {
                copyWeek(cycle, index: index, into: block, copy)
            }
        }
        block.repeatedFromBlockId = source.id
        context.saveChanges()
        return block
    }

    // MARK: - Weights

    /// Per catalog exercise: how much its planned weights move — the heaviest completed set of the
    /// last ordinary week that logged it, plus `step`, minus its heaviest planned set in week 1.
    /// Only exercises with a planned weight in week 1 that aren't 1RM-planned, and only when the
    /// earlier block logged them.
    static func weightOffsets(in source: TrainingBlock, step: Double) -> [UUID: Double] {
        let firstPlanned = firstPlannedWeights(in: source)
        var reached: [UUID: Double] = [:]
        // A later ordinary week replaces an earlier one; a deload week doesn't count.
        for cycle in source.sortedCycles where !cycle.isDeloadWeek {
            reached.merge(loggedTops(in: cycle, tracking: firstPlanned)) { _, later in later }
        }
        return firstPlanned.reduce(into: [:]) { result, entry in
            guard let last = reached[entry.key] else { return }
            let delta = last + step - entry.value
            if delta != 0 { result[entry.key] = delta }
        }
    }

    /// The heaviest planned set per catalog exercise in week 1 (weight-planned, not 1RM-planned).
    private static func firstPlannedWeights(in source: TrainingBlock) -> [UUID: Double] {
        var firstPlanned: [UUID: Double] = [:]
        for day in rootCycle(of: source)?.sortedDays ?? [] where !day.isCycling {
            for planned in day.sortedExercises {
                guard let exercise = planned.exercise, !OneRepMax.treatAsMainLift(exercise),
                      let top = planned.resolvedSetPlans.compactMap(\.weight).max(), top > 0 else { continue }
                firstPlanned[exercise.id] = max(firstPlanned[exercise.id] ?? 0, top)
            }
        }
        return firstPlanned
    }

    /// The heaviest completed set per tracked catalog exercise in one week.
    private static func loggedTops(in cycle: TrainingCycle, tracking firstPlanned: [UUID: Double]) -> [UUID: Double] {
        var weekTop: [UUID: Double] = [:]
        for day in cycle.sortedDays where !day.isCycling {
            for planned in day.sortedExercises {
                guard let exercise = planned.exercise, firstPlanned[exercise.id] != nil else { continue }
                // A swap at the gym logged another exercise; its weights say nothing here.
                guard planned.effectiveExercise?.id == exercise.id,
                      let top = topCompletedWeight(planned) else { continue }
                weekTop[exercise.id] = max(weekTop[exercise.id] ?? 0, top)
            }
        }
        return weekTop
    }

    private static func topCompletedWeight(_ planned: PlannedExercise) -> Double? {
        planned.loggedSets.filter { $0.completedAt != nil && $0.weight > 0 }.map(\.weight).max()
    }

    private static func shifted(_ planned: PlannedExercise, by delta: Double) {
        if let weight = planned.plannedWeightManual, weight > 0 {
            planned.plannedWeightManual = max(0, weight + delta)
        }
        let overrides = planned.setPlanOverrides
        guard overrides.contains(where: { ($0.weight ?? 0) > 0 }) else { return }
        planned.setPlanOverrides = overrides.map { plan in
            var moved = plan
            if let weight = plan.weight, weight > 0 { moved.weight = max(0, weight + delta) }
            return moved
        }
    }

    // MARK: - Copying

    /// What every copied week shares: the shift in days, the weight offsets, the context.
    private struct CopyContext {
        let shift: Int
        let offsets: [UUID: Double]
        let context: ModelContext
        let calendar: Calendar
    }

    private static func rootCycle(of block: TrainingBlock) -> TrainingCycle? {
        block.sortedCycles.first { $0.isRoot } ?? block.sortedCycles.first
    }

    private static func weekdays(of cycle: TrainingCycle?) -> [Int] {
        let calendar = Calendar.current
        let days = cycle?.sortedDays.filter { !$0.isCycling }
            .map { calendar.component(.weekday, from: $0.date) } ?? []
        let normalized = TrainingWeekdaySchedule.normalized(days)
        return normalized.isEmpty ? TrainingWeekdaySchedule.defaultWeekdays : normalized
    }

    /// Whole weeks from the earlier block's start week to the new one's, in days.
    static func weekShift(from source: TrainingBlock, to block: TrainingBlock, calendar: Calendar) -> Int {
        let from = TrainingWeekdaySchedule.mondayOfWeek(for: source.startDate, calendar: calendar)
        let to = TrainingWeekdaySchedule.mondayOfWeek(for: block.startDate, calendar: calendar)
        let days = calendar.dateComponents([.day], from: from, to: to).day ?? 0
        return Int((Double(days) / 7).rounded()) * 7
    }

    /// Week 1 onto the new block's empty week 1: strength days by their place in the week (the
    /// form's weekdays may differ), rides on their own weekday.
    private static func copyWeekOne(from source: TrainingCycle, to target: TrainingCycle, _ copy: CopyContext) {
        let shift = copy.shift, offsets = copy.offsets, context = copy.context, calendar = copy.calendar
        let templates = BlockPlanner.templateDays(of: source)
        let strength = templates.filter { !$0.isCycling }
        let targets = target.sortedDays.filter { !$0.isCycling }
        for (index, template) in strength.enumerated() {
            // More planned days than picked weekdays: the extra day keeps its own weekday.
            let day = targets.indices.contains(index) ? targets[index] : newDay(in: target, context: context)
            if !targets.indices.contains(index) {
                day.date = calendar.date(byAdding: .day, value: shift, to: template.date) ?? template.date
            }
            day.note = template.note
            copyExercises(from: template, to: day, offsets: offsets, context: context)
        }
        for ride in templates where ride.isCycling {
            let day = newDay(in: target, context: context)
            day.date = calendar.date(byAdding: .day, value: shift, to: ride.date) ?? ride.date
            day.note = ride.note
            day.copyRidePlan(from: ride)
        }
        renumber(target)
    }

    /// One whole week, as it was planned.
    private static func copyWeek(
        _ source: TrainingCycle, index: Int, into block: TrainingBlock, _ copy: CopyContext
    ) {
        let shift = copy.shift, offsets = copy.offsets, context = copy.context, calendar = copy.calendar
        let cycle = TrainingCycle()
        cycle.name = source.name
        cycle.sortOrder = index
        cycle.isRoot = index == 0
        cycle.iterations = 1
        cycle.progressionType = source.progressionType
        cycle.progressionConfig = source.progressionConfig
        cycle.accessoryProgressionRawValue = source.accessoryProgressionRawValue
        cycle.accessoryProgressionData = source.accessoryProgressionData
        cycle.isDeload = source.isDeload
        cycle.block = block
        block.cycles.append(cycle)
        context.insert(cycle)
        for template in BlockPlanner.templateDays(of: source) {
            let day = newDay(in: cycle, context: context)
            day.date = calendar.date(byAdding: .day, value: shift, to: template.date) ?? template.date
            day.note = template.note
            day.copyRidePlan(from: template)
            // Issue #1062: a week scales no rides any more; a ride copied from an older week of a
            // percentage carries the sum it was planned at as its own.
            if template.rideTemplateId != nil {
                let percent = template.effectiveRidePlanPercent
                day.ridePlanPercent = percent == 0 ? nil : percent
            }
            if !template.isCycling {
                copyExercises(from: template, to: day, offsets: offsets, context: context)
            }
        }
        renumber(cycle)
    }

    private static func newDay(in cycle: TrainingCycle, context: ModelContext) -> TrainingDay {
        let day = TrainingDay()
        day.sortOrder = cycle.days.count
        day.iterationIndex = 0
        day.cycle = cycle
        cycle.days.append(day)
        context.insert(day)
        return day
    }

    /// The planned exercises only — never a gym-time substitute, nothing logged (#85).
    private static func copyExercises(
        from template: TrainingDay, to day: TrainingDay, offsets: [UUID: Double], context: ModelContext
    ) {
        // An exercise added at the gym only for logging has no planned sets (`addExtra`).
        for original in template.sortedExercises where original.plannedSets > 0 {
            guard let exercise = original.exercise else { continue }
            let planned = PlannedExercise()
            planned.exercise = exercise
            planned.plannedSets = original.plannedSets
            planned.plannedReps = original.plannedReps
            planned.targetRPE = original.targetRPE
            planned.plannedWeightManual = original.plannedWeightManual
            planned.plannedDurationManual = original.plannedDurationManual
            planned.setPlanOverrides = original.setPlanOverrides
            planned.note = original.note
            planned.sortOrder = original.sortOrder
            if let delta = offsets[exercise.id] { shifted(planned, by: delta) }
            planned.day = day
            day.exercises.append(planned)
            context.insert(planned)
        }
    }

    /// By date, a strength day before a ride on the same date, as `rescheduleRootCycle` orders.
    private static func renumber(_ cycle: TrainingCycle) {
        let ordered = cycle.days.sorted {
            if $0.date != $1.date { return $0.date < $1.date }
            if $0.isCycling != $1.isCycling { return !$0.isCycling }
            return $0.sortOrder < $1.sortOrder
        }
        for (index, day) in ordered.enumerated() { day.sortOrder = index }
    }
}
