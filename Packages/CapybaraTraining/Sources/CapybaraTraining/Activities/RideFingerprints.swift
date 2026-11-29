import Foundation
import SwiftData

/// Makes the stored `RideFingerprint` of every imported ride that has none yet (performance
/// review H3). The app reads the work with `pending`, works each fingerprint out off the main
/// actor (`RideFingerprint.make`) and writes the results back with `store`; the decoding of the
/// series, the expensive part, never runs on the main actor.
@MainActor public enum RideFingerprints {

    /// One ride whose fingerprint is to be made: a copy of its series, so the work can leave
    /// the main actor.
    public struct Job: Sendable {
        public let id: UUID
        public let seriesData: Data
        public let distanceMeters: Double?
    }

    /// Up to `limit` imported rides with a series and without a fingerprint of today's rules, newest first
    /// (the Progress tab looks at the recent ones first).
    public static func pending(in context: ModelContext, limit: Int) throws -> [Job] {
        let descriptor = FetchDescriptor<ExternalActivity>(sortBy: [SortDescriptor(\.startDate, order: .reverse)])
        var jobs: [Job] = []
        for activity in try context.fetch(descriptor)
        where activity.sport.isCycling && activity.fingerprint?.isCurrent != true {
            guard let data = activity.seriesData else { continue }
            jobs.append(Job(id: activity.id, seriesData: data, distanceMeters: activity.distanceMeters))
            if jobs.count >= limit { break }
        }
        return jobs
    }

    /// Works the fingerprints of `jobs` out; nonisolated, for a detached task.
    nonisolated public static func make(_ jobs: [Job]) -> [UUID: Data] {
        var results: [UUID: Data] = [:]
        for job in jobs {
            if let data = RideFingerprint.make(seriesData: job.seriesData, distanceMeters: job.distanceMeters) {
                results[job.id] = data
            }
        }
        return results
    }

    /// Writes `results` back, made from `jobs`, and returns how many it stored. A ride whose
    /// series was replaced meanwhile is left alone, so a fingerprint never describes another
    /// series; the next pass makes it anew. Doesn't save.
    @discardableResult
    public static func store(_ results: [UUID: Data], from jobs: [Job], in context: ModelContext) throws -> Int {
        let seriesByID = Dictionary(jobs.map { ($0.id, $0.seriesData) }) { first, _ in first }
        var stored = 0
        let ids = Array(results.keys)
        let descriptor = FetchDescriptor<ExternalActivity>(predicate: #Predicate { ids.contains($0.id) })
        for activity in try context.fetch(descriptor) {
            guard let data = results[activity.id], let series = seriesByID[activity.id],
                  activity.fingerprint?.isCurrent != true, activity.seriesData == series else { continue }
            activity.fingerprintData = data
            stored += 1
        }
        return stored
    }
}
