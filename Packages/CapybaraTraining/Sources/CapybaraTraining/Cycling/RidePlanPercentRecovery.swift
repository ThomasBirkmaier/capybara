import Foundation
import SwiftData

/// Issue #1111: the first version of `RideWeekScaleFold` (TestFlight only) cleared a week's
/// percentage without giving it to the rides already ridden, and a week changed after a ride hands
/// that ride a percentage it wasn't ridden at. This one-time pass works the right one out: a ridden library ride keeps its watts, the profile it started with and the day's form,
/// so the percentage is the one at which its template gives exactly these watts.
///
/// Watts are rounded to 5 W, so several neighbouring percentages can fit; the middle one is taken.
/// A ride whose present percentage fits stays as it is, and so does one that no percentage
/// explains or that holds no profile (ticked off by hand).
///
/// A template edited after the ride would look the same as a lost percentage. So a ride counts
/// only when an earlier ride of the same template fits its present percentage: the template then
/// still is what it was.
nonisolated public enum RidePlanPercentRecovery {

    /// Returns `true` when the pass ran to completion (including "nothing to change"), `false`
    /// when the fetch or the save threw. Safe to repeat: a recovered percentage fits its watts.
    @MainActor
    @discardableResult
    public static func run(context: ModelContext) -> Bool {
        guard let days = try? context.fetch(FetchDescriptor<TrainingDay>()) else { return false }
        var changed = false
        let ridden = days.filter(isRidden)
        for rides in Dictionary(grouping: ridden, by: Workout.init).values {
            // The earliest ride its template still explains.
            guard let proof = rides.filter({ fits($0, percent: $0.effectiveRidePlanPercent) }).map(\.date).min()
            else { continue }
            for day in rides where day.date > proof {
                guard let percent = lostPercent(of: day) else { continue }
                day.ridePlanPercent = percent == 0 ? nil : percent
                changed = true
            }
        }
        guard changed else { return true }
        do {
            try context.saveChangesOrThrow()
            return true
        } catch {
            // Nothing half-done stays pending for a later, unrelated save.
            context.rollback()
            return false
        }
    }

    /// One athlete's template.
    nonisolated private struct Workout: Hashable {
        var athlete: PersistentIdentifier?
        var template: String?

        @MainActor
        init(_ day: TrainingDay) {
            athlete = day.cycle?.block?.profile?.persistentModelID
            template = day.rideTemplateId
        }
    }

    /// A library ride of a block with a result, also while it is reopened; never one started from
    /// the Ride tab, which no week scaled.
    @MainActor
    private static func isRidden(_ day: TrainingDay) -> Bool {
        day.isCycling && day.rideTemplateId != nil && day.rideOrigin == nil
            && day.cycle?.rideScalePercent == nil
            && (day.status == .completed || day.rideResult != nil)
    }

    /// The percentage `day` was planned at, when the one it holds doesn't explain its watts and
    /// another does.
    @MainActor
    static func lostPercent(of day: TrainingDay) -> Int? {
        guard !fits(day, percent: day.effectiveRidePlanPercent) else { return nil }
        let fitting = InterchangeRidePlan.scalePercentRange.filter { fits(day, percent: $0) }
        return fitting.isEmpty ? nil : fitting[fitting.count / 2]
    }

    /// Whether `day`'s template at `percent` gives exactly the watts the ride was started with.
    @MainActor
    private static func fits(_ day: TrainingDay, percent: Int) -> Bool {
        guard let template = day.rideTemplate, let started = day.rideScaling, let profile = started.profile,
              day.rideSegments.contains(where: { $0.power != nil })
        else { return false }
        let planned = template.resolve(profile: profile, scaling: started.scaling, planPercent: percent).segments
        return planned.map(\.seconds) == day.rideSegments.map(\.seconds)
            && planned.map(\.power) == day.rideSegments.map(\.power)
    }
}
