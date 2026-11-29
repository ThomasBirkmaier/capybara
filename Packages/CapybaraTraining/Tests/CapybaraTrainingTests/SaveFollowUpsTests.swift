import Foundation
import Testing
@testable import CapybaraTraining

struct SaveFollowUpsTests {
    @Test func sr_33cd5582_ak_bp0y_anOpenSlotHoldsTheFollowUps() {
        #expect(!OpenSessionSlots.isAnyOpen(workoutRaw: "", rideRaw: ""))
        #expect(OpenSessionSlots.isAnyOpen(workoutRaw: "{}", rideRaw: ""))
        #expect(OpenSessionSlots.isAnyOpen(workoutRaw: "", rideRaw: "{}"))
    }

    @Test func sr_33cd5582_ak_bp0y_theSlotsAreReadFromDefaults() throws {
        let suite = "SaveFollowUpsTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(!OpenSessionSlots.isAnyOpen(in: defaults))
        defaults.set("x", forKey: ActiveRideState.storageKey)
        #expect(OpenSessionSlots.isAnyOpen(in: defaults))
        defaults.set("", forKey: ActiveRideState.storageKey)
        defaults.set("x", forKey: ActiveWorkoutState.storageKey)
        #expect(OpenSessionSlots.isAnyOpen(in: defaults))
    }

    @Test func sr_33cd5582_ak_bp0y_recentReachesTwoWeeksBackFromMidnight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 17)))
        let expected = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 11)))
        #expect(CalendarSyncScope.recent.cutoff(now: now, calendar: calendar) == expected)
        #expect(CalendarSyncScope.all.cutoff(now: now, calendar: calendar) == nil)
    }

    @Test func sr_33cd5582_ak_bp0y_aWaitingFullSyncIsNeverNarrowed() {
        #expect(CalendarSyncScope.recent.merged(with: nil) == .recent)
        #expect(CalendarSyncScope.recent.merged(with: .recent) == .recent)
        #expect(CalendarSyncScope.recent.merged(with: .all) == .all)
        #expect(CalendarSyncScope.all.merged(with: .recent) == .all)
    }
}
