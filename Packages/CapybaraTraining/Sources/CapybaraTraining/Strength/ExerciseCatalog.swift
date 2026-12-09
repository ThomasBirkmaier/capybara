import Foundation
import SwiftData

/// The bundled default exercise catalog — the library a fresh install ships with so an athlete
/// can plan and log without first authoring every lift by hand.
///
/// Each catalog entry becomes an `Exercise` carrying a stable `catalogKey` in the `capy.exercise.`
/// namespace. That key is the entry's identity:
///
/// - **Non-deletable, but editable.** The library UI hides the delete action for any exercise
///   whose catalogKey is ours (`isBuiltIn`); all of its fields (muscle loads, factor, type…)
///   stay freely editable. Editing never touches the catalogKey, so an edited built-in is still
///   recognized as built-in and its edit survives re-seeds.
/// - **Idempotent + additive on update.** `seedDefaults` only inserts entries whose catalogKey is
///   not already present. A first launch seeds the whole catalog; a later app version that adds
///   entries seeds just the new ones on next launch — user-authored exercises (catalogKey `nil`)
///   and user edits to built-ins are both left untouched.
///
/// Exercises are filed into `ExerciseCategory`s (`groups`): a top-level "Lifts" group parenting
/// the main lifts, one "… Variations" group per main lift, and the consolidated muscle buckets
/// (Legs, Back, Chest, Shoulders, Arms, Core); plus four top-level, non-loaded movement groups
/// (Warm-Up, Mobility, Stretching, Rehab / Prehab), each itself subdivided into the same muscle
/// buckets its movement entries land in (only the buckets a group actually uses — e.g. Warm-Up
/// has no Back or Chest child). The catalog **owns the filing of its
/// built-ins**: a built-in that is unfiled or still sits in a catalog-created category (this
/// layout's or an earlier one's, see `legacyGroupSlugs`) is (re-)filed into today's group on
/// seed, so a catalog exercise re-filing reaches existing stores. Only a built-in a user moved
/// into their own (random-id) category is treated as foreign and left where it is. Category
/// **re-parenting** (e.g. nesting the lifting groups under "Lifts") is a fresh-install-only
/// change — `groupCluster` never re-parents an already-existing category (see below), so a
/// category created flat before this layout stays flat.
///
/// The catalog data is a pure value list (`nonisolated`); only the seeding/lookup helpers touch
/// SwiftData and are `@MainActor`.
nonisolated public enum ExerciseCatalog {

    /// catalogKey namespace for the built-in exercises.
    static let catalogKeyPrefix = "capy.exercise."

    /// The stable catalog key for `slug`, e.g. `capy.exercise.squat`.
    static func importKey(for slug: String) -> String { catalogKeyPrefix + slug }

    // MARK: - Groups

    /// One catalog group that becomes an `ExerciseCategory`. `parentSlug`, when set, nests the
    /// group under another catalog group (e.g. every lifting group nests under "Lifts"). `groups`
    /// order defines the categories' sort order.
    nonisolated struct Group: Sendable {
        let slug: String
        let name: String
        let parentSlug: String?
        let colorHex: String

        init(_ slug: String, _ name: String, parent parentSlug: String? = nil, color colorHex: String) {
            self.slug = slug
            self.name = name
            self.parentSlug = parentSlug
            self.colorHex = colorHex
        }
    }

    /// The library groups in the order they appear in the exercise library: the top-level
    /// "Lifts" group, then the ten lifting groups nested under it (the main lifts, one
    /// "… Variations" group per main lift, and the consolidated muscle buckets — Legs, Back,
    /// Chest, Shoulders, Arms, Core), then the four top-level, non-loaded movement groups
    /// (Warm-Up, Mobility, Stretching, Rehab / Prehab), each nesting the same muscle buckets
    /// (Legs, Back, Chest, Shoulders, Arms, Core) its movement entries actually use — only
    /// buckets that receive at least one entry are declared, so no empty bucket materializes.
    /// Child slugs are prefixed with their parent (`warm-up-legs`, `rehab-shoulders`, …): a bare
    /// `legs`/`back`/… slug would collide with the `Lifts` muscle buckets above on the
    /// deterministic cluster id.
    static let groups: [Group] = [
        Group("lifts", "Lifts", color: "#FF3B30"),
        Group("main-lifts", "Main Lifts", parent: "lifts", color: "#FF3B30"),
        Group("squat-variations", "Squat Variations", parent: "lifts", color: "#34C759"),
        Group("bench-variations", "Bench Variations", parent: "lifts", color: "#FF2D55"),
        Group("deadlift-variations", "Deadlift Variations", parent: "lifts", color: "#007AFF"),
        Group("legs", "Legs", parent: "lifts", color: "#34C759"),
        Group("back", "Back", parent: "lifts", color: "#007AFF"),
        Group("chest", "Chest", parent: "lifts", color: "#FF2D55"),
        Group("shoulders", "Shoulders", parent: "lifts", color: "#FF9500"),
        Group("arms", "Arms", parent: "lifts", color: "#AF52DE"),
        Group("core", "Core", parent: "lifts", color: "#5AC8FA"),
        Group("warm-up", "Warm-Up", color: "#FF9F0A"),
        Group("warm-up-legs", "Legs", parent: "warm-up", color: "#34C759"),
        Group("warm-up-shoulders", "Shoulders", parent: "warm-up", color: "#FF9500"),
        Group("warm-up-core", "Core", parent: "warm-up", color: "#5AC8FA"),
        Group("mobility", "Mobility", color: "#64D2FF"),
        Group("mobility-legs", "Legs", parent: "mobility", color: "#34C759"),
        Group("mobility-back", "Back", parent: "mobility", color: "#007AFF"),
        Group("mobility-shoulders", "Shoulders", parent: "mobility", color: "#FF9500"),
        Group("stretching", "Stretching", color: "#BF5AF2"),
        Group("stretching-legs", "Legs", parent: "stretching", color: "#34C759"),
        Group("stretching-back", "Back", parent: "stretching", color: "#007AFF"),
        Group("stretching-chest", "Chest", parent: "stretching", color: "#FF2D55"),
        Group("stretching-shoulders", "Shoulders", parent: "stretching", color: "#FF9500"),
        Group("stretching-arms", "Arms", parent: "stretching", color: "#AF52DE"),
        Group("rehab", "Rehab / Prehab", color: "#FF6482"),
        Group("rehab-legs", "Legs", parent: "rehab", color: "#34C759"),
        Group("rehab-shoulders", "Shoulders", parent: "rehab", color: "#FF9500"),
        Group("rehab-core", "Core", parent: "rehab", color: "#5AC8FA")
    ]

    static let groupBySlug: [String: Group] = Dictionary(uniqueKeysWithValues: groups.map { ($0.slug, $0) })

    /// Group slug → its index in `groups`, used as the category's `sortOrder`.
    static let groupOrder: [String: Int] = Dictionary(
        uniqueKeysWithValues: groups.enumerated().map { ($1.slug, $0) }
    )

    /// Slugs earlier catalog layouts filed built-ins under. Recognized (alongside the current
    /// `groups`) as catalog-owned so a built-in sitting in one is re-filed into today's group,
    /// while a user-created category (random id) is left alone. Purely additive — extend it when
    /// an older layout's categories are found lingering. Slugs already in `groups` need not be
    /// repeated.
    static let legacyGroupSlugs: [String] = [
        // v1: each main lift was bundled with its variations under a per-lift sub-category.
        "squat", "bench", "deadlift",
        // v1 muscle buckets — the German-slug spellings that shipped; the English spellings are
        // already current group slugs in `groups` and so are not repeated here.
        "beine", "ruecken", "rucken", "arme", "brust", "schultern",
        // an interim flat English layout (Chest/Shoulders/Triceps/… fine-grained).
        "triceps", "biceps", "forearms", "back-lats", "lower-back", "traps",
        "quads", "hamstrings", "glutes", "calves"
    ]

    // MARK: - Exercises

    /// One catalog exercise as pure value data. `baseSlug`/`factor` are set for `.variation` only
    /// (a variation derives its 1RM as base × factor); main lifts carry their own 1RM; plain
    /// accessories and movement entries have neither. `group` is the leaf `Group` slug the
    /// exercise is filed under. `shares` are the muscle-group loads (summing to 1.0).
    nonisolated struct Entry: Sendable {
        let slug: String
        let name: String
        let group: String
        let kind: ExerciseKind
        let baseSlug: String?
        let factor: Double?
        /// Explicit `SetTarget` override; nil = kind-derived default (`SetTarget.default(for:)`).
        let target: SetTarget?
        /// Explicit `SetLoad` override; nil = kind-derived default (`SetLoad.default(for:)`).
        let loaded: SetLoad?
        /// Curated CNS strain factor ∈ (0…1]; nil = inherit (a variation falls back to its
        /// base's factor, else the kind default — see `Strain.effectiveFactor`).
        let strainFactor: Double?
        let shares: [MuscleGroup: Double]

        init(
            _ slug: String,
            _ name: String,
            group: String,
            kind: ExerciseKind = .accessory,
            base baseSlug: String? = nil,
            factor: Double? = nil,
            target: SetTarget? = nil,
            loaded: SetLoad? = nil,
            strain strainFactor: Double? = nil,
            _ shares: [MuscleGroup: Double]
        ) {
            self.slug = slug
            self.name = name
            self.group = group
            self.kind = kind
            self.baseSlug = baseSlug
            self.factor = factor
            self.target = target
            self.loaded = loaded
            self.strainFactor = strainFactor
            self.shares = shares
        }
    }

    /// The bundled catalog, imported/reconciled from the research library (issue #14). The data
    /// lives in `ExerciseCatalog+CoreLiftEntries/+AccessoryEntries/+MovementEntries.swift`
    /// (split to respect the file-length limit). Order = seed sort order; bases precede variations.
    static let entries: [Entry] = coreLiftEntries + accessoryEntries + movementEntries

    // MARK: - Store integration (@MainActor: touches @Model)

    /// True when `metric` is one of the bundled catalog exercises (identified by catalogKey, so a
    /// rename never changes the verdict). Drives the library's delete guard — built-ins can be
    /// edited but not deleted.
    @MainActor
    public static func isBuiltIn(_ metric: Exercise) -> Bool {
        metric.catalogKey?.hasPrefix(catalogKeyPrefix) ?? false
    }

    /// Fetches the two identity-resolving lists `seedDefaults` needs — every existing exercise
    /// (resolved by catalogKey) and every existing category (resolved by id) — or `nil` if either
    /// fetch threw. Fails closed (issue #337, `CatalogSeedGate`): the caller must abort the whole
    /// seed on `nil` rather than proceed with the failing side's map empty, which would re-create
    /// every entity on that side as a duplicate (and, for categories, rebuild the whole tree,
    /// since variations wire to a base's *actual* id).
    @MainActor
    private static func fetchSeedIdentities(
        context: ModelContext
    ) -> (metrics: [Exercise], categories: [ExerciseCategory])? {
        let metricsFetch = try? context.fetch(FetchDescriptor<Exercise>())
        let categoriesFetch = try? context.fetch(FetchDescriptor<ExerciseCategory>())
        guard CatalogSeedGate.shouldSeed(
            metricsFetchSucceeded: metricsFetch != nil, categoriesFetchSucceeded: categoriesFetch != nil
        ) else { return nil }
        return (metricsFetch ?? [], categoriesFetch ?? [])
    }

    /// Seeds any not-yet-present catalog exercises into `profile` and files every built-in into
    /// its current catalog group. Idempotent, additive and catalog-owned filing:
    ///
    /// - Entries whose catalogKey already exists are not re-created.
    /// - A built-in that is unfiled, or sits in a catalog-created category — today's or an earlier
    ///   layout's (`legacyGroupSlugs`) — is (re-)filed into its current group, so a catalog
    ///   restructure reaches existing stores. A built-in a user moved into their own (random-id)
    ///   category is recognized as foreign and left where it is.
    /// - Group categories are found/created by deterministic id and never re-parented; a reused
    ///   one's `sortOrder` is refreshed to the current group order.
    /// - Variations are wired to their base's actual id — the base seeded in this pass, or a
    ///   pre-existing one.
    ///
    /// Safe to call on every launch and after every update.
    @MainActor
    public static func seedDefaults(profile: AthleteProfile, context: ModelContext) {
        func owned(_ candidate: AthleteProfile?) -> Bool {
            candidate?.id == profile.id
        }

        // Both identity-resolving fetches must succeed before touching the store — see
        // `fetchSeedIdentities`/`CatalogSeedGate` (issue #337): a throwing fetch on either side
        // must not proceed with that side's map empty.
        guard let identities = fetchSeedIdentities(context: context) else { return }

        let ownedMetrics = identities.metrics.filter { owned($0.profile) }
        var metricByKey: [String: Exercise] = [:]
        var idByKey: [String: UUID] = [:]
        for metric in ownedMetrics {
            if let key = metric.catalogKey { metricByKey[key] = metric; idByKey[key] = metric.id }
        }

        // Issue #894 (review F3): a duplicated id (never seen, not enforced by the store) keeps
        // the first instead of stopping the app at every launch.
        var clusterById = Dictionary(
            identities.categories
                .filter { owned($0.profile) }
                .map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        // Categories the catalog owns: today's groups plus any earlier layout's slugs. A built-in
        // in one of these — or still unfiled — is (re-)filed into its current group; one in a
        // user-created (foreign-id) category is left alone.
        let catalogClusterIds = Set(
            (groups.map(\.slug) + legacyGroupSlugs)
                .map { UUID.builtInExerciseClusterId(profileId: profile.id, slug: $0) }
        )

        var sortOrder = ownedMetrics.count
        var changed = false
        for entry in entries {
            let key = importKey(for: entry.slug)
            let metric: Exercise
            if let existing = metricByKey[key] {
                metric = existing
            } else {
                metric = makeExercise(entry, profileId: profile.id, idByKey: idByKey)
                metric.sortOrder = sortOrder
                metric.profile = profile
                context.insert(metric)
                metricByKey[key] = metric
                idByKey[key] = metric.id
                sortOrder += 1
                changed = true
            }
            // Catalog-owned filing: (re-)file into the current group unless the exercise lives in
            // a user-created category (a foreign, non-catalog id), which stays put.
            let currentClusterId = metric.category?.id
            let isCatalogOwned = currentClusterId.map { catalogClusterIds.contains($0) } ?? true
            if isCatalogOwned {
                let cluster = groupCluster(
                    entry.group, profile: profile, clusterById: &clusterById, changed: &changed, context: context
                )
                if metric.category?.id != cluster.id {
                    metric.category = cluster
                    changed = true
                }
            }
        }
        if changed { context.saveChanges() }
    }

    /// Builds (but does not insert) the `Exercise` for `entry`, wiring a variation to its
    /// base's actual id (from `idByKey`) or the deterministic id as a fallback. The caller sets
    /// `sortOrder`/`profile` and inserts.
    @MainActor
    private static func makeExercise(
        _ entry: Entry, profileId: UUID, idByKey: [String: UUID]
    ) -> Exercise {
        let metric = Exercise()
        metric.id = .builtInExerciseId(profileId: profileId, slug: entry.slug)
        metric.name = entry.name
        metric.catalogKey = importKey(for: entry.slug)
        metric.kind = entry.kind
        if let target = entry.target { metric.target = target }
        if let loaded = entry.loaded { metric.load = loaded }
        if let baseSlug = entry.baseSlug {
            metric.oneRMBaseExerciseId = idByKey[importKey(for: baseSlug)]
                ?? .builtInExerciseId(profileId: profileId, slug: baseSlug)
            metric.oneRMFactor = entry.factor
        }
        metric.strainFactor = entry.strainFactor
        metric.muscleShares = entry.shares
        return metric
    }

    /// Finds or creates the group category for `slug` (recursively for its parent). Deterministic
    /// id lookup, never re-parented; a reused category's `sortOrder` is refreshed to the current
    /// group order so a restructured layout displays in its new order.
    @MainActor
    private static func groupCluster(
        _ slug: String, profile: AthleteProfile,
        clusterById: inout [UUID: ExerciseCategory], changed: inout Bool, context: ModelContext
    ) -> ExerciseCategory {
        let clusterId = UUID.builtInExerciseClusterId(profileId: profile.id, slug: slug)
        if let existing = clusterById[clusterId] {
            if let order = groupOrder[slug], existing.sortOrder != order {
                existing.sortOrder = order
                changed = true
            }
            return existing
        }
        let meta = groupBySlug[slug] ?? Group(slug, slug, color: ExerciseCategory().colorHex)
        let cluster = ExerciseCategory()
        cluster.id = clusterId
        cluster.name = meta.name
        cluster.colorHex = meta.colorHex
        cluster.sortOrder = groupOrder[slug] ?? 0
        cluster.profile = profile
        if let parentSlug = meta.parentSlug {
            cluster.parent = groupCluster(
                parentSlug, profile: profile, clusterById: &clusterById, changed: &changed, context: context
            )
        }
        context.insert(cluster)
        clusterById[clusterId] = cluster
        changed = true
        return cluster
    }

    /// Seeds the default catalog into every profile — the athlete's own and each coached athlete's
    /// (issue #579), so a catalog update reaches all of them. Own profile first. No-op when no
    /// profile exists yet.
    @MainActor
    public static func seedDefaults(context: ModelContext) {
        let profiles = (try? context.fetch(FetchDescriptor<AthleteProfile>())) ?? []
        var ordered = profiles.coachedAthletes
        if let own = profiles.ownProfile { ordered.insert(own, at: 0) }
        for profile in ordered {
            seedDefaults(profile: profile, context: context)
        }
    }
}
