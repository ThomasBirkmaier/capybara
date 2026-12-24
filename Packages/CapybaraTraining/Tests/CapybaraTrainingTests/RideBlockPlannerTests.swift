import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Planning a ride block from the library (issue #465): adding, swapping and removing library
/// rides, each ride's own percentage (issue #1062), and copying a week's rides on.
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

    // MARK: - Days

    @Test("Ride from the library is offered only before the block runs")
    func sr_7add4b0f_ak_q09g_addRideOnlyBeforeStart() throws {
        let graph = try makeGraph()
        let calendar = Self.calendar
        let block = graph.block
        // Scheduled, waiting for its first day.
        #expect(RideBlockPlanner.offersAddRide(in: block, today: Self.date(-3), calendar: calendar))
        // Running.
        #expect(!RideBlockPlanner.offersAddRide(in: block, today: Self.date(3), calendar: calendar))
        // A draft, whatever its dates.
        block.isPlanningFinished = false
        #expect(RideBlockPlanner.offersAddRide(in: block, today: Self.date(10), calendar: calendar))
        // Closed.
        block.isPlanningFinished = true
        block.isClosed = true
        #expect(!RideBlockPlanner.offersAddRide(in: block, today: Self.date(-3), calendar: calendar))
    }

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

    @Test("Swapping changes the unit and keeps the day's own percentage")
    func sr_7add4b0f_ak_tft6_swapRide() throws {
        let graph = try makeGraph()
        let ride = try #require(RideBlockPlanner.addRide(
            try Self.template("threshold-3x8"), on: Self.date(2), to: graph.weeks[0],
            calendar: Self.calendar, context: graph.context
        ))
        RideBlockPlanner.setRidePercent(-5, on: ride, context: graph.context)
        let other = try Self.template("subthreshold-2x20")
        RideBlockPlanner.swapRide(ride, to: other, context: graph.context)
        #expect(ride.rideTemplateId == other.id)
        #expect(ride.rideName == other.name)
        #expect(ride.ridePlanPercent == -5)
        #expect(ride.effectiveRidePlanPercent == -5)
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

    @Test("Removing a ride hands back its calendar entry (review 57)")
    func sr_db136c7f_ak_khdj_removeRideReturnsCalendarEntry() throws {
        let graph = try makeGraph()
        let ride = try #require(RideBlockPlanner.addRide(
            try Self.template("threshold-3x8"), on: Self.date(2), to: graph.weeks[0],
            calendar: Self.calendar, context: graph.context
        ))
        ride.calendarEventIdentifier = "event-ride"
        #expect(RideBlockPlanner.removeRide(ride, context: graph.context) == ["event-ride"])
    }

    // MARK: - A ride's own percentage

    @Test("A ride's own percentage is clamped, 0 stores none, and a week adds nothing")
    func sr_7add4b0f_ak_kmj6_ridePercent() throws {
        let graph = try makeGraph()
        let ride = try #require(RideBlockPlanner.addRide(
            try Self.template("threshold-3x8"), on: Self.date(9), to: graph.weeks[1],
            calendar: Self.calendar, context: graph.context
        ))
        RideBlockPlanner.setRidePercent(2, on: ride, context: graph.context)
        #expect(ride.ridePlanPercent == 2)
        RideBlockPlanner.setRidePercent(40, on: ride, context: graph.context)
        #expect(ride.ridePlanPercent == RideBlockPlanner.scaleRange.upperBound)
        RideBlockPlanner.setRidePercent(-40, on: ride, context: graph.context)
        #expect(ride.ridePlanPercent == RideBlockPlanner.scaleRange.lowerBound)
        RideBlockPlanner.setRidePercent(0, on: ride, context: graph.context)
        #expect(ride.ridePlanPercent == nil)
        #expect(ride.effectiveRidePlanPercent == 0)
        #expect(graph.weeks[1].rideScalePercent == nil)
    }

    @Test("A started ride and a ride in watts keep their percentage")
    func sr_7add4b0f_ak_kmj6_onlyPlannedLibraryRides() throws {
        let graph = try makeGraph()
        let ride = try #require(RideBlockPlanner.addRide(
            try Self.template("threshold-3x8"), on: Self.date(9), to: graph.weeks[1],
            calendar: Self.calendar, context: graph.context
        ))
        RideBlockPlanner.setRidePercent(3, on: ride, context: graph.context)
        ride.startedAt = Self.date(9)
        RideBlockPlanner.setRidePercent(-5, on: ride, context: graph.context)
        #expect(ride.ridePlanPercent == 3)

        let watts = TrainingDay()
        watts.sessionType = .cycling
        watts.rideName = "Tempo"
        watts.date = Self.date(10)
        watts.cycle = graph.weeks[1]
        graph.context.insert(watts)
        RideBlockPlanner.setRidePercent(5, on: watts, context: graph.context)
        #expect(watts.ridePlanPercent == nil)
    }

    @Test("The ride's watts follow its own percentage")
    func sr_7add4b0f_ak_kmj6_previewFollowsRide() throws {
        let graph = try makeGraph()
        let ride = try #require(RideBlockPlanner.addRide(
            try Self.template("threshold-3x8"), on: Self.date(9), to: graph.weeks[1],
            calendar: Self.calendar, context: graph.context
        ))
        let profile = ride.ownerPowerProfile
        #expect(profile?.thresholdWatts == 260)
        let plain = ride.previewRideSegments(profile: profile).compactMap(\.power).map(\.upper)
        let plainPeak = try #require(RideTargetCheck.peakWatts(ride.previewRideSegments(profile: profile)))
        RideBlockPlanner.setRidePercent(-10, on: ride, context: graph.context)
        let deload = ride.previewRideSegments(profile: profile).compactMap(\.power).map(\.upper)
        #expect(plain.count == deload.count)
        #expect(!plain.isEmpty)
        #expect(zip(plain, deload).allSatisfy { $0.0 >= $0.1 })
        #expect(deload.reduce(0, +) < plain.reduce(0, +))
        let peak = try #require(RideTargetCheck.peakWatts(ride.previewRideSegments(profile: profile)))
        #expect(peak < plainPeak)
    }

    // MARK: - Copy a ride plan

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
