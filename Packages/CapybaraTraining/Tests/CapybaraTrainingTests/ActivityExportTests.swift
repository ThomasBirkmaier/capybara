import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #592: imported activities in the Claude exchange — summaries only, all of them in the
/// history, the last eight weeks in the context, never in a coached athlete's files.
@MainActor
@Suite("ActivityExport")
struct ActivityExportTests {
    private typealias Compact = InterchangeCompactExport
    private let now = Date(timeIntervalSince1970: 1_764_000_000)

    private func makeActivity(daysAgo: Double, sport: ActivitySport, note: String = "") -> ExternalActivity {
        let activity = ExternalActivity()
        activity.sport = sport
        activity.source = .stravaArchive
        activity.name = "\(sport.rawValue) \(Int(daysAgo))"
        activity.notes = note
        activity.startDate = now.addingTimeInterval(-daysAgo * 86_400)
        activity.elapsedSeconds = 3_725.4
        activity.movingSeconds = 3_600.2
        activity.distanceMeters = 30_456
        activity.ascentMeters = 250.6
        activity.averagePower = sport.isCycling ? 190 : nil
        activity.averageHeartRate = 140
        activity.calories = 800
        return activity
    }

    private func export(for profile: AthleteProfile, activities: [ExternalActivity]) -> InterchangeExport {
        InterchangeExportBuilder.build(
            profile: profile, exercises: [], snapshots: [], blocks: [], activities: activities,
            metadata: .init(exportedAt: now, appVersion: "1.0 (1)", unitPreference: .kg)
        )
    }

    @Test("History has every activity as a row, the context only the last eight weeks")
    func sr_a9d6ea7f_ak_s6m5_rowsAndWindow() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        // The export writes dates to the second; a whole-second creation date keeps the round trip
        // below exact (`AthleteProfile()` stamps `Date()` with its fraction).
        profile.createdAt = now
        context.insert(profile)
        let old = makeActivity(daysAgo: 70, sport: .ride)
        let run = makeActivity(daysAgo: 10, sport: .run, note: "Locker")
        let ride = makeActivity(daysAgo: 3, sport: .ride, note: "  ")
        for activity in [ride, old, run] { context.insert(activity) }

        let snapshot = export(for: profile, activities: [ride, old, run])
        #expect(snapshot.activities?.map(\.id) == [old.id, run.id, ride.id])

        let history = Compact.history(from: snapshot, generation: 1)
        let columns = try #require(history.columns.activities)
        let rows = try #require(history.activities)
        #expect(rows.count == 3)
        #expect(rows.allSatisfy { $0.count == columns.count })
        let last = try #require(rows.last)
        func cell(_ name: String) -> Compact.Cell? { columns.firstIndex(of: name).map { last[$0] } }
        #expect(cell("id") == .string(ride.id.uuidString))
        #expect(cell("sport") == .string("ride"))
        #expect(cell("movingSeconds") == .int(3_600))
        #expect(cell("elapsedSeconds") == .int(3_725))
        #expect(cell("distanceKm") == .double(30.46))
        #expect(cell("ascentM") == .int(251))
        #expect(cell("avgPower") == .int(190))
        #expect(cell("maxPower") == .null)
        #expect(cell("source") == .string("stravaArchive"))
        #expect(history.activityNotes == [run.id.uuidString: "Locker"])

        let contextFile = Compact.context(from: snapshot, generation: 1, historyGeneration: 1, historyCurrent: true)
        #expect(contextFile.activities?.map { $0.first } == [.string(run.id.uuidString), .string(ride.id.uuidString)])
        #expect(contextFile.activityNotes == [run.id.uuidString: "Locker"])

        let data = try InterchangeExportEncoder.encodeCompact(history)
        #expect(try InterchangeExportEncoder.decodeCompact(Compact.History.self, from: data) == history)
    }

    @Test("Without activities the tables are left out; a coached athlete never gets them")
    func sr_a9d6ea7f_ak_s6m5_absentTables() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let own = AthleteProfile()
        context.insert(own)
        let coached = AthleteProfile()
        coached.isCoachedAthlete = true
        context.insert(coached)
        let ride = makeActivity(daysAgo: 1, sport: .ride)
        context.insert(ride)

        #expect(export(for: coached, activities: [ride]).activities == nil)
        let empty = Compact.history(from: export(for: own, activities: []), generation: 1)
        #expect(empty.activities == nil)
        #expect(empty.activityNotes == nil)
        let text = String(decoding: try InterchangeExportEncoder.encodeCompact(empty), as: UTF8.self)
        #expect(!text.contains(#""activities":[["#))
    }

    @Test("A file from before the activity table still decodes")
    func sr_a9d6ea7f_ak_s6m5_olderFileDecodes() throws {
        let container = try TestSchema.makeContainer()
        let profile = AthleteProfile()
        container.mainContext.insert(profile)
        var history = Compact.history(from: export(for: profile, activities: []), generation: 1)
        history.columns.activities = nil
        let data = try InterchangeExportEncoder.encodeCompact(history)
        let decoded = try InterchangeExportEncoder.decodeCompact(Compact.History.self, from: data)
        #expect(decoded.columns.activities == nil)
        #expect(decoded.activities == nil)
    }
}
