import Foundation

/// What `InterchangePlanValidator` needs to know about the athlete's data (issue #442), as plain
/// values so the validator stays pure and testable without SwiftData. Built from the store by
/// `make(profile:exercises:categories:blocks:snapshots:)`.
nonisolated public struct InterchangePlanLibrary: Equatable, Sendable {
    /// One library exercise as the plan rules see it.
    nonisolated public struct ExerciseInfo: Equatable, Sendable {
        public var id: UUID
        public var name: String
        public var kind: ExerciseKind
        public var target: SetTarget
        public var load: SetLoad
        public var oneRepMaxBaseExerciseId: UUID?
        /// A variation's current factor (issue #603: shown as the old value of an adjustment).
        public var oneRepMaxFactor: Double?
        /// Muscle-group slug → share (issue #862: a new exercise that looks like this one gets a
        /// warning). Empty when unassigned.
        public var muscleShares: [String: Double]
        /// Issue #862: the resolved systemic load per hard set (`Strain.effectiveFactor`: own,
        /// else the base's, else the kind default), shown as the old value of an adjustment; nil
        /// for movement kinds.
        public var systemicLoad: Double?

        public init(
            id: UUID, name: String, kind: ExerciseKind, target: SetTarget, load: SetLoad,
            oneRepMaxBaseExerciseId: UUID? = nil, oneRepMaxFactor: Double? = nil,
            muscleShares: [String: Double] = [:], systemicLoad: Double? = nil
        ) {
            self.muscleShares = muscleShares
            self.systemicLoad = systemicLoad
            self.oneRepMaxFactor = oneRepMaxFactor
            self.id = id
            self.name = name
            self.kind = kind
            self.target = target
            self.load = load
            self.oneRepMaxBaseExerciseId = oneRepMaxBaseExerciseId
        }

        /// Plans via reps + RPE against a 1RM, never kg — `OneRepMax.treatAsMainLift`.
        public var plansAgainstOneRepMax: Bool {
            kind == .mainLift || oneRepMaxBaseExerciseId != nil
        }
    }

    public var exercises: [ExerciseInfo]
    /// Names of the profile's library categories (any level).
    public var categoryNames: [String]
    /// The latest `LoggedSet.completedAt` across the profile's blocks — the "stale export" check.
    public var lastLoggedSetAt: Date?
    /// Exercises with an own 1RM in any of the profile's snapshots (Progress › 1-rep maxes) — the
    /// fallback a block plans against when the plan gives no start 1RM.
    public var oneRepMaxExerciseIDs: Set<UUID>
    /// Issue #463: ride template ids a plan day may use — the built-in library plus the
    /// athlete's own templates.
    public var rideTemplateIDs: Set<String>
    /// Issue #463: the athlete's own ride templates and power profile, so the preview can show a
    /// library day in watts.
    public var customRideTemplates: [RideTemplate]
    public var powerProfile: PowerProfile?
    /// Issue #579: whose library this is, checked against the plan's `athleteId`; nil skips it.
    public var athlete: InterchangeAthlete?
    /// Issue #590: the calendar span of each block's strength days, which a history file's blocks
    /// may not overlap.
    public var blockSpans: [BlockSpan]
    /// Review M3: how many planned, not yet started ride days of the open blocks use each own
    /// template id — the days a plan that replaces the template changes.
    public var plannedRideTemplateDays: [String: Int]
    /// Issue #720: the athlete's training blocks (without the free-rides container), which a plan
    /// may replace while they haven't begun.
    public var existingBlocks: [ExistingBlock]
    /// Issue #720: the athlete's 1RM snapshots (Progress › 1-rep maxes), so the preview of a
    /// replaced block shows the 1RMs the import will freeze. Empty where unknown (MCP server).
    public var oneRepMaxSnapshots: [OneRepMaxSnapshot]

    /// One 1RM snapshot as plain values.
    nonisolated public struct OneRepMaxSnapshot: Equatable, Sendable {
        public var effectiveDate: Date
        public var oneRepMaxes: [UUID: Double]

        public init(effectiveDate: Date, oneRepMaxes: [UUID: Double]) {
            self.effectiveDate = effectiveDate
            self.oneRepMaxes = oneRepMaxes
        }
    }

    /// The first and last strength day of one of the athlete's blocks (issue #590).
    nonisolated public struct BlockSpan: Equatable, Sendable {
        public var name: String
        public var firstDay: Date
        public var lastDay: Date
        /// Issue #720: the block's id; nil for a span that isn't a stored block (a history file's).
        public var id: UUID?

        public init(name: String, firstDay: Date, lastDay: Date, id: UUID? = nil) {
            self.name = name
            self.firstDay = firstDay
            self.lastDay = lastDay
            self.id = id
        }

        /// The span of `dates`, nil without any.
        public static func of(name: String, dates: [Date], id: UUID? = nil) -> BlockSpan? {
            guard let first = dates.min(), let last = dates.max() else { return nil }
            return BlockSpan(name: name, firstDay: first, lastDay: last, id: id)
        }
    }

    public init(
        exercises: [ExerciseInfo], categoryNames: [String], lastLoggedSetAt: Date?,
        oneRepMaxExerciseIDs: Set<UUID> = [], customRideTemplates: [RideTemplate] = [],
        powerProfile: PowerProfile? = nil, athlete: InterchangeAthlete? = nil, blockSpans: [BlockSpan] = [],
        plannedRideTemplateDays: [String: Int] = [:], existingBlocks: [ExistingBlock] = [],
        oneRepMaxSnapshots: [OneRepMaxSnapshot] = []
    ) {
        self.existingBlocks = existingBlocks
        self.oneRepMaxSnapshots = oneRepMaxSnapshots
        self.athlete = athlete
        self.plannedRideTemplateDays = plannedRideTemplateDays
        self.blockSpans = blockSpans
        self.exercises = exercises
        self.categoryNames = categoryNames
        self.lastLoggedSetAt = lastLoggedSetAt
        self.oneRepMaxExerciseIDs = oneRepMaxExerciseIDs
        self.customRideTemplates = customRideTemplates
        self.powerProfile = powerProfile
        rideTemplateIDs = RideLibrary.ids(custom: customRideTemplates)
    }

    public func exercise(id: UUID) -> ExerciseInfo? {
        exercises.first { $0.id == id }
    }

    /// The library exercise with this name (trimmed, case-insensitive), if any.
    public func exercise(named name: String) -> ExerciseInfo? {
        let wanted = Self.normalizedName(name)
        return exercises.first { Self.normalizedName($0.name) == wanted }
    }

    /// The 1RMs a block starting on `date` freezes, by `PhysiologyResolver.snapshot(for:in:)`'s
    /// rule: the latest snapshot from on or before that day (latest in input order on a tie), else
    /// the earliest one (first in input order).
    public func oneRepMaxes(on date: Date, calendar: Calendar = .current) -> [UUID: Double] {
        var atOrBefore: OneRepMaxSnapshot?
        var earliest: OneRepMaxSnapshot?
        for candidate in oneRepMaxSnapshots {
            if calendar.startOfDay(for: candidate.effectiveDate) <= date,
               atOrBefore.map({ candidate.effectiveDate >= $0.effectiveDate }) ?? true {
                atOrBefore = candidate
            }
            if earliest.map({ candidate.effectiveDate < $0.effectiveDate }) ?? true {
                earliest = candidate
            }
        }
        return (atOrBefore ?? earliest)?.oneRepMaxes ?? [:]
    }

    public func hasCategory(named name: String) -> Bool {
        let wanted = Self.normalizedName(name)
        return categoryNames.contains { Self.normalizedName($0) == wanted }
    }

    /// The duplicate-name rule of the exercise editor: trimmed, case-insensitive.
    static func normalizedName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

extension InterchangePlanLibrary {
    /// Snapshot of `profile`'s library (the own or a coached athlete's, issue #579), filtered in
    /// memory (no `@Query` predicates on optional relationships).
    @MainActor
    public static func make(
        profile: AthleteProfile,
        exercises: [Exercise],
        categories: [ExerciseCategory],
        blocks: [TrainingBlock],
        snapshots: [StrengthSnapshot]
    ) -> InterchangePlanLibrary {
        let infos = exerciseInfos(exercises.filter { $0.profile?.id == profile.id })
        let names = categories.filter { $0.profile?.id == profile.id }.map(\.name)
        let ownBlocks = blocks.filter { $0.profile?.id == profile.id }
        let lastLogged = ownBlocks
            .flatMap(\.allDays)
            .compactMap(\.latestCompletedAt)
            .max()
        let ownSnapshots = snapshots.filter { $0.profile?.id == profile.id }
        let withOneRepMax = ownSnapshots
            .reduce(into: Set<UUID>()) { ids, snapshot in ids.formUnion(snapshot.oneRepMaxes.keys) }
        return InterchangePlanLibrary(
            exercises: infos, categoryNames: names, lastLoggedSetAt: lastLogged,
            oneRepMaxExerciseIDs: withOneRepMax,
            customRideTemplates: profile.customRideTemplates,
            powerProfile: profile.powerProfile,
            athlete: InterchangeAthlete(profile),
            // The free-rides container holds rides only and spans any dates.
            blockSpans: ownBlocks.filter { !$0.holdsFreeRides }.compactMap { block in
                BlockSpan.of(
                    name: block.name, dates: block.allDays.filter { !$0.isCycling }.map(\.date), id: block.id
                )
            },
            plannedRideTemplateDays: Self.plannedTemplateDays(
                ownBlocks.filter { BlockLifecycle.isOpen($0.lifecycleCandidate) }.flatMap(\.allDays)
                    .filter { $0.isCycling && $0.status == .planned && $0.startedAt == nil }
                    .compactMap(\.rideTemplateId)
            ),
            existingBlocks: ownBlocks.filter { !$0.holdsFreeRides }.map { ExistingBlock($0) },
            oneRepMaxSnapshots: ownSnapshots.map {
                OneRepMaxSnapshot(effectiveDate: $0.effectiveDate, oneRepMaxes: $0.oneRepMaxes)
            }
        )
    }

    /// Counts each template id (review M3).
    nonisolated public static func plannedTemplateDays(_ templateIDs: [String]) -> [String: Int] {
        templateIDs.reduce(into: [:]) { counts, id in counts[id, default: 0] += 1 }
    }

    /// The plan rules' view of `exercises` (already filtered to one profile).
    @MainActor
    public static func exerciseInfos(_ exercises: [Exercise]) -> [ExerciseInfo] {
        exercises.map {
            ExerciseInfo(
                id: $0.id, name: $0.name, kind: $0.kind, target: $0.target, load: $0.load,
                oneRepMaxBaseExerciseId: $0.oneRMBaseExerciseId, oneRepMaxFactor: $0.oneRMFactor,
                muscleShares: $0.muscleSharesBySlug,
                systemicLoad: Strain.effectiveFactor(for: $0, allMetrics: exercises)
            )
        }
    }
}
