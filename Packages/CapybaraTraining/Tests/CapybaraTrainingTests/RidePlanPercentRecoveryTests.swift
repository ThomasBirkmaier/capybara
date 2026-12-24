import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #1111: working out the percentage a ridden ride lost to the first `RideWeekScaleFold`.
@Suite("RidePlanPercentRecovery")
@MainActor
struct RidePlanPercentRecoveryTests {

    private static let profile = PowerProfile(sprintWatts: 900, anaerobicWatts: 460, mapWatts: 310, thresholdWatts: 243)

    private func makeWeek(_ context: ModelContext) -> TrainingCycle {
        let athlete = AthleteProfile()
        athlete.name = "Alex"
        context.insert(athlete)
        let block = TrainingBlock()
        block.profile = athlete
        context.insert(block)
        let week = TrainingCycle()
        week.block = block
        context.insert(week)
        return week
    }

    /// A library ride of Alex, started at `percent` as the app does it and ridden to the end.
    private func riddenRide(
        _ context: ModelContext, in week: TrainingCycle, template: String = "threshold-3x8", percent: Int,
        form: Int = 0, days: Int = 7, profile: PowerProfile = Self.profile
    ) -> TrainingDay {
        let day = TrainingDay()
        day.sessionType = .cycling
        day.rideTemplateId = template
        day.date = Date(timeIntervalSince1970: 1_766_000_000 + Double(days) * 86_400)
        day.ridePlanPercent = percent
        day.cycle = week
        context.insert(day)
        RideDayActions.setForm(DailyScaling(overallPercent: form), on: day, context: context)
        RideDayActions.stampStart(day, at: day.date, profile: profile, context: context)
        day.status = .completed
        context.saveChanges()
        return day
    }

    private func percentagesThatFit(_ day: TrainingDay) throws -> [Int] {
        let template = try #require(day.rideTemplate)
        let scaling = try #require(day.rideScaling)
        return InterchangeRidePlan.scalePercentRange.filter {
            template.resolve(profile: scaling.profile, scaling: scaling.scaling, planPercent: $0).segments
                .map(\.power) == day.rideSegments.map(\.power)
        }
    }

    @Test("A lost percentage comes back from the watts, also with a day's form", arguments: [0, -5, 5])
    func sr_c50e0de1_ak_g24w_recoversFromWatts(form: Int) throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let week = makeWeek(context)
        _ = riddenRide(context, in: week, percent: 0, days: 0)
        let day = riddenRide(context, in: week, percent: 4, form: form)
        let before = day.rideSegments
        day.ridePlanPercent = nil
        context.saveChanges()
        #expect(try !percentagesThatFit(day).contains(0))

        #expect(RidePlanPercentRecovery.run(context: context))
        let recovered = try #require(day.ridePlanPercent)
        #expect(try percentagesThatFit(day).contains(recovered))
        #expect(abs(recovered - 4) <= 1)
        #expect(day.rideSegments == before)

        #expect(RidePlanPercentRecovery.run(context: context))
        #expect(day.ridePlanPercent == recovered)
    }

    @Test("A ride whose percentage explains its watts stays", arguments: [-10, 0, 3, 10])
    func sr_c50e0de1_ak_vq3z_fittingPercentageStays(percent: Int) throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let week = makeWeek(context)
        let day = riddenRide(context, in: week, percent: percent)
        #expect(RidePlanPercentRecovery.run(context: context))
        #expect(day.ridePlanPercent == percent)
    }

    @Test("Watts no percentage explains, or a missing profile, change nothing")
    func sr_c50e0de1_ak_qqzb_unexplainedStays() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let week = makeWeek(context)
        _ = riddenRide(context, in: week, percent: 0, days: 0)
        let odd = riddenRide(context, in: week, percent: 4)
        odd.ridePlanPercent = nil
        var segments = odd.rideSegments
        let index = try #require(segments.firstIndex { $0.power != nil })
        segments[index].power = TargetCorridor.Range(20, 25)
        odd.rideSegments = segments
        let byHand = riddenRide(context, in: week, percent: 4)
        byHand.ridePlanPercent = nil
        byHand.rideScaling = nil
        context.saveChanges()

        #expect(RidePlanPercentRecovery.run(context: context))
        #expect(odd.ridePlanPercent == nil)
        #expect(byHand.ridePlanPercent == nil)
    }

    @Test("Of several percentages that fit the middle one is taken")
    func sr_c50e0de1_ak_x4h5_middleOfSeveral() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let week = makeWeek(context)
        // Low watts, so a step of 5 W covers several percentages.
        let low = PowerProfile(sprintWatts: 300, anaerobicWatts: 180, mapWatts: 130, thresholdWatts: 100)
        var sawSeveral = false
        for template in RideLibrary.templates where template.segments.contains(where: { $0.power != nil }) {
            for percent in [4, 6, 8] {
                let day = riddenRide(context, in: week, template: template.id, percent: percent, profile: low)
                let fitting = try percentagesThatFit(day)
                guard fitting.count > 2, !fitting.contains(0) else { continue }
                day.ridePlanPercent = nil
                #expect(RidePlanPercentRecovery.lostPercent(of: day) == fitting[fitting.count / 2])
                sawSeveral = true
            }
        }
        #expect(sawSeveral)
    }

    @Test("Without an earlier ride its template still explains, a ride may have had another template and stays")
    func sr_c50e0de1_ak_ds8s_unprovenStays() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let week = makeWeek(context)
        let early = riddenRide(context, in: week, percent: 4, days: 0)
        early.ridePlanPercent = nil
        // Fits, but was ridden later: the template could have changed in between.
        _ = riddenRide(context, in: week, percent: 0, days: 7)
        context.saveChanges()
        #expect(RidePlanPercentRecovery.run(context: context))
        #expect(early.ridePlanPercent == nil)
    }

    @Test("A reopened ride gets its percentage back, a ride from the Ride tab stays")
    func sr_c50e0de1_ak_g24w_reopenedYesRideTabNo() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let week = makeWeek(context)
        _ = riddenRide(context, in: week, percent: 0, days: 0)
        let reopened = riddenRide(context, in: week, percent: 4)
        reopened.ridePlanPercent = nil
        reopened.rideResult = RideResult(
            source: .trainer, startedAt: reopened.date, finishedAt: reopened.date.addingTimeInterval(3_600),
            durationSeconds: 3_600, avgPower: 200, avgHeartRate: nil
        )
        reopened.status = .planned
        let fromTab = riddenRide(context, in: week, percent: 4)
        fromTab.ridePlanPercent = nil
        fromTab.rideOrigin = .library
        context.saveChanges()
        #expect(RidePlanPercentRecovery.run(context: context))
        #expect(reopened.ridePlanPercent != nil)
        #expect(fromTab.ridePlanPercent == nil)
    }

    @Test("A week changed after the ride: the ride ends up at the percentage it was ridden at")
    func sr_c50e0de1_ak_y8h4_weekChangedAfterRide() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let first = makeWeek(context)
        _ = riddenRide(context, in: first, percent: 0, days: 0)
        let week = TrainingCycle()
        week.block = first.block
        context.insert(week)
        let ridden = riddenRide(context, in: week, percent: 4)
        let watts = ridden.rideSegments.map(\.power)
        ridden.ridePlanPercent = nil
        week.rideScalePercent = -10
        context.saveChanges()
        #expect(RideWeekScaleFold.run(context: context))
        #expect(ridden.ridePlanPercent == -10)
        #expect(RidePlanPercentRecovery.run(context: context))
        let percent = try #require(ridden.ridePlanPercent)
        #expect((3...5).contains(percent))
        #expect(ridden.rideSegments.map(\.power) == watts)
    }
}
