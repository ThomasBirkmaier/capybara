import Foundation
import SwiftData

/// One exercise in the athlete's library (e.g. "Low-Bar Squat", "Lateral Raise"). Exercises are
/// numeric by nature (a kg load), grouped into an `ExerciseCategory`, and either main lifts (own
/// 1RM), variations (base × factor), plain accessories, or non-loaded movement work (warm-up/
/// mobility/stretch/rehab).
@Model
public final class Exercise {
    public var id: UUID = UUID()
    public var name: String = ""
    public var sortOrder: Int = 0

    /// Raw persisted `ExerciseKind`. Read/write through `kind`. Defaults to `.accessory`; the
    /// three competition lifts are `.mainLift`, variations `.variation` (see `oneRMBaseExerciseId`).
    var kindRaw: String = ExerciseKind.accessory.rawValue

    /// Raw persisted `SetTarget` override. nil = "follow the kind default" (`SetTarget.default(for:)`)
    /// — only an explicit editor/catalog override stores a value. Read/write through `target`.
    /// The shell's exercise editor writes this directly (not through `target`'s setter) so it can
    /// express "follow the kind default" as `nil` — the typed setter always writes a rawValue.
    public var measurementTargetRaw: String?
    /// Raw persisted `SetLoad` override. nil = "follow the kind default". Read/write through `load`.
    /// The shell's exercise editor writes this directly (not through `load`'s setter) so it can
    /// express "follow the kind default" as `nil` — the typed setter always writes a rawValue.
    public var loadModeRaw: String?

    /// A *variation* derives its 1RM from another exercise: effective 1RM = base 1RM ×
    /// `oneRMFactor` (e.g. High-Bar Squat = Low-Bar Squat × 0.9). Single level only — the base
    /// must be a main lift with its own 1RM; chains are not resolved (see `OneRepMax`).
    /// Raw UUID, deliberately NOT a relationship: a dangling id can never invalidate the exercise.
    public var oneRMBaseExerciseId: UUID?
    /// Factor applied to the base exercise's 1RM. Structural (a property of the exercise), not
    /// versioned — historical suggestions shift when it changes, which is the intended reading.
    public var oneRMFactor: Double?

    /// CNS strain factor ∈ (0…1] — how hard the movement taxes the nervous system per rep near
    /// max (deadlift ≈ 1.0 … machine isolation ≈ 0.15; systematics: axial load, moved muscle
    /// mass, movement complexity). Structural like `oneRMFactor`, not versioned. nil = inherit:
    /// a variation falls back to its base exercise's factor (via `oneRMBaseExerciseId`), else
    /// the kind default — resolution and the per-set strain formula live in `Strain`. Only
    /// lifting kinds bear strain; the movement kinds keep nil and produce none.
    public var strainFactor: Double?

    /// The exercise's own smallest weight step in kg (issue #510) — a machine that moves in 1 kg
    /// or 5 kg steps, where the barbell's 2.5 kg would suggest weights that can't be set. nil ⇒
    /// the athlete's global step from the settings. Set from the log sheet; every working-weight
    /// suggestion and stepper for this exercise rounds to it via `resolvedWeightStepKg(global:)`.
    public var weightStepKg: Double?

    /// Weighted muscle-group distribution as JSON (`[MuscleGroup.rawValue: share]`) — e.g. a
    /// low-bar squat splitting 0.75 legs / 0.25 back. nil/empty ⇒ unassigned. Shares need not
    /// sum to 1; consumers normalize (`TonnageDistribution`).
    var muscleSharesData: Data?

    /// Stable catalog key set by `ExerciseCatalog` (prefix `capy.exercise.`). Survives user
    /// renames and drives the built-in / deletion-guard check. nil for user-created exercises.
    public var catalogKey: String?

    public var profile: AthleteProfile?

    /// Owning library category (inverse of `ExerciseCategory.exercises`). nil ⇒ uncategorized.
    public var category: ExerciseCategory?

    /// Plan slots that reference this exercise as their planned movement. Inverse of
    /// `PlannedExercise.exercise`. `.nullify` so deleting the exercise clears the slot's
    /// reference (the slot keeps `exerciseNameSnapshot` for past blocks) instead of leaving a
    /// dangling reference that crashes on the next render.
    @Relationship(deleteRule: .nullify, inverse: \PlannedExercise.exercise)
    var plannedSlots: [PlannedExercise] = []

    /// Slots that reference this exercise as a log-time substitute. Inverse of
    /// `PlannedExercise.loggedExercise`; `.nullify` on delete, same rationale as `plannedSlots`.
    @Relationship(deleteRule: .nullify, inverse: \PlannedExercise.loggedExercise)
    var substitutedSlots: [PlannedExercise] = []

    /// Memoization for `muscleSharesBySlug`, keyed on `muscleSharesData` (see `DecodeCache`). The
    /// muscle-volume statistics read it for every set.
    @Transient var muscleSharesCache = DecodeCache<[String: Double]>()

    public init() {}

    /// Typed view of `kindRaw`. An unknown raw value decodes as `.accessory`.
    public var kind: ExerciseKind {
        get { ExerciseKind(rawValue: kindRaw) ?? .accessory }
        set { kindRaw = newValue.rawValue }
    }

    /// Typed view of `measurementTargetRaw`; falls back to the kind default when unset/unknown.
    public var target: SetTarget {
        get { measurementTargetRaw.flatMap(SetTarget.init(rawValue:)) ?? SetTarget.default(for: kind) }
        set { measurementTargetRaw = newValue.rawValue }
    }
    /// Typed view of `loadModeRaw`; falls back to the kind default when unset/unknown.
    public var load: SetLoad {
        get { loadModeRaw.flatMap(SetLoad.init(rawValue:)) ?? SetLoad.default(for: kind) }
        set { loadModeRaw = newValue.rawValue }
    }
    /// True when the exercise carries external load — the sole tonnage-bearing condition, replacing
    /// the former `SetMeasurement.contributesTonnage`. Stays false for `.bodyweightPlus` (issue
    /// #430): its added weight is recorded but the true total load is unknown without bodyweight.
    public var isLoaded: Bool { load == .loaded }
    /// True when sets record a weight value — loaded, or bodyweight + added weight (issue #430).
    public var recordsWeight: Bool { load.recordsWeight }

    /// The working-weight step for this exercise in kg: its own `weightStepKg` when set (and
    /// positive), else `global` — the athlete's settings step (issue #510).
    public func resolvedWeightStepKg(global: Double) -> Double {
        guard let weightStepKg, weightStepKg > 0 else { return global }
        return weightStepKg
    }

    // MARK: - Muscle shares

    /// The stored share dictionary keyed by raw value — preserves groups this build doesn't know
    /// yet (future taxonomy round-trips losslessly).
    var muscleSharesBySlug: [String: Double] {
        get {
            muscleSharesCache.resolve(muscleSharesData, fallback: [:]) {
                try? JSONDecoder().decode([String: Double].self, from: $0)
            }
        }
        set {
            let positive = newValue.filter { $0.value > 0 }
            muscleSharesData = positive.isEmpty ? nil : StoredJSON.encode(positive, keeping: muscleSharesData)
        }
    }

    /// Typed view of `muscleSharesBySlug`. Reading skips genuinely-unknown raw values; writing
    /// replaces the whole dictionary.
    public var muscleShares: [MuscleGroup: Double] {
        get {
            muscleSharesBySlug.reduce(into: [:]) { result, pair in
                guard let group = MuscleGroup(rawValue: pair.key) else { return }
                result[group, default: 0] += pair.value
            }
        }
        set {
            muscleSharesBySlug = Dictionary(
                uniqueKeysWithValues: newValue.map { ($0.key.rawValue, $0.value) }
            )
        }
    }
}
