import Testing
import Foundation
@testable import CapybaraTraining

/// `TodaySessionLaunch` (issue #1093): where "Start today's session" lands — the session under
/// way, else today's first planned session (a ride ready to start), else the Today tab.
@Suite("TodaySessionLaunch")
struct TodaySessionLaunchTests {

    /// A fixed UTC Gregorian calendar so day math never depends on the test machine.
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    /// Wednesday, 25 Nov 2026, 10:00 UTC.
    private var today: Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 10)) ?? Date()
    }

    private func day(
        _ offset: Int, hour: Int = 9, status: TrainingDayStatus = .planned, cycling: Bool = false,
        begun: Bool = false, startMinute: Int? = nil
    ) -> TodaySessionLaunch.Candidate {
        let start = calendar.startOfDay(for: today)
        let date = calendar.date(byAdding: DateComponents(day: offset, hour: hour), to: start) ?? start
        return TodaySessionLaunch.Candidate(
            id: UUID(), date: date, status: status, isCycling: cycling, hasBegun: begun,
            startMinute: startMinute
        )
    }

    private func target(
        _ days: [TodaySessionLaunch.Candidate], underWay: [UUID?] = [nil, nil], live: Set<UUID>? = nil
    ) -> TodaySessionLaunch.Target {
        TodaySessionLaunch.target(
            underWay: underWay, liveDayIDs: live ?? Set(days.map(\.id)), runningBlockDays: days,
            today: today, calendar: calendar
        )
    }

    @Test("A session under way opens before today's planned one, whatever its day")
    func sr_913e54_ak_jc00_sessionUnderWayFirst() {
        let paused = day(-1, begun: true)
        let ride = day(0, hour: 18, cycling: true)
        #expect(target([paused, ride], underWay: [paused.id, nil]) == .session(dayID: paused.id, readyToRide: false))
        // The ride slot counts the same way.
        let riding = day(0, hour: 7, cycling: true, begun: true)
        #expect(target([riding, ride], underWay: [nil, riding.id]) == .session(dayID: riding.id, readyToRide: false))
    }

    @Test("With strength done today, the ride planned for today opens ready to start")
    func sr_913e54_ak_fwb6_rideOpensReadyToStart() {
        let strength = day(0, hour: 7, status: .completed)
        let ride = day(0, hour: 18, cycling: true)
        #expect(target([strength, ride]) == .session(dayID: ride.id, readyToRide: true))
        // A ride that has begun opens as it is, not ready to start again.
        let begunRide = day(0, hour: 18, cycling: true, begun: true)
        #expect(target([strength, begunRide]) == .session(dayID: begunRide.id, readyToRide: false))
    }

    @Test("With two sessions planned for today, the one starting first opens; without times, Today's first")
    func sr_913e54_ak_thmf_firstOfToday() {
        // Strength first on Today, but the ride's planned start is earlier.
        let strength = day(0, hour: 6, startMinute: 18 * 60)
        let ride = day(0, hour: 8, cycling: true, startMinute: 7 * 60)
        #expect(target([strength, ride, day(1)]) == .session(dayID: ride.id, readyToRide: true))
        // A session with a start time goes before one without.
        let untimed = day(0, hour: 6)
        let timed = day(0, hour: 8, cycling: true, startMinute: 20 * 60)
        #expect(target([untimed, timed]) == .session(dayID: timed.id, readyToRide: true))
        // Without start times, the one Today lists first.
        let laterRide = day(0, hour: 18, cycling: true)
        let earlyStrength = day(0, hour: 7)
        #expect(target([laterRide, earlyStrength, day(1)]) == .session(dayID: earlyStrength.id, readyToRide: false))
    }

    @Test("A missed session alone opens the Today tab, not the missed day")
    func sr_913e54_ak_wnn8_missedOpensToday() {
        #expect(target([day(-1), day(0, status: .skipped), day(2)]) == .today)
        // Without a running block, too.
        #expect(target([]) == .today)
    }

    @Test("A slot pointing at a deleted day doesn't count")
    func sr_913e54_ak_tn2d_deletedDayDoesNotCount() {
        let deleted = UUID()
        #expect(target([day(-1)], underWay: [deleted, nil]) == .today)
        let strength = day(0)
        #expect(target([strength], underWay: [deleted, nil]) == .session(dayID: strength.id, readyToRide: false))
    }
}
