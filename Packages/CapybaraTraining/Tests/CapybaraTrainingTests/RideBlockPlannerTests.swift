import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Planning a ride block from the library (issue #465): adding, swapping and removing library
/// rides, the week percentage, and copying a week's rides on.
@Suite("RideBlockPlanner")
@MainActor
struct RideBlockPlannerTests {

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }()

    /// Monday, 1 Dec 2025, plus `days`.
    private static func date(_ days: Int) -> Date {
        let start = calendar.date(from: DateComponents(year: 2025, month: 12, day: 1)) ?? Date()
        return calendar.date(byAdding: .day, value: days, to: start) ?? start
    }

    private static func template(_ id: String) throws -> RideTemplate {
        try #require(RideLibrary.template(id: id))
    }

    private struct Graph {
        let container: ModelContainer
        let context: ModelContext
        let block: TrainingBlock
        let weeks: [TrainingCycle]
    }

    /// A block with a profile, two weeks and a strength day on each Monday.
    private func makeGraph() throws -> Graph {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        profile.powerProfile = PowerProfile(thresholdWatts: 260)
        context.insert(profile)
        let block = TrainingBlock()
        block.startDate = Self.date(0)
        block.profile = profile
        context.insert(block)
        var weeks: [TrainingCycle] = []
        for index in 0..<2 {
            let cycle = TrainingCycle()
            cycle.name = "Week \(index + 1)"
            cycle.sortOrder = index
            cycle.isRoot = index == 0
            cycle.block = block
            context.insert(cycle)
            let strength = TrainingDay()
            strength.date = Self.date(7 * index)
            strength.cycle = cycle
            context.insert(strength)
            weeks.append(cycle)
        }
        context.saveChanges()
        return Graph(container: container, context: context, block: block, weeks: weeks)
    }

    // MARK: - Dates

    @Test("A week's dates run seven days from its first day, or from the fallback")
    func sr_7add4b0f_ak_q055_weekDates() {
        let dates = RideBlockPlanner.weekDates(
            cycleDates: [Self.date(9), Self.date(7)], fallback: Self.date(0), calendar: Self.calendar
        )
        #expect(dates.count == 7)
        #expect(dates.first == Self.date(7))
        #expect(dates.last == Self.date(13))
        let empty = RideBlockPlanner.weekDates(cycleDates: [], fallback: Self.date(3), calendar: Self.calendar)
        #expect(empty.first == Self.date(3))
    }

    @Test("Weeks between two cycles are whole and at least one")
    func sr_7add4b0f_ak_q055_weeksBetween() {
        let calendar = Self.calendar
        #expect(RideBlockPlanner.weeksBetween([Self.date(0)], [Self.date(7)], calendar: calendar) == 1)
        #expect(RideBlockPlanner.weeksBetween([Self.date(0)], [Self.date(15)], calendar: calendar) == 2)
        #expect(RideBlockPlanner.weeksBetween([Self.date(0)], [Self.date(2)], calendar: calendar) == 1)
        #expect(RideBlockPlanner.weeksBetween([], [Self.date(7)], calendar: calendar) == 1)
    }

    // MARK: - Days

    @Test("Adding a library ride puts a relative ride day after a strength day on the same date")
    func sr_7add4b0f_ak_tft6_addRide() throws {
        let graph = try makeGraph()
        let template = try Self.template("threshold-3x8")
        let ride = try #require(RideBlockPlanner.addRide(
            template, on: Self.date(0), to: graph.weeks[0], calendar: Self.calendar, context: graph.context
        ))
        #expect(ride.isCycling)
        #expect(ride.rideTemplateId == "threshold-3x8")
        #expect(ride.rideName == template.name)
        #expect(ride.rideSegments.isEmpty)
        #expect(ride.hasRidePlan)
        #expect(ride.plannedRideSeconds == template.totalSeconds)
        #expect(graph.weeks[0].sortedDays.map(\.isCycling) == [false, true])
        #expect(RideBlockPlanner.hasRide(on: Self.date(0), in: graph.block, calendar: Self.calendar))
        #expect(!RideBlockPlanner.hasRide(on: Self.date(1), in: graph.block, calendar: Self.calendar))

        // One ride per date.
        let second = RideBlockPlanner.addRide(
            template, on: Self.date(0), to: graph.weeks[0], calendar: Self.calendar, context: graph.context
        )
        #expect(second == nil)

        // An earlier date sorts first.
        let early = try #require(RideBlockPlanner.addRide(
            template, on: Self.date(-1), to: graph.weeks[0], calendar: Self.calendar, context: graph.context
        ))
        #expect(graph.weeks[0].sortedDays.first?.id == early.id)
    }

    @Test("Swapping changes the unit and drops the day's own percentage, not the week's")
    func sr_7add4b0f_ak_tft6_swapRide() throws {
        let graph = try makeGraph()
        let ride = try #require(RideBlockPlanner.addRide(
            try Self.template("threshold-3x8"), on: Self.date(2), to: graph.weeks[0],
            calendar: Self.calendar, context: graph.context
        ))
        ride.ridePlanPercent = -5
        RideBlockPlanner.setScale(3, on: graph.weeks[0], context: graph.context)
        let other = try Self.template("subthreshold-2x20")
        RideBlockPlanner.swapRide(ride, to: other, context: graph.context)
        #expect(ride.rideTemplateId == other.id)
        #expect(ride.rideName == other.name)
        #expect(ride.ridePlanPercent == nil)
        #expect(ride.effectiveRidePlanPercent == 3)
    }

    @Test("A started or ridden ride can't be swapped or removed")
    func sr_7add4b0f_ak_b55r_onlyPlannedRidesEdit() throws {
        let graph = try makeGraph()
        let template = try Self.template("threshold-3x8")
        let ride = try #require(RideBlockPlanner.addRide(
            template, on: Self.date(2), to: graph.weeks[0], calendar: Self.calendar, context: graph.context
        ))
        #expect(RideBlockPlanner.isEditable(ride))
        ride.startedAt = Self.date(2)
        #expect(!RideBlockPlanner.isEditable(ride))
        RideBlockPlanner.swapRide(ride, to: try Self.template("subthreshold-2x20"), context: graph.context)
        #expect(ride.rideTemplateId == template.id)
        RideBlockPlanner.removeRide(ride, context: graph.context)
        #expect(graph.weeks[0].days.contains { $0.id == ride.id })

        let strength = try #require(graph.weeks[0].sortedDays.first { !$0.isCycling })
        #expect(!RideBlockPlanner.isEditable(strength))
    }

    @Test("Removing deletes a planned ride")
    func sr_7add4b0f_ak_tft6_removeRide() throws {
        let graph = try makeGraph()
        let ride = try #require(RideBlockPlanner.addRide(
            try Self.template("threshold-3x8"), on: Self.date(2), to: graph.weeks[0],
            calendar: Self.calendar, context: graph.context
        ))
        RideBlockPlanner.removeRide(ride, context: graph.context)
        let rides = try graph.context.fetch(FetchDescriptor<TrainingDay>()).filter(\.isCycling)
        #expect(rides.isEmpty)
    }

    // MARK: - Week percentage

    @Test("The week percentage is clamped, 0 stores none, and adds to the day's own")
    func sr_7add4b0f_ak_kmj6_weekScale() throws {
        let graph = try makeGraph()
        let week = graph.weeks[1]
        RideBlockPlanner.setScale(2, on: week, context: graph.context)
        #expect(week.rideScalePercent == 2)
        RideBlockPlanner.setScale(40, on: week, context: graph.context)
        #expect(week.rideScalePercent == RideBlockPlanner.scaleRange.upperBound)
        RideBlockPlanner.setScale(-40, on: week, context: graph.context)
        #expect(week.rideScalePercent == RideBlockPlanner.scaleRange.lowerBound)
        RideBlockPlanner.setScale(0, on: week, context: graph.context)
        #expect(week.rideScalePercent == nil)

        let ride = try #require(RideBlockPlanner.addRide(
            try Self.template("threshold-3x8"), on: Self.date(9), to: week,
            calendar: Self.calendar, context: graph.context
        ))
        #expect(ride.effectiveRidePlanPercent == 0)
        RideBlockPlanner.setScale(-10, on: week, context: graph.context)
        ride.ridePlanPercent = -15
        #expect(ride.effectiveRidePlanPercent == RideBlockPlanner.scaleRange.lowerBound)
        ride.ridePlanPercent = 4
        #expect(ride.effectiveRidePlanPercent == -6)
    }

    @Test("The preview's watts follow the week percentage")
    func sr_7add4b0f_ak_kmj6_previewFollowsWeek() throws {
        let graph = try makeGraph()
        let ride = try #require(RideBlockPlanner.addRide(
            try Self.template("threshold-3x8"), on: Self.date(9), to: graph.weeks[1],
            calendar: Self.calendar, context: graph.context
        ))
        let profile = ride.ownerPowerProfile
        #expect(profile?.thresholdWatts == 260)
        let plain = ride.previewRideSegments(profile: profile).compactMap(\.power).map(\.upper)
        RideBlockPlanner.setScale(-10, on: graph.weeks[1], context: graph.context)
        let deload = ride.previewRideSegments(profile: profile).compactMap(\.power).map(\.upper)
        #expect(plain.count == deload.count)
        #expect(!plain.isEmpty)
        #expect(zip(plain, deload).allSatisfy { $0.0 >= $0.1 })
        #expect(deload.reduce(0, +) < plain.reduce(0, +))
    }

    // MARK: - Copy week

    @Test("Copying into the week after next moves the rides by two weeks")
    func sr_7add4b0f_ak_s1mm_copyRidesTwoWeeksOn() throws {
        let graph = try makeGraph()
        let template = try Self.template("threshold-3x8")
        RideBlockPlanner.addRide(
            template, on: Self.date(1), to: graph.weeks[0], calendar: Self.calendar, context: graph.context
        )
        let third = TrainingCycle()
        third.name = "Week 3"
        third.sortOrder = 2
        third.block = graph.block
        graph.context.insert(third)
        let strength = TrainingDay()
        strength.date = Self.date(14)
        strength.cycle = third
        graph.context.insert(strength)
        graph.context.saveChanges()

        let added = RideBlockPlanner.copyRides(
            from: graph.weeks[0], to: third, calendar: Self.calendar, context: graph.context
        )
        #expect(added == 1)
        #expect(third.sortedDays.filter(\.isCycling).map(\.date) == [Self.date(15)])
    }

    @Test("Copying a week adds its rides a week on, keeps the weekday and skips taken dates")
    func sr_7add4b0f_ak_s1mm_copyRides() throws {
        let graph = try makeGraph()
        let template = try Self.template("threshold-3x8")
        let other = try Self.template("subthreshold-2x20")
        for (day, unit) in [(1, template), (3, other)] {
            let ride = try #require(RideBlockPlanner.addRide(
                unit, on: Self.date(day), to: graph.weeks[0], calendar: Self.calendar, context: graph.context
            ))
            ride.note = "Day \(day)"
        }
        let monday = try #require(graph.weeks[0].sortedDays.first { $0.rideTemplateId == template.id })
        monday.ridePlanPercent = -5
        // Week 2 already has a ride on its Thursday.
        RideBlockPlanner.addRide(
            other, on: Self.date(10), to: graph.weeks[1], calendar: Self.calendar, context: graph.context
        )

        let added = RideBlockPlanner.copyRides(
            from: graph.weeks[0], to: graph.weeks[1], calendar: Self.calendar, context: graph.context
        )
        #expect(added == 1)
        let rides = graph.weeks[1].sortedDays.filter(\.isCycling)
        #expect(rides.map(\.date) == [Self.date(8), Self.date(10)])
        let copied = try #require(rides.first)
        #expect(copied.rideTemplateId == template.id)
        #expect(copied.ridePlanPercent == -5)
        #expect(copied.rideSegments.isEmpty)
        #expect(copied.note == "Day 1")
        #expect(graph.weeks[1].sortedDays.map(\.sortOrder) == Array(0..<graph.weeks[1].days.count))

        // Again: nothing left to add.
        let again = RideBlockPlanner.copyRides(
            from: graph.weeks[0], to: graph.weeks[1], calendar: Self.calendar, context: graph.context
        )
        #expect(again == 0)
    }

    @Test("A ride the next week already plans on another date isn't copied again")
    func sr_7add4b0f_ak_s1mm_copyRidesSkipsPlanned() throws {
        let graph = try makeGraph()
        let template = try Self.template("threshold-3x8")
        for day in [0, 1] {
            RideBlockPlanner.addRide(
                template, on: Self.date(day), to: graph.weeks[0], calendar: Self.calendar, context: graph.context
            )
        }
        // "New iteration" put one copy on Saturday already.
        RideBlockPlanner.addRide(
            template, on: Self.date(12), to: graph.weeks[1], calendar: Self.calendar, context: graph.context
        )
        let added = RideBlockPlanner.copyRides(
            from: graph.weeks[0], to: graph.weeks[1], calendar: Self.calendar, context: graph.context
        )
        #expect(added == 1)
        #expect(graph.weeks[1].sortedDays.filter(\.isCycling).count == 2)
    }

    @Test("A copied library day takes the unit, not the watts a ride of it was resolved to")
    func sr_7add4b0f_ak_s1mm_copyRidePlanOfTemplateDay() {
        let source = TrainingDay()
        source.sessionType = .cycling
        source.rideTemplateId = "threshold-3x8"
        source.rideName = "Threshold 3 × 8"
        source.ridePlanPercent = 2
        source.rideSegments = [RideSegment(name: "Threshold 1", seconds: 480, mode: .erg, power: .init(250, 270))]
        let copy = TrainingDay()
        copy.copyRidePlan(from: source)
        #expect(copy.isCycling)
        #expect(copy.rideTemplateId == "threshold-3x8")
        #expect(copy.ridePlanPercent == 2)
        #expect(copy.rideSegments.isEmpty)

        let absolute = TrainingDay()
        absolute.sessionType = .cycling
        absolute.rideSegments = source.rideSegments
        let absoluteCopy = TrainingDay()
        absoluteCopy.copyRidePlan(from: absolute)
        #expect(absoluteCopy.rideSegments == source.rideSegments)
    }
}
