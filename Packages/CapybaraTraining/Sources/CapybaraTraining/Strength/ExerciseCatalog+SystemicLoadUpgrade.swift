import Foundation
import SwiftData

/// One-time upgrade of already-seeded catalog exercises to the systemic load values of issue
/// #862. `seedDefaults` is additive and never rewrites an existing exercise, so a store seeded
/// before the rubric would keep the old rough strain factors. This pass moves every built-in
/// whose stored `strainFactor` still reads the value the catalog shipped before #862, or nil, to
/// the new value; any other value (a plan's adjustment, an athlete's own) is left alone. A nil
/// is never a deliberate value on a built-in: it is either an inheriting variation or one the
/// exercise screen cleared when the kind went to warm-up and back. The table is frozen here on purpose: a later catalog change needs its
/// own pass, so this one keeps meaning exactly "pre-#862 → #862".
///
/// Safe to repeat (a restore runs it again on an older backup): once a value reads the new
/// number it no longer matches the old one.
extension ExerciseCatalog {

    /// Slug → (strain factor shipped before #862, systemic load since #862). Only slugs whose
    /// value changed.
    nonisolated static let systemicLoadUpgrade: [String: (old: Double?, new: Double)] = [
        "squat": (0.95, 1),
        "bench": (0.65, 0.6),
        "deadlift": (1, 0.95),
        "box-squat": (nil, 0.95),
        "safety-bar-squat": (nil, 0.95),
        "goblet-squat": (0.5, 0.45),
        "overhead-squat": (nil, 0.95),
        "belt-squat": (0.55, 0.45),
        "split-squat": (0.6, 0.8),
        "cambered-bar-squat": (nil, 0.95),
        "smith-machine-bench-press": (0.5, 0.35),
        "block-pull-rack-pull": (nil, 0.85),
        "single-leg-romanian-deadlift": (0.5, 0.45),
        "pin-pull-below-knee": (nil, 0.85),
        "pin-pull-above-knee": (nil, 0.85),
        "pin-pull-mid-thigh-lockout": (nil, 0.8),
        "speed-deadlift": (nil, 0.85),
        "hex-bar-deadlift-high-handle": (0.8, 0.85),
        "leg-press": (0.4, 0.45),
        "bulgarian-split-squat": (0.5, 0.6),
        "lunges": (0.4, 0.45),
        "leg-extension": (0.15, 0.05),
        "leg-curl": (0.15, 0.05),
        "calf-raise": (0.2, 0.05),
        "walking-lunge": (0.5, 0.6),
        "reverse-lunge": (0.45, 0.6),
        "step-up": (0.45, 0.6),
        "glute-bridge": (0.3, 0.15),
        "nordic-hamstring-curl": (0.35, 0.15),
        "seated-calf-raise": (0.15, 0.05),
        "standing-calf-raise": (0.2, 0.05),
        "adductor-machine": (0.15, 0.05),
        "abductor-machine": (0.15, 0.05),
        "sissy-squat": (0.3, 0.15),
        "cable-pull-through": (0.4, 0.3),
        "glute-kickback": (0.2, 0.05),
        "single-leg-press": (0.35, 0.3),
        "narrow-stance-leg-press": (0.4, 0.45),
        "curtsy-lunge": (0.45, 0.6),
        "seated-leg-curl": (0.15, 0.05),
        "lying-leg-curl": (0.15, 0.05),
        "standing-single-leg-curl": (0.15, 0.05),
        "barbell-bulgarian-split-squat": (0.6, 0.8),
        "machine-hip-thrust": (0.45, 0.35),
        "barbell-walking-lunge": (0.6, 0.8),
        "leg-press-calf-raise": (0.15, 0.05),
        "donkey-calf-raise": (0.2, 0.05),
        "machine-glute-kickback": (0.15, 0.05),
        "pull-up": (0.55, 0.45),
        "lat-pulldown": (0.4, 0.35),
        "dumbbell-row-one-arm": (0.5, 0.35),
        "seated-cable-row": (0.45, 0.35),
        "good-morning": (0.75, 0.8),
        "hyperextension": (0.4, 0.3),
        "shrugs": (0.3, 0.35),
        "chin-up": (0.55, 0.45),
        "t-bar-row": (0.65, 0.6),
        "chest-supported-row": (0.45, 0.35),
        "straight-arm-pulldown": (0.2, 0.05),
        "meadows-row": (0.55, 0.6),
        "reverse-hyperextension": (0.4, 0.3),
        "single-arm-lat-pulldown": (0.35, 0.3),
        "inverted-row": (0.4, 0.3),
        "wide-grip-lat-pulldown": (0.4, 0.35),
        "close-grip-lat-pulldown": (0.4, 0.35),
        "reverse-grip-lat-pulldown": (0.4, 0.35),
        "wide-grip-cable-row": (0.45, 0.35),
        "one-arm-cable-row": (0.4, 0.3),
        "machine-row": (0.35, 0.3),
        "dumbbell-shrugs": (0.25, 0.3),
        "cable-shrugs": (0.2, 0.05),
        "incline-dumbbell-press": (0.55, 0.45),
        "dips": (0.55, 0.45),
        "cable-fly": (0.2, 0.05),
        "pec-deck": (0.15, 0.05),
        "flat-dumbbell-press": (0.55, 0.45),
        "decline-dumbbell-press": (0.5, 0.45),
        "incline-cable-fly": (0.2, 0.05),
        "low-to-high-cable-fly": (0.2, 0.05),
        "pec-deck-2": (0.15, 0.05),
        "push-up": (0.35, 0.3),
        "landmine-press": (0.5, 0.35),
        "svend-press": (0.15, 0.05),
        "incline-machine-press": (0.35, 0.3),
        "incline-cable-press": (0.35, 0.3),
        "flat-machine-chest-press": (0.35, 0.3),
        "flat-cable-press": (0.35, 0.3),
        "decline-machine-press": (0.35, 0.3),
        "standing-dumbbell-fly": (0.2, 0.05),
        "incline-dumbbell-fly": (0.2, 0.05),
        "decline-cable-fly": (0.2, 0.05),
        "machine-dip": (0.35, 0.3),
        "lateral-raise": (0.2, 0.05),
        "front-raise": (0.2, 0.05),
        "reverse-fly": (0.2, 0.05),
        "arnold-press": (0.45, 0.35),
        "face-pull": (0.2, 0.05),
        "push-press": (0.7, 0.8),
        "seated-dumbbell-shoulder-press": (0.45, 0.35),
        "cable-lateral-raise": (0.2, 0.05),
        "barbell-upright-row": (0.35, 0.3),
        "cuban-press": (0.3, 0.05),
        "behind-the-neck-press": (0.55, 0.7),
        "bradford-press": (0.45, 0.6),
        "y-raise": (0.2, 0.05),
        "machine-lateral-raise": (0.15, 0.05),
        "cable-front-raise": (0.2, 0.05),
        "cable-reverse-fly": (0.2, 0.05),
        "machine-reverse-fly": (0.15, 0.05),
        "standing-dumbbell-shoulder-press": (0.5, 0.45),
        "machine-shoulder-press": (0.35, 0.15),
        "smith-machine-overhead-press": (0.4, 0.3),
        "dumbbell-upright-row": (0.3, 0.15),
        "cable-upright-row": (0.3, 0.05),
        "triceps-pushdown": (0.2, 0.05),
        "triceps-kickback": (0.15, 0.05),
        "skullcrusher": (0.25, 0.05),
        "biceps-curl": (0.25, 0.15),
        "hammer-curl": (0.2, 0.05),
        "wrist-curl": (0.15, 0.05),
        "close-grip-push-up": (0.35, 0.3),
        "overhead-triceps-extension": (0.2, 0.05),
        "barbell-preacher-curl": (0.2, 0.05),
        "concentration-curl": (0.2, 0.05),
        "cable-curl": (0.2, 0.05),
        "barbell-reverse-curl": (0.2, 0.05),
        "zottman-curl": (0.2, 0.05),
        "ez-bar-curl": (0.25, 0.15),
        "diamond-push-up": (0.35, 0.3),
        "bench-dip": (0.3, 0.15),
        "dumbbell-curl": (0.2, 0.05),
        "machine-curl": (0.15, 0.05),
        "dumbbell-skullcrusher": (0.2, 0.05),
        "cable-skullcrusher": (0.2, 0.05),
        "dumbbell-preacher-curl": (0.2, 0.05),
        "machine-preacher-curl": (0.15, 0.05),
        "cable-triceps-kickback": (0.15, 0.05),
        "cable-wrist-curl": (0.15, 0.05),
        "dumbbell-reverse-curl": (0.2, 0.05),
        "cable-reverse-curl": (0.2, 0.05),
        "plank": (0.2, 0.05),
        "cable-crunch": (0.2, 0.05),
        "ab-wheel-rollout": (0.4, 0.15),
        "hanging-leg-raise": (0.3, 0.15),
        "pallof-press": (0.15, 0.05),
        "bodyweight-russian-twist": (0.15, 0.05),
        "sit-up": (0.2, 0.05),
        "mountain-climber": (0.25, 0.05),
        "side-plank": (0.15, 0.05),
        "dead-bug": (0.15, 0.05),
        "weighted-decline-sit-up": (0.25, 0.15),
        "dragon-flag": (0.45, 0.15),
        "v-up": (0.25, 0.05),
        "machine-ab-crunch": (0.15, 0.05),
        "cable-russian-twist": (0.2, 0.05),
        "landmine-twist": (0.25, 0.15)
    ]

    /// The new `strainFactor` for a stored exercise, or nil for "leave it alone": only a
    /// built-in of a lifting kind whose slug is in `systemicLoadUpgrade` and whose current value
    /// is nil or still equals the pre-#862 catalog value.
    nonisolated static func upgradedSystemicLoad(
        catalogKey: String?, kind: ExerciseKind, current: Double?
    ) -> Double? {
        guard Strain.bearsStrain(kind), let catalogKey, catalogKey.hasPrefix(catalogKeyPrefix) else { return nil }
        let slug = String(catalogKey.dropFirst(catalogKeyPrefix.count))
        guard let change = systemicLoadUpgrade[slug] else { return nil }
        switch (change.old, current) {
        case (_, nil):
            return change.new
        case let (old?, stored?) where abs(old - stored) < 1e-9:
            return change.new
        default:
            return nil
        }
    }

    /// Applies `upgradedSystemicLoad` to every stored exercise and saves once if anything
    /// changed. Returns `true` when the pass ran to completion (including "nothing to upgrade");
    /// `false` when the fetch threw, so the flag stays unstamped and the next launch retries.
    @MainActor
    @discardableResult
    public static func upgradeSystemicLoad(
        context: ModelContext, save: (ModelContext) throws -> Void = { try $0.saveChangesOrThrow() }
    ) -> Bool {
        guard let exercises = try? context.fetch(FetchDescriptor<Exercise>()) else { return false }
        var changed = false
        for exercise in exercises {
            guard let value = upgradedSystemicLoad(
                catalogKey: exercise.catalogKey, kind: exercise.kind, current: exercise.strainFactor
            ) else { continue }
            exercise.strainFactor = value
            changed = true
        }
        // A fix run again after a failed save finds its changes already made but still unsaved:
        // they are saved before it counts as done, or the flag would go on unsaved data.
        guard changed || context.hasChanges else { return true }
        // Issue #894 (review D4): the flag is stamped only once the save went through, so a
        // failed one runs the fix again at the next launch. No rollback: it would also throw
        // away the launch's other pending changes (the profile, the catalog).
        do {
            try save(context)
            return true
        } catch {
            // The changes wait in the context: shown like any other failed save.
            SaveHealth.record(context, succeeded: false)
            return false
        }
    }
}
