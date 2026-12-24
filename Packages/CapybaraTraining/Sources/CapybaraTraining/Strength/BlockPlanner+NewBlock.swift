import Foundation
import SwiftData

/// The block form's input and the bare block it creates — split out of `BlockPlanner` to keep
/// the type's body short; shared by "New block" (#516) and "Repeat block" (#412).
@MainActor
extension BlockPlanner {

    /// The name the block form suggests for a new block (issue #1099), so "Create" works without
    /// the keyboard: "Block n", n one more than the athlete's blocks, counted on past a name that
    /// is already taken (case and surrounding spaces don't count).
    public static func suggestedName(existing names: [String]) -> String {
        let taken = Set(names.map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
        var number = names.count + 1
        while taken.contains("block \(number)") { number += 1 }
        return "Block \(number)"
    }

    /// What the "New Block" sheet collects.
    public struct NewBlockSpec {
        public var name: String
        public var startDate: Date
        public var weekdays: [Int]
        /// The block's weeks (issue #516). Stored as the root cycle's `iterations` until
        /// "Create weeks" rolls them out.
        public var iterations: Int
        /// Issue #516: the per-week progression, split by exercise class like the cycle fields.
        public var mainProgression: ProgressionType
        public var mainConfig: ProgressionConfig
        /// nil = not pinned: the other exercises follow the main progression, like every cycle
        /// before the split (`TrainingCycle.accessoryProgressionType`). The block form pins both.
        public var accessoryProgression: ProgressionType?
        public var accessoryConfig: ProgressionConfig?
        /// Issue #516: deload weeks and rule; nil = none.
        public var deload: DeloadPlan?

        public init(
            name: String, startDate: Date, weekdays: [Int], iterations: Int,
            mainProgression: ProgressionType = .none, mainConfig: ProgressionConfig = ProgressionConfig(),
            accessoryProgression: ProgressionType? = nil,
            accessoryConfig: ProgressionConfig? = nil,
            deload: DeloadPlan? = nil
        ) {
            self.name = name
            self.startDate = startDate
            self.weekdays = weekdays
            self.iterations = iterations
            self.mainProgression = mainProgression
            self.mainConfig = mainConfig
            self.accessoryProgression = accessoryProgression
            self.accessoryConfig = accessoryConfig
            self.deload = deload
        }
    }

    /// The block itself, without cycles: name, start, weekdays, the next sort order and the
    /// main-lift 1RMs frozen at the start. Shared with "Repeat block" (issue #412).
    static func insertBlock(
        _ spec: NewBlockSpec, profile: AthleteProfile, context: ModelContext,
        snapshots: [StrengthSnapshot], calendar: Calendar
    ) -> TrainingBlock {
        let existing = (try? context.fetch(FetchDescriptor<TrainingBlock>())) ?? []
        let block = TrainingBlock()
        block.name = spec.name
        // Issue #574: a block from the form (or "Repeat block") is a draft until the athlete
        // schedules it, whatever its dates; it never starts by itself (BlockLifecycle.isDraft).
        block.isPlanningFinished = false
        block.startDate = calendar.startOfDay(for: spec.startDate)
        block.defaultTrainingWeekdays = spec.weekdays
        block.sortOrder = existing
            .filter { $0.profile?.id == profile.id }
            .map(\.sortOrder)
            .max()
            .map { $0 + 1 } ?? 0
        // Freeze the main-lift 1RMs valid at the block's start, so the whole block keeps planning
        // against them even if a max is bumped once it is under way (see
        // TrainingBlock.plannedOneRepMaxes; until then they follow the history, review 27).
        block.plannedOneRepMaxes = PhysiologyResolver.snapshot(
            for: block.startDate, in: snapshots
        )?.oneRepMaxes ?? [:]
        block.profile = profile
        context.insert(block)
        return block
    }
}
