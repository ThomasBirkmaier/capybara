import Testing
import Foundation
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #1062: a plan's ride warns when its target rises more than 3 % above the last ride of
/// the same workout.
@Suite("RideTargetCheck")
struct RideTargetCheckTests {

    private typealias Fixture = InterchangePlanValidatorTests

    /// 2026-11-30, a week before the fixture's first day.
    private static let lastDate = Date(timeIntervalSince1970: 1_796_036_400)

    /// The fixture plan with one ride in watts whose work segment is `power`.
    private static func plan(power: [Double]) throws -> InterchangePlan {
        var plan = try Fixture.fixture()
        var day = Fixture.ride(daysAfterStart: 5, plan: plan)
        day.cycling?.segments[1].power = power
        plan.weeks[0].days.append(day)
        return plan
    }

    /// The fixture's library with `watts` as the last ridden target of the ride in `plan`.
    private static func library(
        lastWatts watts: Int?, plan: InterchangePlan, profile: PowerProfile? = nil
    ) throws -> InterchangePlanLibrary {
        let session = try #require(plan.weeks[0].days.last?.cycling)
        let line = RideTargetCheck.line(session, profile: profile, templates: [], last: [:])
        let code = try #require(line.unitCode)
        let base = Fixture.library
        return InterchangePlanLibrary(
            exercises: base.exercises, categoryNames: base.categoryNames, lastLoggedSetAt: nil,
            oneRepMaxExerciseIDs: base.oneRepMaxExerciseIDs, powerProfile: profile,
            lastRiddenTargets: watts.map { [code: RideTargetCheck.Ridden(date: lastDate, watts: $0)] } ?? [:]
        )
    }

    @Test("A ride at 275 W against 265 W last ridden warns with both targets, the rise and the date")
    func sr_9ee19a30_ak_dsws_jumpWarns() throws {
        let plan = try Self.plan(power: [270, 280])
        let validation = Fixture.validate(plan, library: try Self.library(lastWatts: 265, plan: plan))
        #expect(validation.errors.isEmpty)
        let jumps = validation.warnings.filter { $0.code == .rideTargetJump }
        #expect(jumps.count == 1)
        let message = try #require(jumps.first?.message)
        #expect(message.contains("275 W"))
        #expect(message.contains("265 W"))
        #expect(message.contains("3.8 %"))
        #expect(message.contains("2026-11-30"))

        // A library ride: its watts follow the profile and its own percentage.
        var library = try Fixture.fixture()
        library.weeks[0].days.append(Fixture.libraryRide("threshold-3x8", scalePercent: 6, plan: library))
        let profile = PowerProfile(thresholdWatts: 260)
        let session = try #require(library.weeks[0].days.last?.cycling)
        let planned = try #require(RideTargetCheck.line(session, profile: profile, templates: [], last: [:]).watts)
        #expect(RideTargetCheck.line(session, profile: profile, templates: [], last: [:]).percent == 6)
        let warned = Fixture.validate(
            library, library: try Self.library(lastWatts: planned * 100 / 106, plan: library, profile: profile)
        )
        #expect(warned.warnings.contains { $0.code == .rideTargetJump })
    }

    @Test("No warning at a rise of 3 % or less, of 5 W or less, or without an earlier ride")
    func sr_9ee19a30_ak_h0vv_noWarningOtherwise() throws {
        func warns(power: [Double], last: Int?) throws -> Bool {
            let plan = try Self.plan(power: power)
            let validation = Fixture.validate(plan, library: try Self.library(lastWatts: last, plan: plan))
            return validation.warnings.contains { $0.code == .rideTargetJump }
        }
        #expect(try warns(power: [270, 280], last: 265))
        // 3 % exactly and below.
        #expect(try !warns(power: [270, 280], last: 267))
        #expect(try !warns(power: [255, 265], last: 260))
        // A drop.
        #expect(try !warns(power: [240, 250], last: 265))
        // 5 W are more than 3 % of 150 W, but one step of the 5 W grid. (The fixture's warm-up
        // asks for 155 W, so the work segment has to lie above it to be the target.)
        #expect(try !warns(power: [150, 160], last: 150))
        #expect(try warns(power: [155, 165], last: 150))
        // Nothing ridden yet.
        #expect(try !warns(power: [400, 420], last: nil))
        #expect(!RideTargetCheck.isJump(from: 0, to: 300))

        // The last ride was ridden on a tired day at −5 %: its target without the form is the
        // planned 260 W, so the same 260 W next time doesn't warn.
        let tired = [RideSegment(name: "Work", seconds: 30, mode: .erg, power: TargetCorridor.Range(245, 250))]
        let plain = RideTargetCheck.withoutForm(
            tired, references: [.map], scaling: DailyScaling(overallPercent: -5)
        )
        let last = try #require(RideTargetCheck.peakWatts(plain))
        #expect(abs(last - 260) <= 1)
        #expect(!RideTargetCheck.isJump(from: last, to: 260))
        // Without a form nothing changes.
        #expect(RideTargetCheck.withoutForm(tired, references: [.map], scaling: nil) == tired)
    }

    @Test("Issue #1112: only a library ride's targets carry the form; they come back on the 5 W grid")
    func sr_9ee19a30_ak_r0bk_formOnlyOutOfLibraryRides() throws {
        // A ride in watts rides the watts as written: its stored segments hold no form.
        let watts = [RideSegment(name: "Work", seconds: 30, mode: .erg, ergWatts: 260)]
        #expect(RideTargetCheck.withoutForm(watts, references: [], scaling: DailyScaling(overallPercent: 5)) == watts)
        #expect(RideTargetCheck.withoutForm(watts, references: [], scaling: DailyScaling(overallPercent: -5)) == watts)
        // A library ride at 260 W ridden at +5 % was resolved to 275 W (on the grid): back to 260 W.
        let strong = [RideSegment(name: "Work", seconds: 30, mode: .erg, ergWatts: 275)]
        let plain = RideTargetCheck.withoutForm(strong, references: [.map], scaling: DailyScaling(overallPercent: 5))
        #expect(RideTargetCheck.peakWatts(plain) == 260)
        #expect(!RideTargetCheck.isJump(from: 260, to: 260))
    }

    @Test("Issue #1112: a ride in watts ridden on a strong day is remembered with its watts")
    @MainActor
    func sr_9ee19a30_ak_r0bk_wattRideRememberedAsWritten() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let day = TrainingDay()
        day.sessionType = .cycling
        day.rideName = "30/15"
        day.rideSegments = [
            RideSegment(name: "Warm up", seconds: 600, mode: .erg, ergWatts: 150),
            RideSegment(name: "Work", seconds: 30, mode: .erg, ergWatts: 260)
        ]
        day.rideScaling = AppliedRideScaling(profile: nil, scaling: DailyScaling(overallPercent: 5))
        context.insert(day)
        RideDayActions.finish(
            day, result: RideResult(
                source: .manual, startedAt: Self.lastDate, finishedAt: Self.lastDate.addingTimeInterval(630),
                durationSeconds: 630
            ),
            context: context
        )
        let targets = InterchangePlanLibrary.lastRiddenTargets([day])
        #expect(targets.values.map(\.watts) == [260])
    }
}
