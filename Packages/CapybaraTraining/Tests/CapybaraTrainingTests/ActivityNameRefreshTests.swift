import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #622: activities imported without Strava's `activities.csv` have no name; importing the
/// archive again fills in empty names and descriptions, and never overwrites one.
@MainActor
@Suite("ActivityNameRefresh")
struct ActivityNameRefreshTests {
    private let start = Date(timeIntervalSince1970: 1_748_757_600)

    private func parsed(
        name: String = "", notes: String = "", sport: ActivitySport = .ride, dayOffset: Double = 0,
        hasBalance: Bool = false, seriesData: Data? = nil
    ) -> ParsedActivity {
        ParsedActivity(
            source: .stravaArchive, fileFormat: .fit, sport: sport, name: name, notes: notes,
            start: start.addingTimeInterval(dayOffset * 86_400), elapsedSeconds: 3_600, movingSeconds: 3_500,
            distanceMeters: 30_000, ascentMeters: nil, averagePower: 190, maxPower: nil, averageHeartRate: nil,
            maxHeartRate: nil, averageCadence: nil, calories: nil, sourceFileName: "activities/1.fit.gz",
            externalID: "", seriesData: seriesData, hasBalance: hasBalance
        )
    }

    @Test("A duplicate with a name is offered for an imported activity, never for a session trained in Capybara")
    func sr_e4700df9_ak_ryjh_previewOffersName() {
        let id = UUID()
        let known = [
            KnownActivity(start: start, durationSeconds: 3_600, activityID: id),
            KnownActivity(start: start.addingTimeInterval(86_400), durationSeconds: 3_600)
        ]
        let preview = ActivityImport.preview(
            [parsed(name: "Morning loop", notes: "Windy"), parsed(name: "Trained", dayOffset: 1)], known: known
        )
        #expect(preview.toImport.isEmpty)
        #expect(preview.toRefresh == [
            ActivityRefresh(activityID: id, name: "Morning loop", notes: "Windy", sport: .ride)
        ])
        #expect(preview.nameRefreshCount == 1)
        #expect(preview.balanceRefreshCount == 0)
        #expect(preview.hasChanges)

        let nameless = ActivityImport.preview([parsed()], known: known)
        #expect(nameless.toRefresh.isEmpty)
        #expect(!nameless.hasChanges)
    }

    @Test("Two files of the same activity: the name of one and the balance of the other both arrive")
    func sr_e4700df9_ak_ryjh_previewMergesDuplicates() {
        let id = UUID()
        let known = [KnownActivity(start: start, durationSeconds: 3_600, activityID: id)]
        let preview = ActivityImport.preview(
            [parsed(name: "Loop"), parsed(hasBalance: true, seriesData: Data([2, 1]))], known: known
        )
        #expect(preview.toRefresh == [
            ActivityRefresh(activityID: id, seriesData: Data([2, 1]), name: "Loop", sport: .ride)
        ])
        #expect(preview.nameRefreshCount == 1)
        #expect(preview.balanceRefreshCount == 1)
    }

    @Test("Importing again fills only empty names and descriptions, of the same sport, in one save")
    func sr_e4700df9_ak_ryjh_refreshFillsOnlyEmptyFields() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let stored = try ActivityImport.insert(
            [parsed(), parsed(name: "My own name", dayOffset: 1), parsed(sport: .run, dayOffset: 2)], into: context
        )
        let emptyID = try #require(stored.first { $0.startDate == start }?.id)

        let known = try ActivityImport.knownActivities(in: context)
        let again = [
            parsed(name: "Morning loop", notes: "Windy"),
            parsed(name: "Strava name", notes: "Strava notes", dayOffset: 1),
            parsed(name: "A ride", sport: .ride, dayOffset: 2)
        ]
        let preview = ActivityImport.preview(again, known: known)
        // The ride at the run's start is another sport, so no duplicate of it (data review N4).
        #expect(preview.toRefresh.count == 2)
        #expect(preview.toImport.map(\.sport) == [.ride])
        let needed = try ActivityImport.neededRefreshes(preview.toRefresh, in: context)
        #expect(needed.count == 2)
        #expect(needed.first { $0.activityID == emptyID } == ActivityRefresh(
            activityID: emptyID, name: "Morning loop", notes: "Windy"
        ))

        try ActivityImport.insert([], refreshing: needed, into: context)
        let activities = try context.fetch(FetchDescriptor<ExternalActivity>())
        #expect(activities.count == 3)
        let filled = try #require(activities.first { $0.id == emptyID })
        #expect(filled.name == "Morning loop")
        #expect(filled.notes == "Windy")
        let own = try #require(activities.first { $0.startDate == start.addingTimeInterval(86_400) })
        #expect(own.name == "My own name")
        #expect(own.notes == "Strava notes")
        let run = try #require(activities.first { $0.sport == .run })
        #expect(run.name.isEmpty)

        let afterwards = ActivityImport.preview(again, known: try ActivityImport.knownActivities(in: context))
        #expect(try ActivityImport.neededRefreshes(afterwards.toRefresh, in: context).isEmpty)
    }
}
