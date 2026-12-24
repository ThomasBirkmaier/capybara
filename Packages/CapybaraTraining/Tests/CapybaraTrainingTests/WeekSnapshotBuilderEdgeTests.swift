import Foundation
import Testing
import CapybaraDesignTokens
@testable import CapybaraTraining

/// Code review E3: three slips in the widget's week that its tests let pass.
@Suite("WeekSnapshotBuilder edges")
struct WeekSnapshotBuilderEdgeTests {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    /// Monday, 14 Dec 2026, 00:00 UTC, plus `days`.
    private func date(_ days: Int) -> Date {
        let monday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 14)) ?? Date()
        return calendar.date(byAdding: .day, value: days, to: monday) ?? monday
    }

    private func candidate(_ days: Int, _ status: TrainingDayStatus = .planned) -> WeekSnapshotBuilder.Candidate {
        WeekSnapshotBuilder.Candidate(date: date(days), status: status, isCycling: false)
    }

    /// Seen on Wednesday, 16 Dec 2026, 10:00 UTC.
    private func days(of candidates: [WeekSnapshotBuilder.Candidate]) -> [Date] {
        let now = date(2).addingTimeInterval(10 * 3_600)
        return WeekSnapshotBuilder.snapshot(
            days: candidates, themeRawValue: nil, strengthTitle: "Strength", rideTitle: "Ride",
            now: now, calendar: calendar
        ).sessions.map(\.day)
    }

    @Test("Every session of next week is in, not only the first")
    func sr_1e8eb9_ak_w0q0_wholeNextWeek() {
        #expect(days(of: [candidate(0, .completed), candidate(9), candidate(12)]) == [date(0), date(9), date(12)])
    }

    @Test("A missed session earlier this week isn't one still ahead")
    func sr_1e8eb9_ak_frgk_missedIsNotAhead() {
        #expect(days(of: [candidate(0), candidate(20)]) == [date(0), date(20)])
    }

    @Test("The later next session is a planned one, never a skipped one")
    func sr_1e8eb9_ak_frgk_laterNextIsPlanned() {
        let picked = days(of: [candidate(1, .completed), candidate(16, .skipped), candidate(18)])
        #expect(picked == [date(1), date(18)])
    }
}
