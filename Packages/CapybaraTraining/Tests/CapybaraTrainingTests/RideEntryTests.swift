import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #592: imported rides join the Ride tab's lists; old FIT copies are pruned. Issue #1022:
/// "All" in "All rides" adds the imported activities of other sports.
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

    // MARK: - Other sports under "All" (issue #1022)

    /// A ridden ride of `profile`'s block, `offset` seconds after `start`.
    private func ridden(
        _ profile: AthleteProfile, at offset: TimeInterval, status: TrainingDayStatus = .completed,
        in context: ModelContext
    ) -> TrainingDay {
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
        day.status = status
        day.startedAt = start.addingTimeInterval(offset)
        return day
    }

    private func imported(
        _ sport: ActivitySport, at offset: TimeInterval, in context: ModelContext
    ) -> ExternalActivity {
        let activity = ExternalActivity()
        activity.sport = sport
        activity.startDate = start.addingTimeInterval(offset)
        context.insert(activity)
        return activity
    }

    @Test("Under All, a run and a walk join the rides by date and month; planned and coached rides stay out")
    func sr_71ac53db_ak_b376_allAddsOtherSports() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let own = AthleteProfile()
        context.insert(own)
        let coached = AthleteProfile()
        coached.isCoachedAthlete = true
        context.insert(coached)
        let trained = ridden(own, at: 86_400, in: context)
        _ = ridden(own, at: 86_400 * 3, status: .planned, in: context)
        _ = ridden(coached, at: 86_400 * 2, in: context)
        let outdoor = imported(.ride, at: 0, in: context)
        let run = imported(.run, at: 3_600, in: context)
        let walk = imported(.walk, at: 86_400 * 31, in: context)

        let days = try context.fetch(FetchDescriptor<TrainingDay>())
        let activities = try context.fetch(FetchDescriptor<ExternalActivity>())
        let entries = RideEntry.entries(days: days, activities: activities, profileID: own.id, scope: .all)
        #expect(entries.map(\.id) == [walk.id, trained.id, run.id, outdoor.id])

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let months = RideEntry.byMonth(entries, calendar: calendar)
        #expect(months.map { $0.entries.map(\.id) } == [[walk.id], [trained.id, run.id, outdoor.id]])
    }

    @Test("Under Rides, only the ridden and imported rides are listed")
    func sr_71ac53db_ak_r59q_ridesLeaveOtherSportsOut() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let own = AthleteProfile()
        context.insert(own)
        let trained = ridden(own, at: 86_400, in: context)
        let outdoor = imported(.ride, at: 0, in: context)
        _ = imported(.run, at: 86_400 * 2, in: context)

        let days = try context.fetch(FetchDescriptor<TrainingDay>())
        let activities = try context.fetch(FetchDescriptor<ExternalActivity>())
        let entries = RideEntry.entries(days: days, activities: activities, profileID: own.id, scope: .rides)
        #expect(entries.map(\.id) == [trained.id, outdoor.id])
        #expect(RideEntry.rides(days: days, activities: activities, profileID: own.id).map(\.id) == entries.map(\.id))
    }

    @Test("The filter shows only while an imported activity isn't a ride")
    func sr_71ac53db_ak_szv8_filterOnlyWithOtherSports() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        #expect(!RideEntry.hasOtherSports([]))
        let outdoor = imported(.ride, at: 0, in: context)
        let indoor = imported(.indoorRide, at: 3_600, in: context)
        #expect(!RideEntry.hasOtherSports([outdoor, indoor]))
        let hike = imported(.hike, at: 7_200, in: context)
        #expect(RideEntry.hasOtherSports([outdoor, indoor, hike]))
    }

    @Test("A ride ridden in the app is an indoor ride; an imported activity keeps its sport")
    func sr_71ac53db_ak_bqz4_entrySport() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let day = TrainingDay()
        context.insert(day)
        day.sessionType = .cycling
        #expect(RideEntry.trained(day).sport == .indoorRide)
        #expect(RideEntry.imported(imported(.ride, at: 0, in: context)).sport == .ride)
        #expect(RideEntry.imported(imported(.run, at: 0, in: context)).sport == .run)
    }

    @Test("Under All, a run is found by its name or description, ignoring case and accents")
    func sr_71ac53db_ak_ghy5_searchFindsOtherSports() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let own = AthleteProfile()
        context.insert(own)
        let run = imported(.run, at: 0, in: context)
        run.name = "Lauf an der Isar"
        run.notes = "Mit Anna über die Brücke"
        _ = imported(.ride, at: 3_600, in: context)

        let activities = try context.fetch(FetchDescriptor<ExternalActivity>())
        let entries = RideEntry.entries(days: [], activities: activities, profileID: own.id, scope: .all)
        #expect(entries.filter { $0.matches("isar") }.map(\.id) == [run.id])
        #expect(entries.filter { $0.matches("brucke") }.map(\.id) == [run.id])
        #expect(entries.filter { $0.matches("Tempo") }.isEmpty)
    }
}
