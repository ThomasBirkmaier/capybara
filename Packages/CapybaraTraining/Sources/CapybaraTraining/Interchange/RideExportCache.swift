import Foundation

/// Issue #702: the exported result of a ridden day, kept for the app's lifetime. Working it out
/// reads the whole 1 Hz recording (10-second means, best efforts, balance, decoupling), which
/// was nearly all of an export build's time, and the export is built again after every save.
///
/// A day's entry holds the stored blobs it was made from and only counts while the day's are
/// byte for byte the same. So a correction, a new recording, another form and a restored backup
/// are always worked out anew, and nothing has to remember to invalidate the cache.
///
/// Whether the ride counts as ridden (the day's status) is not part of it:
/// `InterchangeRidePlan.exportedResult(of:)` decides that before it asks here. The entry of a
/// deleted day stays until the app ends; it is a few kilobytes.
@MainActor enum RideExportCache {
    /// Everything the exported result is worked out from, as the day stores it. Nothing else goes
    /// in: the decoupling and the work figures (#856) are measured without the athlete's profile,
    /// and a template day's targets were written into its segments when the ride started.
    /// Whatever `exportedResult(of:)` reads from the day in future belongs here too.
    private struct Inputs: Equatable {
        var result: Data?
        var samples: Data?
        var scaling: Data?
        var formChanges: Data?
        var segments: Data?
        var templateId: String?

        init(_ day: TrainingDay) {
            result = day.rideResultData
            samples = day.rideSamplesData
            scaling = day.rideScalingData
            formChanges = day.rideFormChangesData
            segments = day.rideSegmentsData
            templateId = day.rideTemplateId
        }
    }

    private struct Entry {
        var inputs: Inputs
        var result: InterchangeCyclingSession.Result?
    }

    private static var entries: [UUID: Entry] = [:]

    /// How often a result was worked out instead of found. Pure instrumentation for the tests,
    /// like `DecodeCache.decodeCount`; no production code reads it.
    private(set) static var computeCount = 0

    /// The day's exported result: the kept one while the day's blobs are unchanged, else
    /// `compute()`, which is kept from then on.
    static func result(
        of day: TrainingDay, compute: () -> InterchangeCyclingSession.Result?
    ) -> InterchangeCyclingSession.Result? {
        let inputs = Inputs(day)
        if let entry = entries[day.id], entry.inputs == inputs { return entry.result }
        computeCount += 1
        let result = compute()
        entries[day.id] = Entry(inputs: inputs, result: result)
        return result
    }

    /// Forgets every result, as a freshly launched app has none (the simulation measures that).
    static func reset() {
        entries.removeAll()
    }
}
