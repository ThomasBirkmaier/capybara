import Foundation
import SwiftData

/// Model operations of the block builder: create a block with default training days, append a
/// progressed iteration ("Add cycle"), and materialize a cycle's iterations.
///
/// All methods save via `context.saveChanges()`; callers own confirmation dialogs.
@MainActor
public enum BlockPlanner {

    // MARK: - Block creation

    /// Creates a block plus its first cycle "W1" (carrying `iterations`, the progression and the
    /// deload plan, issue #516)
    /// and one empty day per selected weekday, scheduled from `startDate`. No weekdays ⇒ the
    /// block starts without days (the form requires ≥1, so that's a package/test-only case).
    @discardableResult
    public static func createBlock(
        _ spec: NewBlockSpec,
        profile: AthleteProfile,
        context: ModelContext,
        snapshots: [StrengthSnapshot],
        calendar: Calendar = .current
    ) -> TrainingBlock {
        let block = insertBlock(spec, profile: profile, context: context, snapshots: snapshots, calendar: calendar)

        let cycle = TrainingCycle()
        cycle.name = "W1"
        cycle.iterations = max(1, spec.iterations)
        cycle.progressionType = spec.mainProgression
        cycle.progressionConfig = spec.mainConfig
        if let accessoryProgression = spec.accessoryProgression {
            cycle.accessoryProgressionType = accessoryProgression
        }
        if let accessoryConfig = spec.accessoryConfig {
            cycle.accessoryProgressionConfig = accessoryConfig
        }
        cycle.deloadPlan = spec.deload
        cycle.sortOrder = 0
        cycle.isRoot = true
        cycle.block = block
        block.cycles.append(cycle)
        context.insert(cycle)

        let normalized = TrainingWeekdaySchedule.normalized(spec.weekdays)
        let dates = normalized.isEmpty ? [] : TrainingWeekdaySchedule.dates(
            count: normalized.count, startingAt: block.startDate,
            weekdays: normalized, calendar: calendar
        )
        for (index, date) in dates.enumerated() {
            let day = TrainingDay()
            day.date = date
            day.sortOrder = index
            day.iterationIndex = 0
            day.cycle = cycle
            cycle.days.append(day)
            context.insert(day)
        }

        context.saveChanges()
        return block
    }

    // MARK: - Cycles & iterations

    /// Appends one progressed cycle to the block: a single-step progressed copy of the previous
    /// cycle's template days (one new microcycle). Returns `nil` only when the block has no cycle
    /// to progress from — which never happens in the app, since the root cycle is undeletable.
    @discardableResult
    public static func addCycle(
        to block: TrainingBlock,
        context: ModelContext,
        calendar: Calendar = .current
    ) -> TrainingCycle? {
        let sortOrder = block.cycles.count
        guard let previous = block.sortedCycles.last else { return nil }
        // Issue #516: a deload week is no base to progress from. The new week continues from the
        // last ordinary week, but is dated after the last week of the block.
        let source = block.sortedCycles.last { !$0.isDeloadWeek } ?? previous

        let templates = templateDays(of: source)
        let lastDates = templateDays(of: previous).map(\.date)
        let lastDate = lastDates.max() ?? templates.map(\.date).max() ?? block.startDate
        // A week named without a number ("Deload", from a Claude plan) would hand its name on.
        let nextName = nextCycleName(after: previous.name)
        let plan = NewCyclePlan(
            name: nextName == previous.name ? "W\(sortOrder + 1)" : nextName, source: source,
            sortOrder: sortOrder, generatedFrom: nil, templateDays: templates, steps: 1, deload: nil
        )
        let cycle: TrainingCycle
        if block.defaultTrainingWeekdays.isEmpty {
            let shift = (calendar.dateComponents(
                [.day], from: templates.map(\.date).min() ?? block.startDate, to: lastDate
            ).day ?? 0) + 1
            cycle = insertCycle(plan, into: block, context: context) {
                calendar.date(byAdding: .day, value: shift, to: $0.date) ?? $0.date
            }
        } else {
            // Review 18: the week after where the last week's sessions were planned, not after a
            // session moved later or earlier.
            let planned = plannedStrengthDates(
                of: previous, weekdays: block.defaultTrainingWeekdays, calendar: calendar
            )
            let lastPlanned = planned.values.max() ?? lastDate
            let start = calendar.date(byAdding: .day, value: 1, to: lastPlanned) ?? block.startDate
            // The weekdays are the strength schedule. Ride days (issue #446) don't take a weekday
            // slot: they keep their weekday and move by the cycle's length in whole weeks.
            let strengthTemplates = templates.filter { !$0.isCycling }
            let scheduledDates = TrainingWeekdaySchedule.dates(
                count: strengthTemplates.count,
                startingAt: start,
                weekdays: block.defaultTrainingWeekdays,
                calendar: calendar
            )
            let dateByTemplateId = Dictionary(
                zip(strengthTemplates.map(\.id), scheduledDates), uniquingKeysWith: { first, _ in first }
            )
            let rideShift = 7 * rideShiftWeeks(templates: templates, calendar: calendar)
                + 7 * weeksBetween(source, previous, calendar: calendar)
            cycle = insertCycle(plan, into: block, context: context) { templateDay in
                if templateDay.isCycling {
                    return calendar.date(byAdding: .day, value: rideShift, to: templateDay.date)
                        ?? templateDay.date
                }
                return dateByTemplateId[templateDay.id] ?? templateDay.date
            }
        }
        // Issue #499: a hand-added week is one week; inheriting the previous cycle's
        // `iterations` made it look like a pattern still waiting to be rolled out.
        cycle.iterations = 1

        context.saveChanges()
        return cycle
    }

    /// Whether "Materialize" applies: needs repetitions, template days, and must not itself
    /// be a generated cycle.
    public static func canMaterialize(_ cycle: TrainingCycle) -> Bool {
        cycle.iterations > 1 && !templateDays(of: cycle).isEmpty
            && cycle.generatedFromCycleId == nil
    }

    /// What a `materialize` run did, so the caller can tell the athlete about weeks it left alone.
    public struct MaterializeResult: Equatable, Sendable {
        /// Generated cycles kept as they were because they (or a cycle before them) already hold
        /// training data — never deleted or regenerated (issue #500).
        public let keptCount: Int
        /// Generated cycles (re)created by this run.
        public let createdCount: Int
        /// The calendar entries of the replaced weeks' days, for the app to remove (review 57).
        public let removedEventIdentifiers: [String]

        public init(keptCount: Int, createdCount: Int, removedEventIdentifiers: [String] = []) {
            self.keptCount = keptCount
            self.createdCount = createdCount
            self.removedEventIdentifiers = removedEventIdentifiers
        }
    }

    /// The cycles previously generated from `cycle`, in block order.
    static func generatedCycles(of cycle: TrainingCycle, in block: TrainingBlock) -> [TrainingCycle] {
        block.cycles
            .filter { $0.generatedFromCycleId == cycle.id }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    /// How many of the cycles generated from `cycle` a re-run of `materialize` keeps untouched:
    /// all of them up to and including the last one holding training data (`hasTrainingRecord`),
    /// which no plan operation deletes without warning (issue #500). 0 when none does.
    /// The confirmation dialog uses it to say which weeks stay as they are.
    public static func keptOnRematerialize(_ cycle: TrainingCycle, in block: TrainingBlock) -> Int {
        generatedCycles(of: cycle, in: block).lastIndex(where: \.hasTrainingRecord).map { $0 + 1 } ?? 0
    }

    /// Expands the cycle's `iterations` into separate sibling cycles placed right after it — like
    /// pressing "Add cycle" once per repetition — with the chosen progression applied per
    /// iteration. Re-running after editing the template (or `iterations`) replaces the cycles it
    /// previously generated, but **never one that holds training data** (issue #500): the
    /// generated cycles up to and including the last one with data are kept untouched (training
    /// runs in order, so that's a prefix — a plain week between two trained ones is kept too
    /// rather than regenerated out of order), and only the iterations after them are recreated.
    @discardableResult
    public static func materialize(
        _ cycle: TrainingCycle,
        in block: TrainingBlock,
        context: ModelContext,
        calendar: Calendar = .current
    ) -> MaterializeResult {
        let template = templateDays(of: cycle)
        guard canMaterialize(cycle) else { return MaterializeResult(keptCount: 0, createdCount: 0) }

        // Split the siblings previously generated from this cycle into the kept prefix (up to the
        // last one with training data) and the stale rest, which is replaced.
        let generated = generatedCycles(of: cycle, in: block)
        let keptCount = keptOnRematerialize(cycle, in: block)
        let kept = Array(generated.prefix(keptCount))
        let removedEvents = generated.dropFirst(keptCount).flatMap(\.sortedDays).compactMap(\.calendarEventIdentifier)
        for old in generated.dropFirst(keptCount) {
            block.cycles.removeAll { $0.id == old.id }
            context.delete(old)
        }

        // Re-pack survivors to contiguous 0..<n before opening the gap below, mirroring
        // deleteCycle — without this a re-run re-shifts already-shifted trailing
        // siblings and breaks the count == last+1 invariant addCycle/createBlock rely on.
        for (index, remaining) in block.sortedCycles.enumerated() {
            remaining.sortOrder = index
        }

        // Iteration 0 is the template itself; the kept cycles are iterations 1...keptCount.
        let firstNewIteration = keptCount + 1
        guard firstNewIteration < cycle.iterations else {
            context.saveChanges()
            return MaterializeResult(keptCount: keptCount, createdCount: 0, removedEventIdentifiers: removedEvents)
        }

        // Review 18: from where the template's sessions were planned, so a session trained a day
        // late doesn't move it in every created week or stretch the weeks apart.
        let planned = plannedStrengthDates(of: cycle, weekdays: block.defaultTrainingWeekdays, calendar: calendar)
        let span = spanDays(of: template.map { planned[$0.id] ?? $0.date }, from: block.startDate, calendar: calendar)

        // Open a gap right after the source (or its last kept sibling) so the new cycles slot in
        // before any later cycle.
        let insertBase = (kept.last?.sortOrder ?? cycle.sortOrder) + 1
        let newCount = cycle.iterations - firstNewIteration
        let keptIDs = Set(kept.map(\.id))
        for sibling in block.cycles
        where sibling.id != cycle.id && !keptIDs.contains(sibling.id) && sibling.sortOrder >= insertBase {
            sibling.sortOrder += newCount
        }

        var name = kept.last?.name ?? cycle.name
        let deload = cycle.deloadPlan
        for iteration in firstNewIteration..<cycle.iterations {
            name = nextCycleName(after: name)
            let shift = ProgressionGenerator.dayShift(iteration: iteration, baseSpanDays: span)
            // Issue #516: a deload week keeps the progression reached so far, lightened by the rule.
            let isDeload = deload?.isDeload(week: iteration + 1) ?? false
            insertCycle(
                NewCyclePlan(
                    name: name, source: cycle, sortOrder: insertBase + iteration - firstNewIteration,
                    generatedFrom: cycle.id, templateDays: template,
                    steps: BlockWeeks.progressionSteps(iteration: iteration, deload: deload),
                    deload: isDeload ? deload?.rule : nil
                ),
                into: block, context: context
            ) { day in
                let base = planned[day.id] ?? day.date
                return calendar.date(byAdding: .day, value: shift, to: base) ?? base
            }
        }

        context.saveChanges()
        return MaterializeResult(keptCount: keptCount, createdCount: newCount, removedEventIdentifiers: removedEvents)
    }

    /// Whether "Delete cycle" applies. Generated (materialized) cycles are always safe to remove.
    /// Among the user-authored cycles the block's root is protected, so a block can never be
    /// reduced to zero cycles. For blocks predating the root marker (none flagged) the last
    /// remaining authored cycle is kept as a safety net (a block is never emptied).
    public static func canDeleteCycle(_ cycle: TrainingCycle, in block: TrainingBlock) -> Bool {
        if cycle.generatedFromCycleId != nil { return true }
        let authored = block.cycles.filter { $0.generatedFromCycleId == nil }
        if authored.contains(where: { $0.isRoot }) { return !cycle.isRoot }
        return authored.count > 1
    }

    /// Whether the block screen offers "Delete week" (issue #995): `canDeleteCycle`, and nothing of
    /// the week has been trained, so logged sets and rides never go with a tap. Imports keep
    /// `canDeleteCycle` alone.
    public static func offersDeleteWeek(_ cycle: TrainingCycle, in block: TrainingBlock) -> Bool {
        canDeleteCycle(cycle, in: block) && !cycle.hasTrainingRecord
    }

    /// Deletes a cycle (cascading to its days and logged sets) and closes the `sortOrder` gap it
    /// leaves, keeping the survivors contiguous (0..<n). Refuses to delete a protected cycle (see
    /// `canDeleteCycle`), so the block can't be emptied. Returns the calendar entries its days
    /// were linked to, for the app to remove (none when it refused).
    @discardableResult
    public static func deleteCycle(
        _ cycle: TrainingCycle,
        from block: TrainingBlock,
        context: ModelContext
    ) -> [String] {
        guard canDeleteCycle(cycle, in: block) else { return [] }
        let eventIdentifiers = cycle.sortedDays.compactMap(\.calendarEventIdentifier)
        // Issue #516: a deleted generated week is a week fewer in the plan, not one still waiting
        // to be created — otherwise "Create weeks" would offer it again.
        if let sourceID = cycle.generatedFromCycleId,
           let source = block.cycles.first(where: { $0.id == sourceID }), source.iterations > 1 {
            source.iterations -= 1
        }
        block.cycles.removeAll { $0.id == cycle.id }
        context.delete(cycle)
        // Re-pack the survivors so sortOrder stays contiguous (0..<n) in their current order.
        for (index, remaining) in block.sortedCycles.enumerated() {
            remaining.sortOrder = index
        }
        context.saveChanges()
        return eventIdentifiers
    }

    /// What deleting `block` takes with it, for the confirmation; the rides `deleteBlock` keeps
    /// aren't in it.
    public static func deletionLoss(of block: TrainingBlock) -> TrainingLoss {
        let kept = Set(RideTabStart.ridesToKeep(of: block).map(\.id))
        return TrainingLoss(of: block.allDays.filter { !kept.contains($0.id) })
    }

    /// Deletes a block with its cycles, days and logged sets (cascade); the athlete's 1RM history
    /// stays (`StrengthSnapshot` has no block relation), and so do rides from the Ride tab, which
    /// only happened to fall into the block's weeks (issue #1114). Returns the calendar entries its days
    /// were linked to, for the app to remove: `CalendarSync` only walks days that still exist,
    /// so an entry left behind here would never be found again.
    public static func deleteBlock(_ block: TrainingBlock, context: ModelContext) -> [String] {
        RideTabStart.keepRides(of: block, context: context)
        let eventIdentifiers = block.allDays.compactMap(\.calendarEventIdentifier)
        context.delete(block)
        context.saveChanges()
        return eventIdentifiers
    }

    /// "Close block" (issue #461): closes `block` by hand, every day keeping its status, and
    /// unlinks the calendar entries of its planned days from `today` on, which it no longer
    /// reaches (review 57). Returns those entries for the app to remove; a trained, skipped or
    /// missed day keeps its own. Reopening leaves the days without an entry, to add again.
    @discardableResult
    public static func close(
        _ block: TrainingBlock, today: Date = Date(), context: ModelContext, calendar: Calendar = .current
    ) -> [String] {
        let todayStart = calendar.startOfDay(for: today)
        var eventIdentifiers: [String] = []
        for day in block.allDays where day.status == .planned && day.date >= todayStart {
            guard let identifier = day.calendarEventIdentifier else { continue }
            eventIdentifiers.append(identifier)
            day.calendarEventIdentifier = nil
        }
        block.isClosed = true
        context.saveChanges()
        return eventIdentifiers
    }

    // MARK: - Shared pieces

    /// The cycle's own (non-generated) days, in sort order — what progression copies from.
    /// How many whole weeks a weekday-scheduled cycle spans, at least one — the distance a ride
    /// day moves into the next cycle so it keeps its weekday.
    static func rideShiftWeeks(templates: [TrainingDay], calendar: Calendar) -> Int {
        let dates = templates.map { calendar.startOfDay(for: $0.date) }
        guard let first = dates.min(), let last = dates.max() else { return 1 }
        let span = calendar.dateComponents([.day], from: first, to: last).day ?? 0
        return max(1, Int((Double(span + 1) / 7).rounded(.up)))
    }

    /// Whole weeks from `earlier`'s first day to `later`'s (0 when they are the same cycle) — how
    /// much further a ride copied from `earlier` moves when a week is added after `later`.
    static func weeksBetween(_ earlier: TrainingCycle, _ later: TrainingCycle, calendar: Calendar) -> Int {
        guard earlier.id != later.id,
              let from = templateDays(of: earlier).map(\.date).min(),
              let to = templateDays(of: later).map(\.date).min() else { return 0 }
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: from), to: calendar.startOfDay(for: to)
        ).day ?? 0
        return max(0, Int((Double(days) / 7).rounded()))
    }

    /// The cycle's own planned pattern. Rides started from the Ride tab (`rideOrigin`, issue
    /// #464) join a running cycle with iteration 0 too, but were never part of the plan, so they
    /// are never copied into new weeks.
    static func templateDays(of cycle: TrainingCycle) -> [TrainingDay] {
        cycle.days.filter { $0.iterationIndex == 0 && $0.rideOrigin == nil }.sorted { $0.sortOrder < $1.sortOrder }
    }

    /// "W1" → "W2", "Week 3" → "Week 4"; names without a trailing number stay unchanged.
    nonisolated public static func nextCycleName(after name: String) -> String {
        let pattern = #/^(.+?)(\d+)$/#
        if let match = name.wholeMatch(of: pattern),
           let number = Int(match.2) {
            return "\(match.1)\(number + 1)"
        }
        return name
    }

    /// Inputs for `insertCycle`, grouped so both call sites (add a cycle / materialize the
    /// repetitions) stay readable. `source` supplies the iterations and progression to copy.
    private struct NewCyclePlan {
        let name: String
        let source: TrainingCycle
        let sortOrder: Int
        let generatedFrom: UUID?
        let templateDays: [TrainingDay]
        /// Progression steps from the template (issue #516: deload weeks don't count).
        let steps: Int
        /// Set for a deload week: the rule that lightens it.
        let deload: DeloadRule?
    }

    /// Builds and inserts a cycle into the block, copying `spec.templateDays` with the source
    /// cycle's progression applied at `spec.iteration` and `dateFor` mapping each template day to
    /// its date. The new cycle's own days are template (iterationIndex 0) days, so it is fully
    /// editable like any other cycle.
    @discardableResult
    private static func insertCycle(
        _ spec: NewCyclePlan,
        into block: TrainingBlock,
        context: ModelContext,
        dateFor: (TrainingDay) -> Date
    ) -> TrainingCycle {
        let cycle = TrainingCycle()
        cycle.name = spec.name
        cycle.iterations = spec.source.iterations
        cycle.progressionType = spec.source.progressionType
        cycle.progressionConfig = spec.source.progressionConfig
        // Copy the raw accessory fields so nil (= follow main) survives as nil.
        cycle.accessoryProgressionRawValue = spec.source.accessoryProgressionRawValue
        cycle.accessoryProgressionData = spec.source.accessoryProgressionData
        cycle.sortOrder = spec.sortOrder
        cycle.generatedFromCycleId = spec.generatedFrom
        if spec.deload != nil { cycle.isDeload = true }
        cycle.block = block
        block.cycles.append(cycle)
        context.insert(cycle)

        for (index, templateDay) in spec.templateDays.enumerated() {
            let day = TrainingDay()
            day.date = dateFor(templateDay)
            day.note = templateDay.note
            day.copyRidePlan(from: templateDay)
            day.sortOrder = index
            day.iterationIndex = 0
            day.cycle = cycle
            cycle.days.append(day)
            context.insert(day)
            let step = ProgressionStep(source: spec.source, iteration: spec.steps, deload: spec.deload)
            copyExercises(from: templateDay, to: day, applying: step, context: context)
        }
        return cycle
    }

    /// One progression application at a 0-based iteration, split by exercise class: main lifts
    /// and accessories can progress via different mechanisms (e.g. RPE vs. more reps).
    private struct ProgressionStep {
        let mainType: ProgressionType
        let mainConfig: ProgressionConfig
        let accessoryType: ProgressionType
        let accessoryConfig: ProgressionConfig
        let iteration: Int
        let deload: DeloadRule?

        init(source: TrainingCycle, iteration: Int, deload: DeloadRule?) {
            mainType = source.progressionType
            mainConfig = source.progressionConfig
            accessoryType = source.accessoryProgressionType
            accessoryConfig = source.accessoryProgressionConfig
            self.iteration = iteration
            self.deload = deload
        }
    }

    /// Copies a template day's exercises onto `newDay`, applying the iteration's progression —
    /// the main-lift rule or the accessory rule, chosen per exercise. Variations (base × factor)
    /// take the main-lift path like real main lifts — their targets are 1RM-derived, so "more
    /// weight" means a lower RIR, not absolute kilograms.
    private static func copyExercises(
        from templateDay: TrainingDay, to newDay: TrainingDay,
        applying step: ProgressionStep, context: ModelContext
    ) {
        // An exercise added at the gym only for logging plans no sets (`addExtra`): it belongs to
        // the session it was done in, not to the plan of the next week (review 25).
        for templateExercise in templateDay.sortedExercises where templateExercise.plannedSets > 0 {
            let isMain = OneRepMax.treatAsMainLift(templateExercise.exercise)
            let isLoaded = templateExercise.exercise?.isLoaded ?? true
            let base = ProgressionGenerator.ExercisePlan(
                plannedSets: templateExercise.plannedSets,
                plannedReps: templateExercise.plannedReps,
                targetRPE: templateExercise.targetRPE,
                plannedWeightManual: templateExercise.plannedWeightManual,
                isMainLift: isMain,
                isLoaded: isLoaded,
                isAddedWeight: templateExercise.exercise?.load == .bodyweightPlus,
                setPlans: templateExercise.setPlanOverrides
            )
            let progressed = ProgressionGenerator.plan(
                base: base,
                type: isMain ? step.mainType : step.accessoryType,
                config: isMain ? step.mainConfig : step.accessoryConfig,
                iteration: step.iteration
            )
            let plan = step.deload.map { ProgressionGenerator.deloaded(progressed, rule: $0) } ?? progressed
            let newExercise = PlannedExercise()
            newExercise.exercise = templateExercise.exercise
            newExercise.exerciseNameSnapshot = templateExercise.exerciseNameSnapshot
            newExercise.plannedSets = plan.plannedSets
            newExercise.plannedReps = plan.plannedReps
            newExercise.targetRPE = plan.targetRPE
            newExercise.plannedWeightManual = plan.plannedWeightManual
            newExercise.plannedDurationManual = templateExercise.plannedDurationManual
            newExercise.setPlanOverrides = plan.setPlans
            newExercise.note = templateExercise.note
            newExercise.sortOrder = templateExercise.sortOrder
            newExercise.day = newDay
            newDay.exercises.append(newExercise)
            context.insert(newExercise)
        }
    }
}
