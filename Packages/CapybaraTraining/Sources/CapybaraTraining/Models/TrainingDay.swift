import Foundation
import SwiftData

/// One day of training within a cycle: a dated, ordered list of `PlannedExercise`s plus a
/// lifecycle status. The date is fixed at generation time from the block's weekday pattern;
/// planning shows it read-only, and a day can be moved only at execution via the session's
/// move-day picker.
@Model
public final class TrainingDay {
    public var id: UUID = UUID()
    public var date: Date = Date()
    public var sortOrder: Int = 0
    public var note: String = ""
    var statusRawValue: String = "planned"
    /// 0 = template day (iteration 0); >0 = generated copy from `ProgressionGenerator`. Lets
    /// "materialize" cleanly regenerate the repeated iterations without duplicating the template.
    public var iterationIndex: Int = 0
    /// Training duration in seconds (entered/derived at log time). nil = unknown.
    public var durationSeconds: Double?
    /// Issue #269: mean completion-to-completion gap across the day's performed sets (excluding
    /// any gap spanning a pause — see `RestTimeAnalytics`), stamped once at finish. nil = unknown
    /// (never finished, or no eligible gaps that session).
    public var averageSetGapSeconds: Double?
    /// Issue #269: how many gaps fed `averageSetGapSeconds` — lets a reader judge the average's
    /// confidence (e.g. a single-gap day) without recomputing it. nil alongside the average.
    public var setGapSampleCount: Int?
    /// Issue #268/#269: pause-aware elapsed time from Start to the first working set logged
    /// (`ActiveWorkoutState.firstSetElapsed`), stamped at finish. nil = unknown (never finished,
    /// or the stopwatch was never started).
    public var timeToFirstSetSeconds: Double?
    /// Issue #392: the moment the stopwatch was actually armed for this day — stamped once
    /// (only-if-nil) by `TrainingSessionScreen`'s Start write paths, never derived at finish (a
    /// session can reach `.completed` via auto-finish (#43) with no Finish tap at all). Cleared
    /// alongside the other finish-time fields on reopen/skip so a re-run re-stamps its own start.
    /// nil for a day never started, AND for one trained before this field existed — the calendar
    /// export falls back to deriving an estimate from `latestCompletedAt`/`durationSeconds` in
    /// that case (see `CalendarEventWindow`).
    public var startedAt: Date?
    /// Issue #445: when this day was last handed to an upload app (such as StraUpload) as a FIT
    /// file ("Send to Strava") — set only when the share sheet reports a completed hand-off to
    /// another app's extension, never on cancel, Save to Files or AirDrop. Drives the "sent"
    /// mark; sending again just moves it. Deliberately NOT cleared on reopen/skip: it records
    /// that a share happened, which stays true. nil = never sent (and every day trained before
    /// this field existed).
    public var fitSharedAt: Date?
    /// Issue #519: the `EKEvent.eventIdentifier` of this day's calendar entry, written by "Add
    /// week to calendar" or "Add to Calendar". The app keeps that one event in step with the day
    /// (moved, finished, skipped — `CalendarSessionSync`) and never creates a second one. nil =
    /// not in a calendar (every day from before this field existed).
    public var calendarEventIdentifier: String?
    /// Issue #942: the start time a plan from Claude gave this session, in minutes after local
    /// midnight (0...1439); read for display, export and calendar through `scheduledStartMinute`.
    /// Kept apart from `date`, which stays the start of the day, so a change of time zone never
    /// invents a time for a day without one. nil = no start time (every day from before #942).
    public var plannedStartMinute: Int?

    /// Issue #446: strength or cycling, read through `sessionType`. Defaults to strength so every
    /// day stored before cycling existed reads unchanged.
    var sessionTypeRaw: String = SessionType.strength.rawValue
    /// Issue #446: the planned ride's title ("Threshold 3 × 8"); empty on strength days.
    public var rideName: String = ""
    /// Issue #446: the planned ride segments as JSON (`[RideSegment]`), read through
    /// `rideSegments`. nil on strength days.
    var rideSegmentsData: Data?
    /// Issue #448: what was ridden, as JSON (`RideResult`), read through `rideResult`. nil until
    /// a ride is finished.
    var rideResultData: Data?
    /// Issue #449: the finished ride's 1 Hz sensor recording (`RideSamples.encoded()`), read
    /// through `rideSamples`; nil without devices. A running ride records into
    /// `RideRecordingStore` and lands here with `RideDayActions.finish`.
    @Attribute(.externalStorage) var rideSamplesData: Data?
    /// Issue #462: what the ride was resolved with (`AppliedRideScaling`: profile values and the
    /// day's form) as JSON, read through `rideScaling`. Stamped when the ride starts; nil before,
    /// and for every ride from before #462 (which then rides its planned watts unchanged).
    var rideScalingData: Data?
    /// Issue #468: form changes taken during the ride (`[RideFormChange]`) as JSON, read through
    /// `rideFormChanges`. nil without any; cleared by a fresh start.
    var rideFormChangesData: Data?
    /// Issue #463: the library template this ride day plans (`RideTemplate.id`), kept relative;
    /// its watts are resolved only when the ride starts (`RideDayActions.stampStart`, which then
    /// writes them into `rideSegments`). nil for a ride written in absolute watts.
    public var rideTemplateId: String?
    /// Issue #463/#465: the plan's own adjustment of all values for a template day, in percent
    /// (Claude's `scalePercent`, or set per ride in the block, issue #1062). nil = none.
    public var ridePlanPercent: Int?
    /// Issue #464: how a ride started from the Ride tab came about (`RideOrigin`), read through
    /// `rideOrigin`. nil for a ride from a plan.
    var rideOriginRaw: String?

    public var cycle: TrainingCycle?

    @Relationship(deleteRule: .cascade, inverse: \PlannedExercise.day)
    public var exercises: [PlannedExercise] = []

    @Transient var rideSegmentsCache = DecodeCache<[RideSegment]>()
    @Transient var rideResultCache = DecodeCache<RideResult?>()
    @Transient var rideScalingCache = DecodeCache<AppliedRideScaling?>()
    @Transient var rideFormChangesCache = DecodeCache<[RideFormChange]>()
    @Transient var rideSamplesCache = DecodeCache<RideSamples?>()

    public init() {}

    /// Typed view of `sessionTypeRaw`. Falls back to `.strength`.
    public var sessionType: SessionType {
        get { SessionType(rawValue: sessionTypeRaw) ?? .strength }
        set { sessionTypeRaw = newValue.rawValue }
    }

    public var isCycling: Bool { sessionType == .cycling }

    /// The planned ride (issue #446). Empty on strength days and for an undecodable blob.
    public var rideSegments: [RideSegment] {
        get {
            rideSegmentsCache.resolve(rideSegmentsData, fallback: []) {
                try? JSONDecoder().decode([RideSegment].self, from: $0)
            }
        }
        set {
            rideSegmentsData = newValue.isEmpty ? nil : StoredJSON.encode(newValue, keeping: rideSegmentsData)
        }
    }

    /// The ridden result (issue #448); nil before the ride is finished or for an undecodable blob.
    public var rideResult: RideResult? {
        get {
            rideResultCache.resolve(rideResultData, fallback: nil) { data -> RideResult?? in
                guard let result = try? JSONDecoder().decode(RideResult.self, from: data) else { return nil }
                return .some(result)
            }
        }
        set {
            rideResultData = newValue.flatMap { StoredJSON.encode($0, keeping: rideResultData) }
        }
    }

    /// The scaling the ride started with (issue #462); nil before a start.
    public var rideScaling: AppliedRideScaling? {
        get {
            rideScalingCache.resolve(rideScalingData, fallback: nil) { data -> AppliedRideScaling?? in
                guard let scaling = try? JSONDecoder().decode(AppliedRideScaling.self, from: data) else { return nil }
                return .some(scaling)
            }
        }
        set { rideScalingData = newValue.flatMap { StoredJSON.encode($0, keeping: rideScalingData) } }
    }

    /// Issue #468: the form changes taken during the ride, oldest first; empty without any.
    public var rideFormChanges: [RideFormChange] {
        get {
            rideFormChangesCache.resolve(rideFormChangesData, fallback: []) {
                try? JSONDecoder().decode([RideFormChange].self, from: $0)
            }
        }
        set {
            rideFormChangesData = newValue.isEmpty
                ? nil : StoredJSON.encode(newValue, keeping: rideFormChangesData)
        }
    }

    /// The segments this ride actually runs against (issue #462): the plan with the day's form
    /// applied once the ride has started, else the plan as written, and from a segment on the
    /// form changes taken during the ride (#468). The live ride, its result, the FIT file and the
    /// export all read this, so they agree on the targets.
    /// Issue #856: worked out by `RiddenSegments`, which the MCP server's `ride_history` reads too.
    public var effectiveRideSegments: [RideSegment] {
        // A template day's segments were resolved with the form at the start already.
        RiddenSegments.resolve(
            rideSegments, isTemplateRide: rideTemplateId != nil, form: rideScaling?.scaling, changes: rideFormChanges
        )
    }

    /// Issue #932: the segments as `effectiveRideSegments` resolves them, but with only `changes`
    /// taken during the ride, so the ride screen's graph can show each change from its own second
    /// (and the plan as written with none).
    public func resolvedRideSegments(changes: [RideFormChange]) -> [RideSegment] {
        RiddenSegments.resolve(
            rideSegments, isTemplateRide: rideTemplateId != nil, form: rideScaling?.scaling, changes: changes
        )
    }

    /// Issue #852: the segments as `effectiveRideSegments` has them, but without the heart-rate
    /// brake's steps: what the brake measures its floor and plan against.
    public var rideSegmentsBeforeBrake: [RideSegment] {
        RiddenSegments.resolve(
            rideSegments, isTemplateRide: rideTemplateId != nil, form: rideScaling?.scaling,
            changes: rideFormChanges.filter { !$0.isBrakeStep }
        )
    }

    /// The athlete's own templates, reached through the day's block.
    public var availableCustomRideTemplates: [RideTemplate] {
        cycle?.block?.profile?.customRideTemplates ?? []
    }

    /// The template this day plans, if any and still known.
    public var rideTemplate: RideTemplate? {
        rideTemplateId.flatMap { RideLibrary.template(id: $0, custom: availableCustomRideTemplates) }
    }

    /// The plan's adjustment of this library day in percent: the day's own (Claude's
    /// `scalePercent`) plus what its week still holds in a store from before issue #1062 (#465),
    /// within −20…+10.
    public var effectiveRidePlanPercent: Int {
        InterchangeRidePlan.clampedPercent((ridePlanPercent ?? 0) + (cycle?.rideScalePercent ?? 0))
    }

    /// What the ride would run against if it started now (issue #463): a template resolved with
    /// `profile` × the plan's percentage × the chosen form, else `effectiveRideSegments`.
    public func previewRideSegments(profile: PowerProfile?) -> [RideSegment] {
        // Once started, the resolved segments are on the day.
        guard let template = rideTemplate, status == .planned, startedAt == nil else { return effectiveRideSegments }
        return template.resolve(
            profile: profile, scaling: rideScaling?.scaling ?? DailyScaling(), planPercent: effectiveRidePlanPercent
        ).segments
    }

    /// The planned length in seconds: the template's before the start, else the segments'.
    public var plannedRideSeconds: Int {
        rideSegments.isEmpty ? rideTemplate?.totalSeconds ?? 0 : rideSegments.totalSeconds
    }

    /// The power profile of the athlete this day belongs to.
    public var ownerPowerProfile: PowerProfile? { cycle?.block?.profile?.powerProfile }

    /// Whether this ride has anything to ride: segments, a known template, or no fixed plan at
    /// all (a free ride).
    public var hasRidePlan: Bool { !rideSegments.isEmpty || rideTemplate != nil || isFreeRide }

    /// Issue #464: where a ride started from the Ride tab came from; nil for a planned ride.
    public var rideOrigin: RideOrigin? {
        get { rideOriginRaw.flatMap(RideOrigin.init(rawValue:)) }
        set { rideOriginRaw = newValue?.rawValue }
    }

    /// A free ride with no fixed end (issue #464) that hasn't been saved yet. Once saved, its
    /// settings are its segments and it shows like any ridden day.
    public var isFreeRide: Bool { rideOrigin == .free && rideResult == nil }

    /// The ride's sensor recording (issue #449); nil without one or for an undecodable blob.
    /// Memoized on the blob (performance review M6): the result page reads it three times when
    /// it opens, and once per earlier ride of the same unit.
    public var rideSamples: RideSamples? {
        get {
            rideSamplesCache.resolve(rideSamplesData, fallback: nil) { data -> RideSamples?? in
                RideSamples(data: data).map { .some($0) }
            }
        }
        set { rideSamplesData = newValue.map { $0.encoded() } }
    }

    /// The recording for a pass that reads it once and keeps only its result (the load, time and
    /// curve caches, the export): the memo when a screen already holds it, else decoded and
    /// dropped, so a pass over every ride doesn't keep every recording in memory (code review E6).
    public var rideSamplesReadOnce: RideSamples? {
        if rideSamplesCache.key == rideSamplesData, let held = rideSamplesCache.value { return held }
        return rideSamplesData.flatMap(RideSamples.init(data:))
    }

    /// Copies a template day's session type and ride plan onto this day — the cycling half of
    /// what `BlockPlanner` does with exercises when it duplicates a day.
    public func copyRidePlan(from template: TrainingDay) {
        sessionTypeRaw = template.sessionTypeRaw
        rideName = template.rideName
        // A library day copies its unit, not the watts a ride of it was resolved to (#465).
        rideSegmentsData = template.rideTemplateId == nil ? template.rideSegmentsData : nil
        rideTemplateId = template.rideTemplateId
        ridePlanPercent = template.ridePlanPercent
    }

    /// Typed view of `statusRawValue`. Falls back to `.planned`.
    public var status: TrainingDayStatus {
        get { TrainingDayStatus(rawValue: statusRawValue) ?? .planned }
        set { statusRawValue = newValue.rawValue }
    }

    public var sortedExercises: [PlannedExercise] {
        exercises.sorted { $0.sortOrder < $1.sortOrder }
    }

    /// The latest `LoggedSet.completedAt` among this day's exercises — the "last thing the app
    /// actually recorded" anchor both `CrashedSessionNormalizer` (issue #319) and
    /// `IdleSessionNormalizer` (issue #352) pause an orphaned/idle running stopwatch at, in place
    /// of the crash/idle-blind `Date()`. `nil` when nothing has been logged yet.
    public var latestCompletedAt: Date? {
        exercises.flatMap(\.sortedLoggedSets).compactMap(\.completedAt).max()
    }
}
