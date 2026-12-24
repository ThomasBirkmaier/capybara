import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Code review, area "import": the revision's rules judge what the revision changes, not the
/// whole block afterwards (findings 2 and 4), and a nameless library ride counts as there
/// (finding 7). Same fixture as `InterchangeBlockRevisionTests`.
extension InterchangeBlockRevisionTests {

    @Test("A week the app left out of order can still be revised; widening the overlap is refused")
    func sr_41b96989_ak_jk9f_weekOutOfOrderBeforeTheRevision() throws {
        let graph = try makeGraph()
        // Friday's ride was missed and done with "Move to today" on Monday of W2.
        let monday = Self.date(7, hour: 12)
        TodayOverview.moveToToday(graph.ride, today: monday, calendar: Self.calendar)
        graph.ride.status = .completed
        graph.context.saveChanges()
        #expect(Self.calendar.isDate(graph.ride.date, inSameDayAs: monday))

        let note = graph.revision([change(graph.nextWednesday, note: "Easy, knee")])
        #expect(errorCodes(try graph.validate(note, now: monday)).isEmpty)
        let removeWednesday = graph.revision([change(graph.nextWednesday, remove: true)])
        #expect(!errorCodes(try graph.validate(removeWednesday, now: monday)).contains(.datesNotAscending))

        // A new day at the end of W1 pushes it further into W2: that one the revision causes.
        let later = graph.revision([
            InterchangeBlockRevision.Day(
                week: graph.week1.id.uuidString, date: Self.date(8), exercises: [slot(graph.squat, sets(5, 7))]
            )
        ])
        #expect(errorCodes(try graph.validate(later, now: monday)).contains(.datesNotAscending))
    }

    @Test("A block closed early doesn't lock the revisions of the next one on its weeks")
    func sr_41b96989_ak_n61x_closedBlockKeepsOnlyItsTrainedDays() throws {
        let graph = try makeGraph()
        // Closed after its first week; its W2 days stay open on 30 Nov and 2 Dec.
        graph.block.isClosed = true
        let rehab = TrainingBlock()
        rehab.name = "Rehab"
        rehab.startDate = Self.date(1)
        rehab.profile = graph.profile
        rehab.plannedOneRepMaxes = [graph.squat.id: 120]
        graph.context.insert(rehab)
        let week = TrainingCycle()
        week.name = "R1"
        week.isRoot = true
        week.block = rehab
        graph.context.insert(week)
        let tuesday = day(1, sortOrder: 0, cycle: week, slots: [graph.squat], context: graph.context)
        tuesday.status = .completed
        let thursday = day(3, sortOrder: 1, cycle: week, slots: [graph.squat], context: graph.context)
        let saturday = day(5, sortOrder: 2, cycle: week, slots: [graph.squat], context: graph.context)
        graph.context.saveChanges()

        func revision(_ days: [InterchangeBlockRevision.Day]) -> InterchangeBlockRevision {
            var plan = graph.revision(days)
            plan.blockId = rehab.id
            return plan
        }
        let now = Self.date(2)
        // In place: a note on a day inside the closed block's planned weeks.
        let note = revision([change(thursday, note: "Light")])
        #expect(errorCodes(try graph.validate(note, now: now)).isEmpty)
        // Moved onto a day of the closed block's planned weeks that it never trained.
        let moved = revision([change(saturday, to: 6)])
        #expect(!errorCodes(try graph.validate(moved, now: now)).contains(.revisionOverlapsBlock))

        // A day of the closed block with a logged set counts as trained, even still planned.
        let set = LoggedSet()
        set.weight = 60
        set.reps = 5
        set.completedAt = Self.date(2, hour: 18)
        graph.context.insert(set)
        graph.wednesday.exercises.first?.loggedSets.append(set)
        graph.context.saveChanges()
        let ontoLogged = revision([change(saturday, to: 2)])
        #expect(errorCodes(try graph.validate(ontoLogged, now: now)).contains(.revisionOverlapsBlock))
    }

    @Test("A library ride without its own name can't be added twice")
    func sr_41b96989_ak_mbh2_namelessLibraryRideOnlyOnce() throws {
        let graph = try makeGraph()
        let plan = graph.revision([
            InterchangeBlockRevision.Day(
                week: graph.week2.id.uuidString, date: Self.date(11), sessionType: "cycling",
                cycling: InterchangeCyclingSession(name: "", segments: [], templateId: "threshold-3x8")
            )
        ])
        let first = try validated(try graph.validate(plan))
        _ = try graph.apply(first)

        #expect(errorCodes(try graph.validate(plan)) == [.revisionNewDayExists])
    }
}
