import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #592: imported rides join the Ride tab's lists; old FIT copies are pruned.
@MainActor
@Suite("RideEntry")
struct RideEntryTests {
    private let start = Date(timeIntervalSince1970: 1_748_757_600)   // 2025-06-01 06:00 UTC

    @Test("Trained and imported rides mix by date; other sports and other athletes stay out")
    func sr_7a32a85f_ak_g549_ridesMix() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let own = AthleteProfile()
        context.insert(own)
        let other = AthleteProfile()
        other.isCoachedAthlete = true
        context.insert(other)
        func ride(_ profile: AthleteProfile, at offset: TimeInterval) -> TrainingDay {
            let block = TrainingBlock()
            context.insert(block)
            block.profile = profile
            let cycle = TrainingCycle()
            context.insert(cycle)
            cycle.block = block
            let day = TrainingDay()
            context.insert(day)
            day.cycle = cycle
            day.sessionType = .cycling
            day.status = .completed
            day.startedAt = start.addingTimeInterval(offset)
            return day
        }
        let trained = ride(own, at: 86_400)
        _ = ride(other, at: 86_400 * 2)
        let outdoor = ExternalActivity()
        outdoor.sport = .ride
        outdoor.startDate = start
        context.insert(outdoor)
        let run = ExternalActivity()
        run.sport = .run
        run.startDate = start.addingTimeInterval(3_600)
        context.insert(run)
        let july = ExternalActivity()
        july.sport = .indoorRide
        july.startDate = start.addingTimeInterval(86_400 * 31)
        context.insert(july)

        let days = try context.fetch(FetchDescriptor<TrainingDay>())
        let activities = try context.fetch(FetchDescriptor<ExternalActivity>())
        let rides = RideEntry.rides(days: days, activities: activities, profileID: own.id)
        #expect(rides.map(\.id) == [july.id, trained.id, outdoor.id])

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let months = RideEntry.byMonth(rides, calendar: calendar)
        #expect(months.map(\.entries.count) == [1, 2])
    }

    @Test("FIT copies older than four weeks go, everything else stays")
    func sr_7a32a85f_ak_cq61_fitCopiesPruned() {
        let now = start
        let files: [(name: String, modified: Date)] = [
            ("old.fit", now.addingTimeInterval(-29 * 86_400)),
            ("recent.fit", now.addingTimeInterval(-27 * 86_400)),
            ("OLD2.FIT", now.addingTimeInterval(-60 * 86_400)),
            ("notes.txt", now.addingTimeInterval(-90 * 86_400))
        ]
        #expect(FitCopyPolicy.filesToDelete(files, now: now) == ["OLD2.FIT", "old.fit"])
    }

    @Test("The search finds a ride by its name or an imported ride by its description, ignoring case and accents")
    func sr_7a32a85f_ak_dgzb_searchMatches() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let day = TrainingDay()
        context.insert(day)
        day.rideName = "Sweet Spot 3×12"
        let imported = ExternalActivity()
        context.insert(imported)
        imported.name = "Runde um den Ammersee"
        imported.notes = "Gegenwind am Südufer"
        let trained = RideEntry.trained(day)
        let outdoor = RideEntry.imported(imported)

        #expect(trained.matches("sweet spot"))
        #expect(!trained.matches("ammersee"))
        #expect(outdoor.matches("ammersee"))
        #expect(outdoor.matches("sudufer"))
        #expect(outdoor.matches("  "))
        #expect(!outdoor.matches("Tempo"))
    }
}
