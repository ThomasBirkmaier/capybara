import Testing
import Foundation
@testable import CapybaraTraining

/// Review of the Claude interface (#638): an import never changes or doubles something unseen —
/// replaced own ride templates, blocks imported twice or overlapping, rides for a coached athlete,
/// clamped ride scaling, overlong weeks — and a plan's day dates mean the written calendar day.
@Suite("Interchange import protection")
struct InterchangeImportProtectionTests {
    typealias Fixture = InterchangePlanValidatorTests

    static func library(
        custom: [RideTemplate] = [], spans: [InterchangePlanLibrary.BlockSpan] = [],
        planned: [String: Int] = [:], athlete: InterchangeAthlete? = nil
    ) -> InterchangePlanLibrary {
        InterchangePlanLibrary(
            exercises: Fixture.library.exercises, categoryNames: Fixture.library.categoryNames,
            lastLoggedSetAt: nil, oneRepMaxExerciseIDs: Fixture.library.oneRepMaxExerciseIDs,
            customRideTemplates: custom, athlete: athlete, blockSpans: spans, plannedRideTemplateDays: planned
        )
    }

    static func day(_ offset: Int, from date: Date) -> Date {
        Fixture.calendar.date(byAdding: .day, value: offset, to: date) ?? date
    }

    // MARK: - M3: replaced own ride templates

    @Test("Replacing an own ride template warns and lists it old against new with the planned days")
    func sr_9ee19a30_ak_h4th_replacedTemplate() throws {
        var plan = try Fixture.fixture()
        var longer = Fixture.tempoTemplate
        longer.name = "Tempo 3 × 15"
        longer.segments.append(.init("Tempo", seconds: 900, power: RelativePowerTarget(.threshold, 80, 85)))
        plan.rideTemplates = [longer]
        let library = Self.library(custom: [Fixture.tempoTemplate], planned: ["custom-tempo": 3])
        let validation = Fixture.validate(plan, library: library)
        #expect(validation.errors.isEmpty)
        #expect(validation.warnings.map(\.code) == [.rideTemplateReplaced])
        #expect(validation.warnings.first?.message.contains("3 planned days") == true)
        let replacement = try #require(validation.validatedPlan?.templateReplacements.first)
        #expect(replacement == InterchangeTemplateReplacement(
            id: "custom-tempo", oldName: "Tempo 2 × 15", newName: "Tempo 3 × 15",
            oldSeconds: 1_500, newSeconds: 2_400, plannedDays: 3
        ))
        let summary = InterchangePlanSummary(try #require(validation.validatedPlan), library: library)
        #expect(summary.templateReplacements == [replacement])

        var fresh = Fixture.tempoTemplate
        fresh.id = "custom-fresh"
        plan.rideTemplates = [fresh]
        let added = Fixture.validate(plan, library: library)
        #expect(added.warnings.isEmpty)
        #expect(added.validatedPlan?.templateReplacements.isEmpty == true)
    }

    @Test("The library counts planned ride days per template id")
    func sr_9ee19a30_ak_h4th_plannedTemplateDays() {
        #expect(InterchangePlanLibrary.plannedTemplateDays(["a", "b", "a"]) == ["a": 2, "b": 1])
    }

    // MARK: - M4: a block imported twice or overlapping

    @Test("A block like an existing one warns as imported twice; an overlapping one warns as overlap")
    func sr_258e3d8f_ak_nbn8_existingBlocks() throws {
        let plan = try Fixture.fixture()
        let first = Fixture.calendar.startOfDay(for: plan.weeks[0].days[0].date)
        let same = InterchangePlanLibrary.BlockSpan(
            name: " winter strength ", firstDay: first, lastDay: Self.day(17, from: first)
        )
        #expect(Fixture.warningCodes(plan, library: Self.library(spans: [same])) == [.blockAlreadyImported])

        let other = InterchangePlanLibrary.BlockSpan(
            name: "Autumn", firstDay: Self.day(-14, from: first), lastDay: Self.day(3, from: first)
        )
        #expect(Fixture.warningCodes(plan, library: Self.library(spans: [other])) == [.blockOverlaps])

        let before = InterchangePlanLibrary.BlockSpan(
            name: "Autumn", firstDay: Self.day(-28, from: first), lastDay: Self.day(-1, from: first)
        )
        #expect(Fixture.warningCodes(plan, library: Self.library(spans: [before])).isEmpty)
    }

    // MARK: - M5: coached athletes and ride scaling

    @Test("A coached athlete's plan may hold no rides and no ride templates")
    func sr_9ee19a30_ak_bg4h_coachedAthleteRides() throws {
        let anna = InterchangeAthlete(id: UUID(), name: "Anna", isCoached: true)
        var plan = try Fixture.fixture()
        plan.athleteId = anna.id
        let library = Self.library(athlete: anna)
        #expect(Fixture.validate(plan, library: library).errors.isEmpty)

        plan.weeks[0].days.append(Fixture.libraryRide("threshold-3x8", plan: plan))
        plan.rideTemplates = [Fixture.tempoTemplate]
        let errors = Fixture.validate(plan, library: library).errors
        #expect(errors.map(\.code) == [.coachedAthleteRide, .coachedAthleteRide])
        #expect(errors.map(\.path) == ["rideTemplates", "W1 › 2026-12-12"])
    }

    @Test("Day plus week ride scaling beyond the range warns that the app clamps it")
    func sr_9ee19a30_ak_bg4h_rideScaleSum() throws {
        var plan = try Fixture.fixture()
        plan.weeks[0].rideScalePercent = 8
        plan.weeks[0].days.append(Fixture.libraryRide("threshold-3x8", scalePercent: 5, plan: plan))
        let validation = Fixture.validate(plan)
        #expect(validation.errors.isEmpty)
        #expect(validation.warnings.map(\.code) == [.rideScaleClamped])
        #expect(validation.warnings.first?.message.contains("the app rides 10") == true)

        plan.weeks[0].days[2] = Fixture.libraryRide("threshold-3x8", scalePercent: 2, plan: plan)
        #expect(Fixture.validate(plan).warnings.isEmpty)
    }

    // MARK: - L5: a week is a week

    @Test("A week's days may span at most seven calendar days")
    func sr_44e39916_ak_rpsw_weekSpan() throws {
        var plan = try Fixture.fixture()
        plan.weeks = [plan.weeks[0]]
        plan.weeks[0].days.append(Fixture.ride(daysAfterStart: 6, plan: plan))
        #expect(Fixture.errorCodes(plan).isEmpty)
        plan.weeks[0].days[2] = Fixture.ride(daysAfterStart: 8, plan: plan)
        #expect(Fixture.errorCodes(plan) == [.weekTooLong])
    }

    // MARK: - M6, N10: day dates

    @Test("A day date is the calendar day written, whatever offset or phone zone")
    func sr_44e39916_ak_yznf_dayDates() throws {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        let seventh = try #require(berlin.date(from: DateComponents(year: 2026, month: 12, day: 7)))
        for text in [
            "2026-12-07", "2026-12-07T00:00:00+02:00", "2026-12-07T00:00:00.000+01:00",
            "2026-12-07T23:30:00-08:00", "2026-12-07T12:00:00Z"
        ] {
            #expect(InterchangeExportEncoder.parseDay(text, calendar: berlin) == seventh, "\(text)")
        }
        for text in ["2026-02-30", "2026-12-07X", "07.12.2026", "2026-12-07T25:00:00Z", ""] {
            #expect(InterchangeExportEncoder.parseDay(text, calendar: berlin) == nil, "\(text)")
        }
    }

    @Test("A plan with plain dates decodes to the same days as one with full timestamps")
    func sr_44e39916_ak_yznf_plainDatesDecode() throws {
        let plain = InterchangePlanFixture.documentationExample
            .replacingOccurrences(of: "T00:00:00.000+01:00", with: "")
        let decoded = try InterchangePlanDecoder.decode(Data(plain.utf8), calendar: Fixture.calendar).get()
        let expected = try Fixture.fixture()
        #expect(decoded == expected)
        // Timestamps stay timestamps.
        #expect(decoded.basedOnExportAt == InterchangeExportEncoder.parseDate("2026-11-22T18:04:31.250+01:00"))
    }
}
