import Testing
import Foundation
@testable import CapybaraTraining

/// The plan import's strict validation (issue #442): the documented example passes cleanly, and
/// every rejection rule and warning fires on its own.
@Suite("InterchangePlanValidator")
struct InterchangePlanValidatorTests {

    // MARK: - Fixture

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 3_600) ?? .gmt
        return calendar
    }()

    static func id(_ string: String) -> UUID {
        UUID(uuidString: string) ?? UUID()
    }

    static let highBarID = id("C0FFEE00-0000-4000-8000-000000000005")
    static let benchRowID = id("C0FFEE00-0000-4000-8000-000000000006")

    /// The export example's library plus an existing variation and a loaded accessory.
    static let library = InterchangePlanLibrary(
        exercises: [
            .init(id: id(InterchangePlanFixture.squatID), name: "Squat", kind: .mainLift, target: .reps, load: .loaded),
            .init(
                id: id(InterchangePlanFixture.pullUpID), name: "Pull-Up", kind: .accessory,
                target: .reps, load: .bodyweightPlus
            ),
            .init(
                id: id(InterchangePlanFixture.latPulldownID), name: "Lat Pulldown", kind: .accessory,
                target: .reps, load: .loaded
            ),
            .init(
                id: id(InterchangePlanFixture.plankID), name: "Plank", kind: .accessory,
                target: .time, load: .bodyweight
            ),
            .init(
                id: highBarID, name: "High-Bar Squat", kind: .variation, target: .reps, load: .loaded,
                oneRepMaxBaseExerciseId: id(InterchangePlanFixture.squatID)
            ),
            .init(id: benchRowID, name: "Push-Up", kind: .accessory, target: .reps, load: .bodyweight)
        ],
        categoryNames: ["Main Lifts", "Back", "Core"],
        lastLoggedSetAt: nil,
        oneRepMaxExerciseIDs: [id(InterchangePlanFixture.squatID)]
    )

    /// 2026-12-01 12:00 at +01:00 — before the example's first day (2026-12-07).
    static let now = Date(timeIntervalSince1970: 1_796_122_800)

    static func fixture() throws -> InterchangePlan {
        try InterchangePlanDecoder.decode(
            Data(InterchangePlanFixture.documentationExample.utf8), calendar: calendar
        ).get()
    }

    static func validate(
        _ plan: InterchangePlan, library: InterchangePlanLibrary = library, now: Date = now
    ) -> InterchangePlanValidation {
        InterchangePlanValidator.validate(plan, library: library, now: now, calendar: calendar)
    }

    static func errorCodes(_ plan: InterchangePlan) -> Set<InterchangePlanIssue.Code> {
        Set(validate(plan).errors.map(\.code))
    }

    static func warningCodes(
        _ plan: InterchangePlan, library: InterchangePlanLibrary = library
    ) -> Set<InterchangePlanIssue.Code> {
        Set(validate(plan, library: library).warnings.map(\.code))
    }

    /// Mutates one set of the fixture: week, day, exercise, set.
    static func withSet(
        _ week: Int, _ day: Int, _ exercise: Int, _ set: Int,
        _ change: (inout InterchangePlan.PlannedSet) -> Void
    ) throws -> InterchangePlan {
        var plan = try fixture()
        var slots = try #require(plan.weeks[week].days[day].exercises)
        change(&slots[exercise].sets[set])
        plan.weeks[week].days[day].exercises = slots
        return plan
    }

    // MARK: - The documented example

    @Test("The documented example is valid, without warnings")
    func sr_6485ed39_ak_pcfq_fixtureIsValid() throws {
        let validation = Self.validate(try Self.fixture())
        #expect(validation.errors.isEmpty)
        #expect(validation.warnings.isEmpty)
        #expect(validation.validatedPlan != nil)
    }

    @Test("The example encodes and decodes losslessly")
    func sr_6485ed39_ak_pcfq_roundTrip() throws {
        let plan = try Self.fixture()
        let data = try InterchangePlanDecoder.encode(plan, timeZone: Self.calendar.timeZone)
        #expect(try InterchangePlanDecoder.decode(data, calendar: Self.calendar).get() == plan)
        #expect(plan.weeks.map(\.days.count) == [2, 2, 2])
        #expect(plan.newExercises?.first?.kind == .variation)
    }

    @Test("Paths name week, day, exercise and set")
    func sr_6485ed39_ak_cn8t_readablePath() throws {
        let plan = try Self.withSet(2, 0, 0, 1) { $0.rpe = 11 }
        let error = try #require(Self.validate(plan).errors.first)
        #expect(error.code == .rpeOutOfRange)
        #expect(error.path == "Deload › 2026-12-21 › Squat › Set 2")
        #expect(error.line.hasPrefix("Deload › 2026-12-21 › Squat › Set 2: RPE 11"))
    }

    // MARK: - File

    @Test("Not JSON, wrong format, unknown version, broken schema")
    func sr_6485ed39_ak_tqqj_fileRules() throws {
        let garbage = InterchangePlanValidator.validate(
            data: Data("not json".utf8), library: Self.library, now: Self.now
        )
        #expect(garbage.errors.map(\.code) == [.unreadableFile])

        let json = InterchangePlanFixture.documentationExample
        let wrongFormat = json.replacingOccurrences(of: #""capybara.plan""#, with: #""capybara.export""#)
        #expect(InterchangePlanValidator.validate(data: Data(wrongFormat.utf8), library: Self.library, now: Self.now)
            .errors.map(\.code) == [.unknownFormat])

        let newer = json.replacingOccurrences(of: #""formatVersion" : 1"#, with: #""formatVersion" : 2"#)
        #expect(InterchangePlanValidator.validate(data: Data(newer.utf8), library: Self.library, now: Self.now)
            .errors.map(\.code) == [.unsupportedVersion])

        let badKind = json.replacingOccurrences(of: #""kind" : "variation""#, with: #""kind" : "superset""#)
        let schema = InterchangePlanValidator.validate(data: Data(badKind.utf8), library: Self.library, now: Self.now)
        #expect(schema.errors.map(\.code) == [.invalidSchema])
        #expect(schema.errors.first?.path == "newExercises[0].kind")
    }

    // MARK: - Block shape and dates

    @Test("Block name and weekdays")
    func sr_44e39916_ak_k7h9_blockRules() throws {
        var plan = try Self.fixture()
        plan.block.name = "  "
        plan.block.trainingWeekdays = [0, 2, 5, 8]
        #expect(Self.errorCodes(plan) == [.emptyBlockName, .invalidWeekday])
    }

    @Test("Empty block and empty week")
    func sr_44e39916_ak_k7h9_emptyRules() throws {
        var plan = try Self.fixture()
        plan.weeks[1].days = []
        #expect(Self.errorCodes(plan) == [.emptyWeek])
        plan.weeks = []
        #expect(Self.errorCodes(plan) == [.emptyBlock])
    }

    @Test("Dates must ascend strictly, one day per calendar day")
    func sr_44e39916_ak_rpsw_dateRules() throws {
        var plan = try Self.fixture()
        plan.weeks[1].days[0].date = plan.weeks[0].days[1].date.addingTimeInterval(3_600)
        // Same Thursday again — and so W2 holds two Thursdays, over more than seven days.
        #expect(Self.errorCodes(plan) == [.weekTooLong, .duplicateDate, .duplicateWeekdayInWeek])
        plan.weeks[1].days[0].date = plan.weeks[0].days[0].date
        #expect(Self.errorCodes(plan) == [.datesNotAscending, .weekTooLong])
    }

    @Test("Unknown session types are rejected; a strength day carries no ride")
    func sr_9ee19a30_ak_v3f2_sessionTypeRules() throws {
        var plan = try Self.fixture()
        plan.weeks[0].days[1].sessionType = "yoga"
        #expect(Self.errorCodes(plan) == [.unsupportedSessionType])
        plan.weeks[0].days[1].sessionType = "strength"
        plan.weeks[0].days[1].cycling = Self.threshold
        #expect(Self.errorCodes(plan) == [.rideOnStrengthDay])
    }

    // MARK: - Rides (issue #446)

    /// 10 min warm-up, 8 min at threshold in ERG.
    static let threshold = InterchangeCyclingSession(
        name: "Threshold",
        segments: [
            .init(name: "Warm-up", seconds: 600, mode: .free, power: [140, 170]),
            .init(name: "Threshold", seconds: 480, mode: .erg, power: [250, 270], cadence: [88, 95])
        ],
        result: nil
    )

    /// A ride `days` after the fixture's first Monday (2026-12-07).
    static func ride(daysAfterStart days: Int, plan: InterchangePlan) -> InterchangePlan.Day {
        let start = plan.weeks[0].days[0].date
        let date = calendar.date(byAdding: .day, value: days, to: start) ?? start
        return InterchangePlan.Day(date: date, sessionType: "cycling", cycling: threshold)
    }

    @Test("A day before 1990 or more than two years ahead is refused (#891)")
    func sr_44e39916_ak_sfzk_dateWindow() throws {
        var plan = try Self.fixture()
        let last = try #require(plan.weeks.last?.days.last?.date)
        let farAhead = try #require(Self.calendar.date(byAdding: .year, value: 3, to: last))
        plan.weeks.append(InterchangePlan.Week(
            name: "W9", days: [InterchangePlan.Day(date: farAhead, sessionType: "cycling", cycling: Self.threshold)]
        ))
        #expect(Self.errorCodes(plan).contains(.dateOutOfRange))

        plan = try Self.fixture()
        let ancient = Date(timeIntervalSince1970: -62_135_596_800)  // year 0001
        plan.weeks.insert(InterchangePlan.Week(
            name: "W0", days: [InterchangePlan.Day(date: ancient, sessionType: "cycling", cycling: Self.threshold)]
        ), at: 0)
        #expect(Self.errorCodes(plan).contains(.dateOutOfRange))

        #expect(!Self.errorCodes(try Self.fixture()).contains(.dateOutOfRange))
    }

    @Test("A ride needs no training weekday and may share a date with a strength day")
    func sr_9ee19a30_ak_v3f2_rideTrack() throws {
        var plan = try Self.fixture()
        // Saturday (weekday 7, not in [2, 5]) …
        plan.weeks[0].days.append(Self.ride(daysAfterStart: 5, plan: plan))
        // … and Monday of W2 next to its strength day, in either order.
        plan.weeks[1].days.insert(Self.ride(daysAfterStart: 7, plan: plan), at: 0)
        plan.weeks[2].days.insert(Self.ride(daysAfterStart: 14, plan: plan), at: 1)
        let validation = Self.validate(plan)
        #expect(validation.errors.isEmpty)
        #expect(validation.warnings.isEmpty)

        // Two rides on one date are still a duplicate.
        plan.weeks[0].days.append(Self.ride(daysAfterStart: 5, plan: plan))
        #expect(Self.errorCodes(plan) == [.duplicateDate])
    }

    @Test("An absent sessionType with a cycling object is a ride")
    func sr_9ee19a30_ak_v3f2_rideImpliedByContent() throws {
        var plan = try Self.fixture()
        var day = Self.ride(daysAfterStart: 5, plan: plan)
        day.sessionType = nil
        plan.weeks[0].days.append(day)
        #expect(Self.errorCodes(plan).isEmpty)
        #expect(plan.weeks[0].days[2].isRide)
        #expect(!plan.weeks[0].days[0].isRide)
    }

    @Test("Ride rules: a cycling object, no exercises, valid segments; a result is only a warning")
    func sr_9ee19a30_ak_q7vf_rideRules() throws {
        var plan = try Self.fixture()
        var day = Self.ride(daysAfterStart: 5, plan: plan)
        day.cycling = nil
        plan.weeks[0].days.append(day)
        #expect(Self.errorCodes(plan) == [.rideMissing])

        day = Self.ride(daysAfterStart: 5, plan: plan)
        day.exercises = plan.weeks[0].days[0].exercises
        day.cycling?.name = " "
        day.cycling?.segments[1].power = nil  // ERG without a power range
        day.cycling?.segments[0].seconds = 0
        plan.weeks[0].days[2] = day
        #expect(Self.errorCodes(plan) == [.exercisesOnRide, .invalidRide])
        let paths = Self.validate(plan).errors.filter { $0.code == .invalidRide }.map(\.path)
        #expect(paths == [
            "W1 › 2026-12-12", "W1 › 2026-12-12 › segments[0].seconds", "W1 › 2026-12-12 › segments[1].power"
        ])

        day = Self.ride(daysAfterStart: 5, plan: plan)
        day.cycling?.result = InterchangeCyclingSession.Result(
            startedAt: day.date, finishedAt: day.date, durationSeconds: 1_080, source: .manual,
            avgPower: 210, segments: []
        )
        plan.weeks[0].days[2] = day
        #expect(Self.errorCodes(plan).isEmpty)
        #expect(Self.warningCodes(plan) == [.rideResultIgnored])
    }

    // MARK: - Library rides (issue #463)

    /// A Saturday library ride in W1.
    static func libraryRide(
        _ templateId: String, scalePercent: Int? = nil, plan: InterchangePlan
    ) -> InterchangePlan.Day {
        var day = ride(daysAfterStart: 5, plan: plan)
        day.cycling = InterchangeCyclingSession(
            name: "", segments: [], templateId: templateId, scalePercent: scalePercent
        )
        return day
    }

    static let tempoTemplate = RideTemplate(
        id: "custom-tempo", name: "Tempo 2 × 15", category: .custom,
        segments: [
            .init("Warm-up", seconds: 600, power: RelativePowerTarget(.threshold, 50, 65)),
            .init("Tempo", seconds: 900, power: RelativePowerTarget(.threshold, 80, 85))
        ]
    )

    @Test("Segments over 6 h, rides over 24 h and targets beyond 3,000 W, 250 rpm or 250 bpm are refused (#891)")
    func sr_9ee19a30_ak_msrn_valuesNobodyRides() throws {
        func codes(_ change: (inout InterchangeCyclingSession) -> Void) throws -> Set<InterchangePlanIssue.Code> {
            var plan = try Self.fixture()
            var day = Self.ride(daysAfterStart: 5, plan: plan)
            var session = try #require(day.cycling)
            change(&session)
            day.cycling = session
            plan.weeks[0].days.append(day)
            return Self.errorCodes(plan)
        }
        #expect(try codes { _ in }.isEmpty)
        #expect(try codes { $0.segments[0].seconds = Int.max } == [.invalidRide])
        #expect(try codes { $0.segments[0].seconds = 6 * 3_600 + 1 } == [.invalidRide])
        #expect(try codes { $0.segments[0].seconds = 6 * 3_600 }.isEmpty)
        #expect(try codes { session in
            session.segments = Array(repeating: session.segments[0], count: 5)
            for index in session.segments.indices { session.segments[index].seconds = 5 * 3_600 }
        } == [.invalidRide])
        #expect(try codes { $0.segments[1].power = [1e30, 1e30] } == [.invalidRide])
        #expect(try codes { $0.segments[1].power = [250, 3_001] } == [.invalidRide])
        #expect(try codes { $0.segments[1].cadence = [90, 251] } == [.invalidRide])
        #expect(try codes { $0.segments[1].heartRate = [150, 251] } == [.invalidRide])
        #expect(try codes { $0.segments[1].ergWatts = 3_001 } == [.invalidRide])
        #expect(try codes { $0.segments[1].ergWatts = 3_000 }.isEmpty)

        var plan = try Self.fixture()
        var template = Self.tempoTemplate
        template.segments[0].seconds = 6 * 3_600 + 1
        plan.rideTemplates = [template]
        #expect(Self.errorCodes(plan) == [.invalidRideTemplate])
    }

    @Test("A new ride template over 24 hours or above 250 rpm is refused")
    func sr_9ee19a30_ak_cfzj_templateLimits() throws {
        func codes(_ change: (inout RideTemplate) -> Void) throws -> Set<InterchangePlanIssue.Code> {
            var plan = try Self.fixture()
            var template = Self.tempoTemplate
            change(&template)
            plan.rideTemplates = [template]
            return Self.errorCodes(plan)
        }
        #expect(try codes { _ in }.isEmpty)
        #expect(try codes { template in
            template.segments = Array(repeating: template.segments[0], count: 5)
            for index in template.segments.indices { template.segments[index].seconds = 5 * 3_600 }
        } == [.invalidRideTemplate])
        #expect(try codes { $0.segments[0].cadence = TargetCorridor.Range(90, 251) } == [.invalidRideTemplate])
        #expect(try codes { $0.segments[0].cadence = TargetCorridor.Range(85, 95) }.isEmpty)
    }

    @Test("A library ride names a known template, carries no segments and scales within −20…+10 %")
    func sr_9ee19a30_ak_q7vf_libraryRideRules() throws {
        var plan = try Self.fixture()
        plan.weeks[0].days.append(Self.libraryRide("threshold-3x8", scalePercent: -5, plan: plan))
        #expect(Self.validate(plan).errors.isEmpty)

        plan.weeks[0].days[2] = Self.libraryRide("threshold-9x9", plan: plan)
        #expect(Self.errorCodes(plan) == [.unknownRideTemplate])

        plan.weeks[0].days[2] = Self.libraryRide("threshold-3x8", scalePercent: 15, plan: plan)
        #expect(Self.errorCodes(plan) == [.invalidRide])

        var withSegments = Self.libraryRide("threshold-3x8", plan: plan)
        withSegments.cycling?.segments = Self.threshold.segments
        plan.weeks[0].days[2] = withSegments
        #expect(Self.errorCodes(plan) == [.invalidRide])

        // A percentage only scales a library ride.
        var absolute = Self.ride(daysAfterStart: 5, plan: plan)
        absolute.cycling?.scalePercent = -10
        plan.weeks[0].days[2] = absolute
        #expect(Self.errorCodes(plan) == [.invalidRide])
    }

    @Test("A week's ride percentage other than 0 is refused; the ride day carries its own")
    func sr_9ee19a30_ak_tgp2_weekRideScaleRefused() throws {
        var plan = try Self.fixture()
        plan.weeks[1].rideScalePercent = 0
        #expect(Self.validate(plan).errors.isEmpty)
        plan.weeks[1].rideScalePercent = nil
        #expect(Self.validate(plan).errors.isEmpty)
        for percent in [-10, 4, 12] {
            plan.weeks[1].rideScalePercent = percent
            let errors = Self.validate(plan).errors
            #expect(errors.map(\.code) == [.weekRideScaleRetired])
            #expect(errors.first?.path == "W2 › rideScalePercent")
            #expect(errors.first?.message.contains("scalePercent") == true)
        }
    }

    @Test("A library ride may use the athlete's own templates or one the plan adds")
    func sr_9ee19a30_ak_q7vf_libraryRideOwnTemplates() throws {
        var plan = try Self.fixture()
        plan.weeks[0].days.append(Self.libraryRide("custom-tempo", plan: plan))
        #expect(Self.errorCodes(plan) == [.unknownRideTemplate])

        let withOwn = InterchangePlanLibrary(
            exercises: Self.library.exercises, categoryNames: Self.library.categoryNames,
            lastLoggedSetAt: nil, oneRepMaxExerciseIDs: Self.library.oneRepMaxExerciseIDs,
            customRideTemplates: [Self.tempoTemplate]
        )
        #expect(Self.validate(plan, library: withOwn).errors.isEmpty)

        plan.rideTemplates = [Self.tempoTemplate]
        #expect(Self.validate(plan).errors.isEmpty)
    }

    @Test("New ride templates need a fresh id, a name and valid segments")
    func sr_9ee19a30_ak_h4th_rideTemplateRules() throws {
        var plan = try Self.fixture()
        var builtIn = Self.tempoTemplate
        builtIn.id = "threshold-3x8"
        var unnamed = Self.tempoTemplate
        unnamed.id = "custom-unnamed"
        unnamed.name = " "
        var broken = Self.tempoTemplate
        broken.id = "custom-broken"
        broken.segments[0].seconds = 0
        broken.segments[1].power = nil
        plan.rideTemplates = [Self.tempoTemplate, Self.tempoTemplate, builtIn, unnamed, broken]
        let errors = Self.validate(plan).errors
        #expect(Set(errors.map(\.code)) == [.invalidRideTemplate])
        #expect(errors.map(\.path) == [
            "rideTemplates › custom-tempo", "rideTemplates › threshold-3x8", "rideTemplates › custom-unnamed",
            "rideTemplates › custom-broken › segments[0]", "rideTemplates › custom-broken › segments[1]"
        ])
    }

    @Test("A template's heart rate stays within what a heart holds; a reference needs a target")
    func sr_9ee19a30_ak_h4th_rideTemplateHeartRate() throws {
        var plan = try Self.fixture()
        var onThreshold = Self.tempoTemplate
        onThreshold.id = "custom-lthr"
        onThreshold.segments[1].heartRatePercent = TargetCorridor.Range(95, 105)
        onThreshold.segments[1].heartRateReference = .thresholdHeartRate
        plan.rideTemplates = [onThreshold]
        #expect(Self.validate(plan).errors.isEmpty)

        var tooHigh = Self.tempoTemplate
        tooHigh.id = "custom-high"
        tooHigh.segments[1].heartRatePercent = TargetCorridor.Range(95, 105)   // of the maximum
        var bare = Self.tempoTemplate
        bare.id = "custom-bare"
        bare.segments[0].heartRateReference = .thresholdHeartRate
        plan.rideTemplates = [onThreshold, tooHigh, bare]
        let errors = Self.validate(plan).errors
        #expect(Set(errors.map(\.code)) == [.invalidRideTemplate])
        #expect(errors.map(\.path) == [
            "rideTemplates › custom-high › segments[1]", "rideTemplates › custom-bare › segments[0]"
        ])
    }

    // MARK: - References

    @Test("Exactly one known reference per slot")
    func sr_6987df0e_ak_xgrk_referenceRules() throws {
        var plan = try Self.fixture()
        var slots = try #require(plan.weeks[0].days[0].exercises)
        slots[1].newExerciseKey = "paused-squat"
        slots[2].exerciseId = UUID()
        plan.weeks[0].days[0].exercises = slots
        var dayB = try #require(plan.weeks[0].days[1].exercises)
        dayB[0].newExerciseKey = "nope"
        plan.weeks[0].days[1].exercises = dayB
        #expect(Self.errorCodes(plan) == [.ambiguousReference, .unknownExercise, .unknownNewExerciseKey])
    }

    // MARK: - New exercises

    @Test("Keys must be present and unique")
    func sr_44e39916_ak_bzh3_keyRules() throws {
        var plan = try Self.fixture()
        var exercises = try #require(plan.newExercises)
        var copy = exercises[0]
        copy.name = "Pin Squat"
        exercises.append(copy)
        plan.newExercises = exercises
        #expect(Self.errorCodes(plan) == [.duplicateNewExerciseKey])
        exercises[1].key = " "
        plan.newExercises = exercises
        #expect(Self.errorCodes(plan) == [.invalidNewExerciseKey])
    }

    @Test("A duplicate name points at the existing exercise's id")
    func sr_6987df0e_ak_xgrk_duplicateName() throws {
        var plan = try Self.fixture()
        plan.newExercises?[0].name = "  high-bar squat "
        let errors = Self.validate(plan).errors
        #expect(errors.map(\.code) == [.duplicateExerciseName])
        #expect(errors.first?.message.contains(Self.highBarID.uuidString) == true)
        plan.newExercises?[0].name = ""
        #expect(Self.errorCodes(plan) == [.emptyExerciseName])
    }

    @Test("Timed sets with weight are blocked like in the editor")
    func sr_01ce7268_ak_fh3z_combinationRule() throws {
        var plan = try Self.fixture()
        let hold = InterchangePlan.NewExercise(
            key: "farmer-hold", name: "Farmer Hold", kind: .accessory, target: .time, load: .bodyweightPlus
        )
        plan.newExercises?.append(hold)
        #expect(Self.errorCodes(plan) == [.unsupportedCombination])
        plan.newExercises?[1].load = .loaded
        #expect(Self.errorCodes(plan) == [.unsupportedCombination])
        plan.newExercises?[1].load = .bodyweight
        #expect(Self.errorCodes(plan).isEmpty)
    }

    @Test("Muscle shares: known groups, positive, summing to 1")
    func sr_6987df0e_ak_p4jb_muscleShareRules() throws {
        var plan = try Self.fixture()
        plan.newExercises?[0].muscleShares = ["quads": 0.5, "wings": 0.5]
        #expect(Self.errorCodes(plan) == [.invalidMuscleShares])
        plan.newExercises?[0].muscleShares = ["quads": 0.5, "glutes": 0.3]
        #expect(Self.errorCodes(plan) == [.invalidMuscleShares])
        plan.newExercises?[0].muscleShares = ["quads": 1.2, "glutes": -0.2]
        #expect(Self.errorCodes(plan) == [.invalidMuscleShares])
        plan.newExercises?[0].muscleShares = [:]
        #expect(Self.errorCodes(plan).isEmpty)
    }

    @Test("An unknown category is only a warning naming it")
    func sr_6987df0e_ak_p4jb_categoryRule() throws {
        var plan = try Self.fixture()
        plan.newExercises?[0].categoryName = "Olympic"
        let validation = Self.validate(plan)
        #expect(validation.errors.isEmpty)
        #expect(validation.warnings.map(\.code) == [.unknownCategory])
        #expect(validation.warnings.first?.message.contains("Olympic") == true)
        #expect(validation.validatedPlan != nil)
        plan.newExercises?[0].categoryName = "main lifts"
        #expect(Self.validate(plan).warnings.isEmpty)
    }

    @Test("A variation needs a main-lift base and a factor")
    func sr_6987df0e_ak_p4jb_variationRules() throws {
        var plan = try Self.fixture()
        plan.newExercises?[0].oneRepMaxBaseExerciseId = Self.highBarID
        #expect(Self.errorCodes(plan) == [.invalidVariationBase])
        plan.newExercises?[0].oneRepMaxBaseExerciseId = nil
        #expect(Self.errorCodes(plan) == [.invalidVariationBase])
        plan.newExercises?[0].oneRepMaxBaseNewExerciseKey = "missing"
        #expect(Self.errorCodes(plan) == [.invalidVariationBase])

        plan = try Self.fixture()
        plan.newExercises?[0].oneRepMaxFactor = nil
        #expect(Self.errorCodes(plan) == [.invalidVariationFactor])
        plan.newExercises?[0].oneRepMaxFactor = 2
        #expect(Self.errorCodes(plan) == [.invalidVariationFactor])
    }

    @Test("A variation may sit on a new main lift declared after it")
    func sr_6987df0e_ak_p4jb_variationOnNewBase() throws {
        var plan = try Self.fixture()
        plan.newExercises?[0].oneRepMaxBaseExerciseId = nil
        plan.newExercises?[0].oneRepMaxBaseNewExerciseKey = "ssb-squat"
        var base = InterchangePlan.NewExercise(key: "ssb-squat", name: "Safety Bar Squat", kind: .mainLift)
        base.muscleShares = ["quads": 0.4, "glutes": 0.3, "lower_back_erectors": 0.2, "core": 0.1]
        plan.newExercises?.append(base)
        // Planned via the variation, the new base lift has no 1RM anywhere → rejected …
        #expect(Self.errorCodes(plan) == [.missingOneRepMax])
        // … until the plan gives it a start 1RM.
        plan.block.startOneRepMaxes?.append(.init(newExerciseKey: "ssb-squat", valueKg: 150))
        #expect(Self.errorCodes(plan).isEmpty)
        #expect(Self.warningCodes(plan).isEmpty)
    }

    @Test("A planned main lift without any 1RM is an error; with a Settings 1RM only a warning")
    func sr_6987df0e_ak_g1nt_missingOneRepMax() throws {
        var plan = try Self.fixture()
        plan.block.startOneRepMaxes = nil
        var library = Self.library
        library.oneRepMaxExerciseIDs = []
        let rejected = Self.validate(plan, library: library)
        #expect(rejected.errors.map(\.code) == [.missingOneRepMax])
        #expect(rejected.errors.first?.message.contains("Squat") == true)
        // A new main lift planned directly is rejected the same way.
        plan = try Self.fixture()
        plan.newExercises?.append(InterchangePlan.NewExercise(key: "front", name: "Front Squat", kind: .mainLift))
        plan.weeks[0].days[1].exercises?.append(InterchangePlan.Slot(
            newExerciseKey: "front", sets: [.init(reps: 3, rpe: 8)]
        ))
        #expect(Self.errorCodes(plan) == [.missingOneRepMax])
    }

    @Test("Days fall on the block's weekdays, each weekday once per week")
    func sr_44e39916_ak_rpsw_weekdayRules() throws {
        var plan = try Self.fixture()
        plan.block.trainingWeekdays = [2]
        // The three Thursdays aren't scheduled.
        let errors = Self.validate(plan).errors
        #expect(Set(errors.map(\.code)) == [.weekdayNotScheduled])
        #expect(errors.count == 3)

        plan = try Self.fixture()
        plan.weeks = [plan.weeks[0]]
        var monday = plan.weeks[0].days[0]
        monday.date = monday.date.addingTimeInterval(7 * 86_400) // the following Monday, eight days on
        plan.weeks[0].days.append(monday)
        #expect(Self.errorCodes(plan) == [.weekTooLong, .duplicateWeekdayInWeek])

        plan = try Self.fixture()
        plan.block.trainingWeekdays = [2, 3, 5]
        plan.weeks[0].days[1].date = plan.weeks[0].days[0].date.addingTimeInterval(86_400) // Tuesday
        #expect(Self.errorCodes(plan).isEmpty)
    }

    @Test("Only a variation has a base and factor")
    func sr_6987df0e_ak_p4jb_baseOnNonVariation() throws {
        var plan = try Self.fixture()
        plan.newExercises?[0].kind = .accessory
        // An accessory plans kg, so the paused-squat sets now also lack their weight.
        let codes = Self.errorCodes(plan)
        #expect(codes.contains(.baseOnNonVariation))
        #expect(codes.contains(.weightMissing))
    }

    // MARK: - Start 1RMs

    @Test("Start 1RMs: main lifts only, positive, once")
    func sr_6987df0e_ak_g1nt_startOneRepMaxRules() throws {
        var plan = try Self.fixture()
        plan.block.startOneRepMaxes?.append(.init(newExerciseKey: "paused-squat", valueKg: 150))
        #expect(Self.errorCodes(plan) == [.invalidStartOneRepMax])

        plan = try Self.fixture()
        plan.block.startOneRepMaxes?[0].valueKg = 0
        #expect(Self.errorCodes(plan) == [.invalidStartOneRepMax])

        plan = try Self.fixture()
        plan.block.startOneRepMaxes?.append(.init(exerciseId: Self.id(InterchangePlanFixture.squatID), valueKg: 190))
        #expect(Self.errorCodes(plan) == [.duplicateStartOneRepMax])

        plan = try Self.fixture()
        plan.block.startOneRepMaxes?.append(.init(valueKg: 100))
        #expect(Self.errorCodes(plan) == [.ambiguousReference])
    }

    // MARK: - Sets

    @Test("An exercise needs sets")
    func sr_6987df0e_ak_xgrk_noSets() throws {
        var plan = try Self.fixture()
        plan.weeks[0].days[1].exercises?[1].sets = []
        #expect(Self.errorCodes(plan) == [.noSets])
    }

    @Test("Reps 1–50, present for reps targets")
    func sr_01ce7268_ak_w1bs_repsRules() throws {
        #expect(Self.errorCodes(try Self.withSet(0, 0, 0, 0) { $0.reps = 0 }) == [.repsOutOfRange])
        #expect(Self.errorCodes(try Self.withSet(0, 0, 0, 0) { $0.reps = 51 }) == [.repsOutOfRange])
        #expect(Self.errorCodes(try Self.withSet(0, 0, 0, 0) { $0.reps = nil }) == [.repsOutOfRange])
        #expect(Self.errorCodes(try Self.withSet(0, 0, 0, 0) { $0.reps = 50 }).isEmpty)
    }

    @Test("RPE 6–10 on the half-step grid")
    func sr_01ce7268_ak_w1bs_rpeRules() throws {
        #expect(Self.errorCodes(try Self.withSet(0, 0, 0, 0) { $0.rpe = 5.5 }) == [.rpeOutOfRange])
        #expect(Self.errorCodes(try Self.withSet(0, 0, 0, 0) { $0.rpe = 10.5 }) == [.rpeOutOfRange])
        #expect(Self.errorCodes(try Self.withSet(0, 0, 0, 0) { $0.rpe = 7.3 }) == [.rpeOutOfRange])
        #expect(Self.errorCodes(try Self.withSet(0, 0, 0, 0) { $0.rpe = 6 }).isEmpty)
        #expect(Self.errorCodes(try Self.withSet(0, 0, 0, 0) { $0.rpe = 10 }).isEmpty)
    }

    @Test("No kg on main lifts and variations")
    func sr_01ce7268_ak_j0s0_weightOnMainLift() throws {
        #expect(Self.errorCodes(try Self.withSet(0, 0, 0, 0) { $0.weight = 140 }) == [.weightNotAllowed])
        // The new variation (paused squat) as well.
        #expect(Self.errorCodes(try Self.withSet(0, 1, 0, 0) { $0.weight = 120 }) == [.weightNotAllowed])
    }

    @Test("A weight above 1,000 kg, a hold above an hour and a start 1RM above 1,000 kg are refused (#891)")
    func sr_01ce7268_ak_zkkg_valuesNobodyReaches() throws {
        #expect(Self.errorCodes(try Self.withSet(0, 1, 1, 0) { $0.weight = 1e19 }) == [.valueTooLarge])
        #expect(Self.errorCodes(try Self.withSet(0, 1, 1, 0) { $0.weight = 1_001 }) == [.valueTooLarge])
        #expect(Self.errorCodes(try Self.withSet(0, 1, 1, 0) { $0.weight = 1_000 }).isEmpty)
        #expect(Self.errorCodes(try Self.withSet(0, 0, 2, 0) { $0.durationSeconds = 1e19 }) == [.valueTooLarge])
        #expect(Self.errorCodes(try Self.withSet(0, 0, 2, 0) { $0.durationSeconds = 3_601 }) == [.valueTooLarge])
        #expect(Self.errorCodes(try Self.withSet(0, 0, 2, 0) { $0.durationSeconds = 3_600 }).isEmpty)

        var plan = try Self.fixture()
        plan.block.startOneRepMaxes?[0].valueKg = 1e19
        #expect(Self.errorCodes(plan) == [.invalidStartOneRepMax])
    }

    @Test("Loaded accessories need a weight ≥ 0; bodyweight + weight may omit it")
    func sr_01ce7268_ak_j0s0_weightRules() throws {
        #expect(Self.errorCodes(try Self.withSet(0, 1, 1, 0) { $0.weight = nil }) == [.weightMissing])
        #expect(Self.errorCodes(try Self.withSet(0, 1, 1, 0) { $0.weight = -5 }) == [.weightNegative])
        #expect(Self.errorCodes(try Self.withSet(0, 1, 1, 0) { $0.weight = 0 }).isEmpty)
        #expect(Self.errorCodes(try Self.withSet(0, 0, 1, 0) { $0.weight = nil }).isEmpty)
    }

    @Test("Plain bodyweight carries no weight")
    func sr_01ce7268_ak_j0s0_bodyweightRule() throws {
        var plan = try Self.fixture()
        plan.weeks[0].days[1].exercises?.append(InterchangePlan.Slot(
            exerciseId: Self.benchRowID, sets: [.init(reps: 15, rpe: 8, weight: 10)]
        ))
        #expect(Self.errorCodes(plan) == [.weightNotAllowed])
        plan.weeks[0].days[1].exercises?[2].sets[0].weight = 0
        #expect(Self.errorCodes(plan).isEmpty)
    }

    @Test("Timed sets: a positive duration, no reps, no AMRAP")
    func sr_01ce7268_ak_fh3z_timeRules() throws {
        #expect(Self.errorCodes(try Self.withSet(0, 0, 2, 0) { $0.durationSeconds = nil }) == [.durationMissing])
        #expect(Self.errorCodes(try Self.withSet(0, 0, 2, 0) { $0.durationSeconds = 0 }) == [.durationMissing])
        #expect(Self.errorCodes(try Self.withSet(0, 0, 2, 0) { $0.reps = 5 }) == [.repsNotAllowed])
        #expect(Self.errorCodes(try Self.withSet(0, 0, 2, 0) { $0.reps = 0 }).isEmpty)
        #expect(Self.errorCodes(try Self.withSet(0, 0, 2, 0) { $0.isAMRAP = true }) == [.amrapOnTime])
        #expect(Self.errorCodes(try Self.withSet(0, 0, 0, 0) { $0.durationSeconds = 30 }) == [.durationNotAllowed])
    }

    @Test("All findings are collected in one pass")
    func sr_6485ed39_ak_cn8t_collectsEverything() throws {
        var plan = try Self.withSet(0, 0, 0, 0) { $0.rpe = 11 }
        plan.block.name = ""
        plan.weeks[2].days[1].exercises?[1].sets[0].weight = nil
        #expect(Self.errorCodes(plan) == [.rpeOutOfRange, .emptyBlockName, .weightMissing])
    }

    // MARK: - Warnings

    @Test("Stale export, start in the past, missing start 1RM, empty day")
    func sr_6485ed39_ak_cn8t_warnings() throws {
        var library = Self.library
        library.lastLoggedSetAt = Date(timeIntervalSince1970: 1_795_900_000) // 2026-11-28
        #expect(Self.warningCodes(try Self.fixture(), library: library) == [.staleExport])

        let late = Self.validate(try Self.fixture(), now: Date(timeIntervalSince1970: 1_797_000_000))
        #expect(late.warnings.map(\.code) == [.startInPast])
        #expect(late.validatedPlan != nil)

        var plan = try Self.fixture()
        plan.block.startOneRepMaxes = nil
        // Squat (planned directly) and the variation's base (Squat), which has a Settings 1RM —
        // one warning per lift.
        let fallback = Self.validate(plan)
        #expect(fallback.errors.isEmpty)
        #expect(fallback.warnings.map(\.code) == [.missingStartOneRepMax])

        plan = try Self.fixture()
        plan.weeks[0].days[1].exercises = []
        #expect(Self.warningCodes(plan) == [.emptyDay])
        #expect(Self.validate(plan).validatedPlan != nil)
    }

    @Test("The error report lists errors, then warnings")
    func sr_6485ed39_ak_cn8t_report() {
        let text = InterchangePlanIssue.report(
            errors: [.error(.noSets, path: "W1 › 2026-12-07 › Squat", "The exercise has no sets.")],
            warnings: [.warning(.startInPast, path: "", "The block starts in the past (2026-12-07).")]
        )
        #expect(text.contains("Errors:\n- W1 › 2026-12-07 › Squat: The exercise has no sets."))
        #expect(text.contains("Warnings:\n- The block starts in the past (2026-12-07)."))
    }

    @Test("Folder scan accepts .capyplan and .capyplan.json only")
    func sr_6485ed39_ak_tqqj_fileNames() {
        #expect(InterchangePlan.isPlanFileName("winter.capyplan"))
        #expect(InterchangePlan.isPlanFileName("Winter.CAPYPLAN.json"))
        #expect(!InterchangePlan.isPlanFileName("capybara-export.json"))
        #expect(!InterchangePlan.isPlanFileName(".winter.capyplan.icloud"))
        #expect(!InterchangePlan.isPlanFileName(".capyplan"))
    }
}
