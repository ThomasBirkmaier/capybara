import Foundation

// Issue #720: a revised block plan may update a block the athlete already has, as long as that
// block hasn't begun. The validator decides which block (if any) the plan replaces, the summary
// shows what changes, and `InterchangePlanImporter.replaceBlock` writes it.

extension InterchangePlanLibrary {
    /// Whether a plan may replace one of the athlete's blocks.
    nonisolated public enum Replaceability: String, Equatable, Sendable {
        /// Open and nothing of it has begun.
        case replaceable
        /// Something was trained: a set logged, a day done, skipped or started, a ride with a result.
        case started
        /// Closed (or the free-rides container).
        case closed
    }

    /// What a block plans, in the preview's terms (issue #720).
    nonisolated public struct BlockContent: Equatable, Sendable {
        public var weeks: [InterchangePlanSummary.WeekLine]
        /// The block's frozen 1RMs, exercise id → kg.
        public var oneRepMaxes: [UUID: Double]

        public init(weeks: [InterchangePlanSummary.WeekLine], oneRepMaxes: [UUID: Double]) {
            self.weeks = weeks
            self.oneRepMaxes = oneRepMaxes
        }
    }

    /// One of the athlete's training blocks as the replace rules see it.
    nonisolated public struct ExistingBlock: Equatable, Sendable {
        public var id: UUID
        public var name: String
        /// First and last day of all its days (strength and rides); its start date without any.
        public var firstDay: Date
        public var lastDay: Date
        public var replaceability: Replaceability
        /// What the block plans now, for the preview's old → new list. Only the app fills it (for
        /// a replaceable block); without it the preview shows no differences.
        public var content: BlockContent?

        public init(
            id: UUID, name: String, firstDay: Date, lastDay: Date, replaceability: Replaceability,
            content: BlockContent? = nil
        ) {
            self.id = id
            self.name = name
            self.firstDay = firstDay
            self.lastDay = lastDay
            self.replaceability = replaceability
            self.content = content
        }
    }
}

/// The block a validated plan replaces (issue #720).
nonisolated public struct InterchangeBlockReplacement: Equatable, Sendable {
    public var blockId: UUID
    public var blockName: String
    public var firstDay: Date
    public var lastDay: Date
    /// The plan names the block in `replacesBlockId`. Otherwise the validator found it by name and
    /// first day, or as the one block the plan overlaps, and the preview only offers the update.
    public var isExplicit: Bool

    public init(blockId: UUID, blockName: String, firstDay: Date, lastDay: Date, isExplicit: Bool) {
        self.blockId = blockId
        self.blockName = blockName
        self.firstDay = firstDay
        self.lastDay = lastDay
        self.isExplicit = isExplicit
    }

    init(_ block: InterchangePlanLibrary.ExistingBlock, isExplicit: Bool) {
        self.init(
            blockId: block.id, blockName: block.name, firstDay: block.firstDay, lastDay: block.lastDay,
            isExplicit: isExplicit
        )
    }
}

// MARK: - Validation

extension InterchangePlanValidator.Run {

    /// The block the plan replaces: the one `replacesBlockId` names (an error when there's none
    /// or it has begun), else a block that hasn't begun with the same name and first day, else the
    /// only such block the plan overlaps. Several overlapping ones only get a warning.
    nonisolated mutating func checkReplacement() -> InterchangeBlockReplacement? {
        if let id = plan.replacesBlockId { return explicitReplacement(id) }
        let dates = plan.weeks.flatMap(\.days).map { calendar.startOfDay(for: $0.date) }
        guard let first = dates.min(), let last = dates.max() else { return nil }
        let name = InterchangePlanLibrary.normalizedName(plan.block.name)
        let candidates = library.existingBlocks.filter { $0.replaceability == .replaceable }
        if let same = candidates.first(where: {
            InterchangePlanLibrary.normalizedName($0.name) == name && calendar.startOfDay(for: $0.firstDay) == first
        }) {
            return InterchangeBlockReplacement(same, isExplicit: false)
        }
        let overlapping = candidates.filter {
            first <= calendar.startOfDay(for: $0.lastDay) && calendar.startOfDay(for: $0.firstDay) <= last
        }
        if overlapping.count == 1, let only = overlapping.first {
            return InterchangeBlockReplacement(only, isExplicit: false)
        }
        if overlapping.count > 1 {
            let names = overlapping.map { "\"\($0.name)\"" }.joined(separator: ", ")
            warning(
                .replaceAmbiguous, "block",
                "The plan overlaps several blocks that haven't begun (\(names)); set \"replacesBlockId\" "
                    + "to update one of them."
            )
        }
        return nil
    }

    private nonisolated mutating func explicitReplacement(_ id: UUID) -> InterchangeBlockReplacement? {
        let path = "replacesBlockId"
        guard let block = library.existingBlocks.first(where: { $0.id == id }) else {
            error(
                .replaceUnknownBlock, path,
                "No block with id \(id.uuidString) — use the id of a block from the export."
            )
            return nil
        }
        switch block.replaceability {
        case .replaceable:
            return InterchangeBlockReplacement(block, isExplicit: true)
        case .started:
            error(
                .replaceBlockStarted, InterchangePlanPath.join(path, block.name),
                "This block has begun (a set logged, or a day done, skipped or started), so a plan can't "
                    + "replace it. Change its open days with a revision (\"kind\": \"revision\"), or plan a new block."
            )
        case .closed:
            error(
                .replaceBlockClosed, InterchangePlanPath.join(path, block.name),
                "This block is closed; a plan can only replace a block that hasn't begun."
            )
        }
        return nil
    }
}

// MARK: - From the store

extension TrainingBlock {
    /// Issue #720: whether a Claude plan may replace this block. It may while the block is open and
    /// nothing of it has begun (`hasTrainingRecord`, a started day, a ride with a result).
    @MainActor
    public var planReplaceability: InterchangePlanLibrary.Replaceability {
        if holdsFreeRides || BlockLifecycle.isClosed(lifecycleCandidate) { return .closed }
        let begun = hasTrainingRecord || allDays.contains { $0.startedAt != nil || $0.rideResult != nil }
        return begun ? .started : .replaceable
    }
}

extension InterchangePlanLibrary.ExistingBlock {
    /// `block` as the replace rules see it, with its content for the preview when it is replaceable.
    @MainActor
    public init(_ block: TrainingBlock) {
        let days = block.allDays
        let dates = days.map(\.date)
        let replaceability = block.planReplaceability
        self.init(
            id: block.id, name: block.name,
            firstDay: dates.min() ?? block.startDate, lastDay: dates.max() ?? block.startDate,
            replaceability: replaceability,
            content: replaceability == .replaceable ? Self.content(of: block) : nil
        )
    }

    /// The block's weeks in the preview's terms, so they compare with the plan's.
    @MainActor
    static func content(of block: TrainingBlock) -> InterchangePlanLibrary.BlockContent {
        let weeks = block.sortedCycles.map { cycle in
            InterchangePlanSummary.WeekLine(name: cycle.name, days: cycle.sortedDays.map { dayLine($0) })
        }
        return InterchangePlanLibrary.BlockContent(weeks: weeks, oneRepMaxes: block.plannedOneRepMaxes)
    }

    /// Issue #762: also the old side of a revised day in the preview.
    @MainActor
    static func dayLine(_ day: TrainingDay) -> InterchangePlanSummary.DayLine {
        guard day.isCycling else {
            return InterchangePlanSummary.DayLine(
                date: day.date, note: day.note.trimmingCharacters(in: .whitespacesAndNewlines),
                exercises: day.sortedExercises.map { exerciseLine($0) }, ride: nil,
                startMinute: day.scheduledStartMinute
            )
        }
        let name = day.rideName.trimmingCharacters(in: .whitespacesAndNewlines)
        let ride = InterchangePlanSummary.RideLine(
            name: name.isEmpty ? day.rideTemplate?.name ?? "" : name,
            segments: day.previewRideSegments(profile: day.ownerPowerProfile)
        )
        return InterchangePlanSummary.DayLine(
            date: day.date, note: day.note.trimmingCharacters(in: .whitespacesAndNewlines),
            exercises: [], ride: ride, startMinute: day.scheduledStartMinute
        )
    }

    @MainActor
    private static func exerciseLine(_ slot: PlannedExercise) -> InterchangePlanSummary.ExerciseLine {
        let exercise = slot.effectiveExercise
        let target = exercise?.target ?? .reps
        let load = exercise?.load ?? .loaded
        let againstOneRepMax = OneRepMax.treatAsMainLift(exercise)
        // The same normalization the plan's rows get, so an unchanged row compares equal.
        let plans = slot.resolvedSetPlans.map { plan in
            InterchangePlan.PlannedSet(
                reps: plan.reps, rpe: plan.rpe, weight: plan.weight, durationSeconds: plan.durationSeconds,
                isAMRAP: plan.isAMRAP
            ).setPlan(target: target, load: load, plansAgainstOneRepMax: againstOneRepMax)
        }
        return InterchangePlanSummary.ExerciseLine(
            name: slot.displayName ?? "",
            isNew: false,
            target: target,
            load: load,
            plansAgainstOneRepMax: againstOneRepMax,
            setGroups: InterchangePlanSummary.grouped(plans),
            setCount: plans.count,
            note: slot.note.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}
