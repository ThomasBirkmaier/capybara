import Foundation

/// Issue #856: the targets a ride ran against, from what a day (or its export) stores: the
/// segments as written, the day's form at the start, and the form changes and heart-rate brake
/// steps taken during the ride. `TrainingDay.effectiveRideSegments` and the MCP server's
/// `ride_history` both read them here, so the two never disagree.
nonisolated public enum RiddenSegments {

    /// `segments` as ridden. A template ride's segments were resolved with the day's form at the
    /// start already, so `form` only applies to a ride written in watts, and there only its
    /// overall percentage (`AppliedRideScaling.applyToAbsolute`). Then every form change from its
    /// segment on and each brake step on its own segment (`RideFormChange.apply`).
    public static func resolve(
        _ segments: [RideSegment], isTemplateRide: Bool, form: DailyScaling?, changes: [RideFormChange]
    ) -> [RideSegment] {
        var planned = segments
        if let form, !isTemplateRide {
            planned = AppliedRideScaling(profile: nil, scaling: form).applyToAbsolute(segments)
        }
        return RideFormChange.apply(changes, to: planned)
    }

    /// The target in watts a segment holds: its ERG target, else the middle of its power range,
    /// rounded; nil without either.
    public static func targetWatts(_ segment: RideSegment) -> Int? {
        if let erg = segment.ergWatts { return erg }
        return segment.power.map { Int((($0.lower + $0.upper) / 2).rounded()) }
    }
}

nonisolated extension InterchangeCyclingSession {
    /// Issue #856: the targets this exported ride ran against, exactly as
    /// `TrainingDay.effectiveRideSegments` had them: the segments as written, for a ride written in
    /// watts with the overall percentage of `result.scaling`, then `result.formChanges` (form
    /// changes, heart-rate brake steps and efforts moved by hand).
    public var riddenSegments: [RideSegment] {
        resolvedSegments(changes: (result?.formChanges ?? []).map(\.rideFormChange))
    }

    /// Issue #1144: `riddenSegments` without the efforts moved by hand, as
    /// `TrainingDay.rideSegmentsBeforeEfforts`: what the work intervals are picked from.
    public var segmentsBeforeEfforts: [RideSegment] {
        resolvedSegments(changes: (result?.formChanges ?? []).map(\.rideFormChange).filter { !$0.isEffortChange })
    }

    /// The segments under `changes`, some of the ride's own.
    func resolvedSegments(changes: [RideFormChange]) -> [RideSegment] {
        let form = result?.scaling.map {
            DailyScaling(
                overallPercent: $0.overallPercent, sprintPercent: $0.sprintPercent,
                anaerobicPercent: $0.anaerobicPercent, mapPercent: $0.mapPercent,
                thresholdPercent: $0.thresholdPercent
            )
        }
        return RiddenSegments.resolve(
            InterchangeRidePlan.segments(from: self), isTemplateRide: templateId != nil, form: form, changes: changes
        )
    }
}
