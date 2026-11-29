import Foundation

/// Whether `ExerciseCatalog.seedDefaults` may proceed, given whether its two identity-resolving
/// fetches each succeeded — existing exercises (resolved by catalogKey, into `metricByKey`/
/// `idByKey`) and existing categories (resolved by id, into `clusterById`). Fails closed (issue
/// #337): if EITHER fetch threw, the whole seed is skipped rather than proceeding with the
/// failing side's map empty, which would re-create every entity on that side as a duplicate —
/// and for categories, rebuild the whole tree, since variations are wired to their base's
/// *actual* id. A skipped seed self-heals on the next launch; a half-seeded one does not.
nonisolated public enum CatalogSeedGate {
    public static func shouldSeed(metricsFetchSucceeded: Bool, categoriesFetchSucceeded: Bool) -> Bool {
        metricsFetchSucceeded && categoriesFetchSucceeded
    }
}
