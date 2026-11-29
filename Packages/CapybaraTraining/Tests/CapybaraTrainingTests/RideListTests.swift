import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #483: the list of all rides on the Ride tab — ridden rides only, grouped by month,
/// newest first.
@Suite("RideList")
@MainActor
struct RideListTests {

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }()

    private static func date(_ month: Int, _ day: Int) -> Date {
        utc.date(from: DateComponents(year: 2026, month: month, day: day, hour: 9)) ?? Date()
    }

    private static func ride(
        _ date: Date, status: TrainingDayStatus = .completed, context: ModelContext
    ) -> TrainingDay {
        let day = TrainingDay()
        day.sessionType = .cycling
        day.date = date
        day.status = status
        context.insert(day)
        return day
    }

    @Test("Ridden rides by month, newest first; planned rides and strength days stay out")
    func sr_7a32a85f_ak_g549_byMonth() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let octoberEarly = Self.ride(Self.date(10, 3), context: context)
        let novemberEarly = Self.ride(Self.date(11, 2), context: context)
        let novemberLate = Self.ride(Self.date(11, 22), context: context)
        let planned = Self.ride(Self.date(11, 25), status: .planned, context: context)
        let strength = TrainingDay()
        strength.date = Self.date(11, 20)
        strength.status = .completed
        context.insert(strength)

        let months = RideHistory.byMonth(
            [octoberEarly, planned, novemberEarly, novemberLate, strength], calendar: Self.utc
        )
        let starts = months.map { $0.start }
        let november = try #require(Self.utc.date(from: DateComponents(year: 2026, month: 11)))
        let october = try #require(Self.utc.date(from: DateComponents(year: 2026, month: 10)))
        #expect(starts == [november, october])
        let novemberIDs = months.first.map { $0.days.map { $0.id } }
        let octoberIDs = months.last.map { $0.days.map { $0.id } }
        #expect(novemberIDs == [novemberLate.id, novemberEarly.id])
        #expect(octoberIDs == [octoberEarly.id])
    }
}
