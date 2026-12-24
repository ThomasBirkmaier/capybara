import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

@Suite("TrainingCycle.daysByDate")
@MainActor
struct CycleDaysByDateTests {

    @Test("A week whose sessions were moved lists them by date, not by their planned order")
    func sr_0922a0990527_ak_gw4v_weekListsSessionsByDate() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let cycle = TrainingCycle()
        context.insert(cycle)
        let start = Date(timeIntervalSince1970: 1_798_412_400) // Monday, 28 December 2026
        // Planned order Wed, Mon, Tue, Sun: the Monday ride was moved forward in the calendar.
        let offsets = [2, 0, 1, 6]
        var days: [TrainingDay] = []
        for (order, offset) in offsets.enumerated() {
            let day = TrainingDay()
            day.sortOrder = order
            day.date = start.addingTimeInterval(Double(offset) * 86_400)
            day.cycle = cycle
            cycle.days.append(day)
            context.insert(day)
            days.append(day)
        }
        #expect(cycle.sortedDays.map(\.id) == days.map(\.id))
        #expect(cycle.daysByDate.map(\.id) == [days[1], days[2], days[0], days[3]].map(\.id))
    }

    @Test("Two sessions on the same date keep their planned order")
    func sr_0922a0990527_ak_gw4v_sameDateKeepsPlannedOrder() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let cycle = TrainingCycle()
        context.insert(cycle)
        let date = Date(timeIntervalSince1970: 1_798_412_400)
        let second = TrainingDay()
        second.sortOrder = 1
        second.date = date
        let first = TrainingDay()
        first.sortOrder = 0
        first.date = date
        for day in [second, first] {
            day.cycle = cycle
            cycle.days.append(day)
            context.insert(day)
        }
        #expect(cycle.daysByDate.map(\.id) == [first.id, second.id])
    }
}
