import Foundation
import SwiftData

/// One-time upgrade of already-seeded catalog exercises to the `bodyweightPlus` load default
/// (issue #430). `seedDefaults` is additive — it never rewrites an existing exercise — so a store
/// seeded before Pull-Up, Chin-Up and Dips moved from `bodyweight` to `bodyweightPlus` would keep
/// the old default forever. This pass flips exactly those three built-ins, and only while their
/// persisted `loadModeRaw` still reads the legacy `"bodyweight"` (an athlete's own override to
/// anything else, or a custom exercise, is left alone). Known limitation: an athlete who
/// explicitly re-picked Bodyweight also stores `"bodyweight"` and is flipped once — harmless,
/// since `bodyweightPlus` is a superset (added weight 0 is allowed, the reps gate is the same).
extension ExerciseCatalog {

    /// The catalog slugs whose default moved from `bodyweight` to `bodyweightPlus` in issue #430.
    nonisolated static let bodyweightPlusUpgradeSlugs: [String] = ["pull-up", "chin-up", "dips"]

    /// The replacement `loadModeRaw` for an exercise, or `nil` for "leave it alone": only a
    /// built-in whose catalog key is one of the three upgraded slugs AND whose current raw value
    /// is exactly the legacy `"bodyweight"` upgrades.
    nonisolated static func upgradedLoadRaw(catalogKey: String?, currentRaw: String?) -> String? {
        guard let catalogKey, currentRaw == SetLoad.bodyweight.rawValue else { return nil }
        let upgraded = bodyweightPlusUpgradeSlugs.map { importKey(for: $0) }
        return upgraded.contains(catalogKey) ? SetLoad.bodyweightPlus.rawValue : nil
    }

    /// Applies `upgradedLoadRaw` to every stored exercise and saves once if anything changed.
    /// Returns `true` when the pass ran to completion (including "nothing to upgrade") so the
    /// caller may stamp its write-once flag; `false` when the fetch threw — fail closed, retry on
    /// the next launch.
    @MainActor
    @discardableResult
    public static func upgradeLoadDefaults(
        context: ModelContext, save: (ModelContext) throws -> Void = { try $0.saveChangesOrThrow() }
    ) -> Bool {
        guard let exercises = try? context.fetch(FetchDescriptor<Exercise>()) else { return false }
        var changed = false
        for exercise in exercises {
            guard let raw = upgradedLoadRaw(catalogKey: exercise.catalogKey, currentRaw: exercise.loadModeRaw)
            else { continue }
            exercise.loadModeRaw = raw
            clearHiddenWeights(of: exercise)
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

    /// While an exercise was plain `bodyweight` its weight was never shown, yet a slot swapped
    /// over from a loaded exercise kept that exercise's plan weights and `complete` stored them
    /// on every logged set. Once the exercise records added weight those invisible values would
    /// surface as a bogus "+60 kg", so the upgrade zeroes them: planned weights on every slot
    /// that plans this exercise, logged weights on every slot it was actually performed in.
    @MainActor
    static func clearHiddenWeights(of exercise: Exercise) {
        for slot in exercise.plannedSlots {
            slot.clearPlannedWeights()
        }
        for slot in exercise.plannedSlots + exercise.substitutedSlots
        where slot.effectiveExercise?.id == exercise.id {
            for set in slot.loggedSets where set.weight != 0 {
                set.weight = 0
            }
        }
    }
}
