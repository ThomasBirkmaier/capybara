import Foundation
import SwiftData

/// A microcycle template within a block. `iterations` is how many times its base days repeat;
/// `ProgressionGenerator` materializes those repetitions into concrete `TrainingDay` rows with
/// the per-iteration `ProgressionConfig` applied. After materialization the days are concrete and
/// freely editable — the progression fields stay so the cycle can be re-generated or extended.
@Model
public final class TrainingCycle {
    public var id: UUID = UUID()
    public var name: String = ""
    public var sortOrder: Int = 0
    /// How many times the cycle's base day-pattern repeats. 1 = no repetition.
    public var iterations: Int = 1

    var progressionRawValue: String = "none"
    /// Serialized `ProgressionConfig` (per-iteration deltas). Empty ⇒ default (no deltas).
    var progressionData: Data = Data()

    /// Progression for everything that is NOT a main lift (no 1RM-derived targets). nil ⇒
    /// pre-split cycle: accessories follow the main progression.
    var accessoryProgressionRawValue: String?
    /// Serialized `ProgressionConfig` for the accessory progression. nil ⇒ follow main.
    var accessoryProgressionData: Data?

    /// Set when this cycle was produced by *materializing* another cycle's iterations; holds that
    /// source cycle's `id`. nil = a user-authored cycle. Lets "Materialize" regenerate its
    /// generated siblings idempotently (delete + recreate) and keeps the action off generated cycles.
    public var generatedFromCycleId: UUID?

    /// The block's base week, created at block creation. Exactly one cycle per block has this
    /// set. The root is never deletable, so a block can't be reduced to zero cycles (which would
    /// leave it empty and unrepairable, since the planned days are a fixed reflection of the
    /// block settings). Generated and "New iteration" cycles are `false`.
    public var isRoot: Bool = false
    /// Issue #465: this week's adjustment of every library ride in percent ("W2 +2 %",
    /// "Deload −10 %"), resolved to watts only when a ride starts. nil = ±0. Since issue #1062
    /// nothing writes it: `RideWeekScaleFold` moves it into the week's rides, and each ride
    /// carries its own (`TrainingDay.ridePlanPercent`). Kept for stores and backups that hold it.
    public var rideScalePercent: Int?
    /// Issue #516: this week is a deload week. nil = not marked (every cycle created before the
    /// flag existed, and every ordinary week). Set by "Create weeks" from the block's deload
    /// plan, and by a Claude plan that marks the week.
    public var isDeload: Bool?
    /// Issue #516, root cycle only: the block form's deload weeks and rule (`DeloadPlan`, JSON).
    /// nil = no deload planned. Read through `deloadPlan`.
    var deloadPlanData: Data?

    public var block: TrainingBlock?

    @Relationship(deleteRule: .cascade, inverse: \TrainingDay.cycle)
    var days: [TrainingDay] = []

    public init() {}

    /// Typed view of `progressionRawValue`. Falls back to `.none`.
    public var progressionType: ProgressionType {
        get { ProgressionType(rawValue: progressionRawValue) ?? .none }
        set { progressionRawValue = newValue.rawValue }
    }

    /// Typed view of the serialized `progressionData`. Falls back to a zero-delta config.
    public var progressionConfig: ProgressionConfig {
        get { (try? JSONDecoder().decode(ProgressionConfig.self, from: progressionData)) ?? ProgressionConfig() }
        set { progressionData = StoredJSON.encode(newValue, keeping: progressionData) ?? progressionData }
    }

    /// Progression type applied to non-main-lift exercises; falls back to the main progression
    /// while the raw value is nil (legacy cycles). Setting it pins the split explicitly.
    public var accessoryProgressionType: ProgressionType {
        get { accessoryProgressionRawValue.flatMap(ProgressionType.init) ?? progressionType }
        set { accessoryProgressionRawValue = newValue.rawValue }
    }

    /// Deltas for the accessory progression; follows the main config while unset (legacy cycles).
    public var accessoryProgressionConfig: ProgressionConfig {
        get {
            guard let data = accessoryProgressionData else { return progressionConfig }
            return (try? JSONDecoder().decode(ProgressionConfig.self, from: data)) ?? ProgressionConfig()
        }
        set { accessoryProgressionData = StoredJSON.encode(newValue, keeping: accessoryProgressionData) }
    }

    /// Typed view of `deloadPlanData`. nil when unset or unreadable. A plan without weeks keeps
    /// the athlete's rule for when a deload week is picked again.
    public var deloadPlan: DeloadPlan? {
        get { deloadPlanData.flatMap { try? JSONDecoder().decode(DeloadPlan.self, from: $0) } }
        set { deloadPlanData = newValue.flatMap { StoredJSON.encode($0, keeping: deloadPlanData) } }
    }

    /// Whether the week is marked as a deload (`isDeload`, nil = no).
    public var isDeloadWeek: Bool { isDeload ?? false }

    /// The days in their order, ties broken by id as the export orders them, so the printed
    /// weekly sheet, the export and its check (issue #919) number the days alike.
    public var sortedDays: [TrainingDay] {
        days.sorted { ($0.sortOrder, $0.id.uuidString) < ($1.sortOrder, $1.id.uuidString) }
    }

    /// The days by date, as a block's page lists them (issue #1068): moving a session in the
    /// calendar changes its date but not its `sortOrder`, so the planned order can fall out of
    /// date order. Days on the same date keep their planned order.
    public var daysByDate: [TrainingDay] {
        days.sorted {
            ($0.date, $0.sortOrder, $0.id.uuidString) < ($1.date, $1.sortOrder, $1.id.uuidString)
        }
    }
}
