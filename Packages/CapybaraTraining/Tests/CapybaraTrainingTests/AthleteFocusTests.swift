import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #658: the athlete's focus — the file Claude writes, its validation and import, where the
/// athlete stands against it, and the hints a block plan gets.
@Suite("AthleteFocus")
@MainActor
struct AthleteFocusTests {

    // MARK: - Fixture

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(secondsFromGMT: 3_600) ?? .gmt
        return calendar
    }()

    /// Wednesday 2026-11-25 12:00 at +01:00.
    static let now = Date(timeIntervalSince1970: 1_795_604_400)

    static func daysAgo(_ days: Int) -> Date {
        now.addingTimeInterval(-Double(days) * 86_400)
    }

    static let squat = UUID()
    static let bench = UUID()
    static let pausedSquat = UUID()
    static let pullUp = UUID()

    static let library = InterchangePlanLibrary(
        exercises: [
            .init(id: squat, name: "Squat", kind: .mainLift, target: .reps, load: .loaded),
            .init(id: bench, name: "Bench Press", kind: .mainLift, target: .reps, load: .loaded),
            .init(
                id: pausedSquat, name: "Paused Squat", kind: .variation, target: .reps, load: .loaded,
                oneRepMaxBaseExerciseId: squat, oneRepMaxFactor: 0.85
            ),
            .init(id: pullUp, name: "Pull-Up", kind: .accessory, target: .reps, load: .bodyweightPlus)
        ],
        categoryNames: [], lastLoggedSetAt: nil
    )

    static let kneeFocus = AthleteFocus(
        note: "Knee first, bike steady",
        lifts: [
            .init(exerciseId: squat, stance: .limited, note: "Knee", since: daysAgo(10)),
            .init(exerciseId: bench, stance: .build, goal: .init(value: 115, by: now.addingTimeInterval(120 * 86_400)), floor: 100)
        ],
        ride: .init(stance: .build, goal: .init(value: 230), floor: 190),
        weekly: [.init(measure: .rideHours, minimum: 3), .init(measure: .strengthSessions, minimum: 2)]
    )

    static func codes(_ issues: [InterchangePlanIssue]) -> [InterchangePlanIssue.Code] {
        issues.map(\.code)
    }

    static func validate(_ focus: AthleteFocus, current: AthleteFocus? = nil) -> InterchangeFocusValidation {
        InterchangeFocusValidator.validate(
            InterchangeFocusPlan(createdBy: "Claude", focus: focus), library: library, current: current,
            now: now, calendar: calendar
        )
    }

    // MARK: - File

    @Test func sr_03d323eb_ak_rwv0_decodesTheDocumentedShape() throws {
        let json = """
        {
          "format": "capybara.plan", "formatVersion": 1, "kind": "focus", "createdBy": "Claude",
          "focus": {
            "note": "Knee first",
            "lifts": [
              { "exerciseId": "\(Self.squat.uuidString)", "stance": "limited", "note": "Knee",
                "since": "2026-11-15T00:00:00.000+01:00" },
              { "exerciseId": "\(Self.bench.uuidString)", "stance": "build",
                "goal": { "value": 115, "by": "2027-03-31T00:00:00.000+01:00" }, "floor": 100 }
            ],
            "ride": { "stance": "build", "goal": { "value": 230 } },
            "weekly": [ { "measure": "rideHours", "minimum": 3 } ]
          }
        }
        """
        let plan = try InterchangeFocusPlan.decode(Data(json.utf8)).get()
        #expect(plan.focus.lifts.count == 2)
        #expect(plan.focus.lifts[0].stance == .limited)
        #expect(plan.focus.lifts[1].goal?.value == 115)
        #expect(plan.focus.ride?.goal?.by == nil)
        #expect(plan.focus.weekly == [.init(measure: .rideHours, minimum: 3)])
        #expect(InterchangePlanKind.detect(Data(json.utf8)) == .focus)
    }

    @Test func sr_03d323eb_ak_rwv0_unknownStanceIsASchemaError() {
        let json = """
        { "format": "capybara.plan", "formatVersion": 1, "kind": "focus",
          "focus": { "ride": { "stance": "crush" } } }
        """
        let validation = InterchangeFocusValidator.validate(
            data: Data(json.utf8), library: Self.library, current: nil, now: Self.now, calendar: Self.calendar
        )
        #expect(Self.codes(validation.errors) == [.invalidSchema])
    }

    // MARK: - Validation

    @Test func sr_03d323eb_ak_vm27_validFocusListsOldAndNew() throws {
        let previous = AthleteFocus(lifts: [.init(exerciseId: Self.squat, stance: .build)], weekly: [
            .init(measure: .rideSessions, minimum: 2)
        ])
        let validated = try #require(Self.validate(Self.kneeFocus, current: previous).validatedFocus)
        #expect(validated.warnings.isEmpty)
        #expect(validated.entries.map(\.subject) == [.lift(Self.squat), .lift(Self.bench), .ride])
        #expect(validated.entries[0].old?.stance == .build)
        #expect(validated.entries[0].new?.stance == .limited)
        #expect(validated.entries[1].old == nil)
        #expect(validated.weekly.map(\.measure) == [.rideHours, .rideSessions, .strengthSessions])
        #expect(validated.weekly[1].new == nil)
        #expect(validated.noteChanged)
    }

    @Test func sr_03d323eb_ak_vm27_droppedLiftShowsAsRemoved() throws {
        let previous = AthleteFocus(lifts: [.init(exerciseId: Self.bench, stance: .maintain)])
        let focus = AthleteFocus(ride: .init(stance: .build))
        let validated = try #require(Self.validate(focus, current: previous).validatedFocus)
        #expect(validated.entries.map(\.subject) == [.lift(Self.bench), .ride])
        #expect(validated.entries[0].new == nil)
    }

    @Test func sr_03d323eb_ak_rwv0_rejections() {
        #expect(Self.codes(Self.validate(AthleteFocus()).errors) == [.focusEmpty])
        #expect(Self.codes(Self.validate(AthleteFocus(lifts: [.init(exerciseId: UUID(), stance: .build)])).errors)
            == [.focusUnknownLift])
        #expect(Self.codes(Self.validate(AthleteFocus(lifts: [.init(exerciseId: Self.pausedSquat, stance: .build)])).errors)
            == [.focusNotMainLift])
        let twice = AthleteFocus(lifts: [
            .init(exerciseId: Self.squat, stance: .build), .init(exerciseId: Self.squat, stance: .maintain)
        ])
        #expect(Self.codes(Self.validate(twice).errors) == [.focusDuplicateLift])
        let floorAboveGoal = AthleteFocus(lifts: [
            .init(exerciseId: Self.squat, stance: .build, goal: .init(value: 150), floor: 160)
        ])
        #expect(Self.codes(Self.validate(floorAboveGoal).errors) == [.focusInvalidValue])
        #expect(Self.codes(Self.validate(AthleteFocus(ride: .init(stance: .build, goal: .init(value: 5)))).errors)
            == [.focusInvalidValue])
        let weekly = AthleteFocus(weekly: [
            .init(measure: .rideHours, minimum: 3), .init(measure: .rideHours, minimum: 0)
        ])
        #expect(Self.codes(Self.validate(weekly).errors) == [.focusDuplicateWeeklyGoal, .focusInvalidValue])
    }

    @Test func sr_03d323eb_ak_rwv0_otherAthletesFocusIsRejected() {
        let library = InterchangePlanLibrary(
            exercises: Self.library.exercises, categoryNames: [], lastLoggedSetAt: nil,
            athlete: InterchangeAthlete(id: UUID(), name: "Anna", isCoached: true)
        )
        let validation = InterchangeFocusValidator.validate(
            InterchangeFocusPlan(focus: AthleteFocus(ride: .init(stance: .build))), library: library, current: nil,
            now: Self.now, calendar: Self.calendar
        )
        #expect(Self.codes(validation.errors) == [.athleteMissing])
    }

    @Test func sr_03d323eb_ak_rwv0_warnings() throws {
        let focus = AthleteFocus(lifts: [
            .init(exerciseId: Self.squat, stance: .limited),
            .init(exerciseId: Self.bench, stance: .build, goal: .init(value: 110, by: Self.daysAgo(3)))
        ])
        let validated = try #require(Self.validate(focus).validatedFocus)
        #expect(Set(Self.codes(validated.warnings)) == [.focusLimitedWithoutNote, .focusGoalDateInPast])
        let same = try #require(Self.validate(Self.kneeFocus, current: Self.kneeFocus).validatedFocus)
        #expect(Self.codes(same.warnings) == [.focusUnchanged])
    }

    // MARK: - History and import

    @Test func sr_03d323eb_ak_ky8w_applyingKeepsOlderVersionsInOrder() {
        let first = AthleteFocusHistory().applying(Self.kneeFocus, createdBy: "Claude", at: Self.now)
        // A clock set back still sorts the new version last.
        let second = first.applying(AthleteFocus(ride: .init(stance: .maintain)), createdBy: nil, at: Self.daysAgo(1))
        #expect(second.versions.count == 2)
        #expect(second.current?.focus.ride?.stance == .maintain)
        #expect(second.versions[0].focus == Self.kneeFocus)
        #expect((second.current?.appliedAt ?? .distantPast) > Self.now)
    }

    @Test func sr_03d323eb_ak_ky8w_importStoresTheFocusAndNothingElse() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        context.insert(profile)
        let squat = Exercise()
        squat.name = "Squat"
        squat.kind = .mainLift
        squat.profile = profile
        context.insert(squat)
        try context.save()

        let library = try InterchangeFocusImporter.library(for: profile, context: context)
        let focus = AthleteFocus(lifts: [.init(exerciseId: squat.id, stance: .limited, note: "Knee")])
        let validated = try #require(InterchangeFocusValidator.validate(
            InterchangeFocusPlan(createdBy: "Claude", focus: focus), library: library, current: nil,
            now: Self.now, calendar: Self.calendar
        ).validatedFocus)
        try InterchangeFocusImporter.apply(validated, profileID: profile.id, container: container, now: Self.now)

        let reread = try #require(try ModelContext(container).fetch(FetchDescriptor<AthleteProfile>()).first)
        #expect(reread.currentFocus?.focus == focus)
        #expect(reread.currentFocus?.createdBy == "Claude")
        #expect(reread.focusHistory.versions.count == 1)
        #expect(try ModelContext(container).fetch(FetchDescriptor<TrainingBlock>()).isEmpty)
        // Issue #692: the profile the main context held before the import shows the focus too.
        #expect(profile.currentFocus?.focus == focus)
    }

    @Test func sr_03d323eb_ak_ky8w_importNeverOverwritesAnUnreadableHistory() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        profile.focusHistoryData = Data([1, 2, 3])
        context.insert(profile)
        try context.save()
        let validated = try #require(InterchangeFocusValidator.validate(
            InterchangeFocusPlan(focus: AthleteFocus(ride: .init(stance: .build))),
            library: InterchangePlanLibrary(exercises: [], categoryNames: [], lastLoggedSetAt: nil),
            current: nil, now: Self.now, calendar: Self.calendar
        ).validatedFocus)
        #expect(throws: InterchangeFocusImporter.ImportError.unreadableHistory) {
            try InterchangeFocusImporter.apply(validated, profileID: profile.id, container: container, now: Self.now)
        }
        let reread = try #require(try ModelContext(container).fetch(FetchDescriptor<AthleteProfile>()).first)
        #expect(reread.focusHistoryData == Data([1, 2, 3]))
    }

    // MARK: - Standing

    @Test func sr_f1b0eb3e_ak_p5qn_nowIsTheBestOfTheLastSixWeeks() throws {
        let samples: [UUID: [ProgressTrend.Sample]] = [
            Self.bench: [
                .init(date: Self.daysAgo(200), value: 112),
                .init(date: Self.daysAgo(30), value: 104),
                .init(date: Self.daysAgo(5), value: 101)
            ],
            Self.squat: [.init(date: Self.daysAgo(90), value: 148)]
        ]
        let standing = FocusStanding.standing(
            focus: Self.kneeFocus, appliedAt: Self.daysAgo(1), liftSamples: samples, rides: [], weeks: [],
            now: Self.now, calendar: Self.calendar
        )
        let squat = try #require(standing.items.first { $0.subject == .lift(Self.squat) })
        #expect(squat.current?.value == 148)
        #expect(!squat.currentIsRecent)
        #expect(squat.isLimited)
        #expect(squat.since == Self.daysAgo(10))
        let bench = try #require(standing.items.first { $0.subject == .lift(Self.bench) })
        #expect(bench.current?.value == 104)
        #expect(bench.currentIsRecent)
        #expect(bench.best == .init(value: 112, date: Self.daysAgo(200)))
        #expect(bench.toGoal == 11)
        #expect(!bench.isBelowFloor)
    }

    @Test func sr_f1b0eb3e_ak_p5qn_nowOfALiftIsItsRunningEstimate() throws {
        let samples: [UUID: [ProgressTrend.Sample]] = [
            Self.bench: [.init(date: Self.daysAgo(200), value: 112), .init(date: Self.daysAgo(30), value: 104)]
        ]
        let estimates = [
            Self.bench: FocusStanding.Estimate(value: 102.44, band: 3.14, sessions: 4, lastMeasured: Self.daysAgo(5))
        ]
        let standing = FocusStanding.standing(
            focus: Self.kneeFocus, appliedAt: Self.daysAgo(1), liftSamples: samples, liftEstimates: estimates,
            rides: [], weeks: [], now: Self.now, calendar: Self.calendar
        )
        let bench = try #require(standing.items.first { $0.subject == .lift(Self.bench) })
        #expect(bench.current == .init(value: 102.44, date: Self.daysAgo(5)))
        #expect(bench.currentIsRecent)
        #expect(bench.currentBand == 3.14)
        #expect(bench.currentSessions == 4)
        #expect(bench.recent?.value == 104)
        #expect(bench.best?.value == 112)
        // A lift without an estimate keeps the old rule, and has no spread.
        let squat = try #require(standing.items.first { $0.subject == .lift(Self.squat) })
        #expect(squat.current == nil)
        #expect(squat.currentBand == nil)

        // The context file carries it, and the extension rebuilds the same standing from it.
        let version = AthleteFocusHistory.Version(appliedAt: Self.daysAgo(1), createdBy: "Claude", focus: Self.kneeFocus)
        let section = InterchangeFocusSection.make(
            current: version, mainLifts: [(Self.squat, "Squat"), (Self.bench, "Bench Press")],
            liftSamples: samples, liftEstimates: estimates, rides: [], weeks: [],
            now: Self.now, calendar: Self.calendar
        )
        let entry = section.standing[1]
        #expect(entry.now == 102.4)
        #expect(entry.nowBand == 3.1)
        #expect(entry.nowSessions == 4)
        #expect(entry.nowDate == Self.daysAgo(5))
        #expect(entry.recent == 104)
        #expect(section.standing[0].nowBand == nil)
        let data = try InterchangeExportEncoder.makeEncoder().encode(section)
        let decoded = try InterchangeExportEncoder.makeDecoder().decode(InterchangeFocusSection.self, from: data)
        let rebuilt = try #require(decoded.standingAgainstFocus(now: Self.now, calendar: Self.calendar))
        let again = try #require(rebuilt.items.first { $0.subject == .lift(Self.bench) })
        #expect(again.current?.value == 102.4)
        #expect(again.currentBand == 3.1)
        #expect(again.recent?.value == 104)
        #expect(again.best?.value == 112)
    }

    @Test func sr_f1b0eb3e_ak_p5qn_bestOfALiftIsTheEstimatesHighestState() throws {
        // Issue #745: the day values reach 112, the estimate never got above 106.
        let samples: [UUID: [ProgressTrend.Sample]] = [
            Self.bench: [.init(date: Self.daysAgo(200), value: 112), .init(date: Self.daysAgo(30), value: 104)]
        ]
        let estimateBest = FocusStanding.Mark(value: 106.04, date: Self.daysAgo(190))
        let estimates = [
            Self.bench: FocusStanding.Estimate(
                value: 102.44, band: 3.14, sessions: 4, lastMeasured: Self.daysAgo(5), best: estimateBest
            )
        ]
        let standing = FocusStanding.standing(
            focus: Self.kneeFocus, appliedAt: Self.daysAgo(1), liftSamples: samples, liftEstimates: estimates,
            rides: [], weeks: [], now: Self.now, calendar: Self.calendar
        )
        let bench = try #require(standing.items.first { $0.subject == .lift(Self.bench) })
        #expect(bench.best == estimateBest)
        #expect(bench.recent?.value == 104)

        // The context file carries it, and the extension rebuilds the same best from it.
        let version = AthleteFocusHistory.Version(appliedAt: Self.daysAgo(1), createdBy: "Claude", focus: Self.kneeFocus)
        let section = InterchangeFocusSection.make(
            current: version, mainLifts: [(Self.squat, "Squat"), (Self.bench, "Bench Press")],
            liftSamples: samples, liftEstimates: estimates, rides: [], weeks: [],
            now: Self.now, calendar: Self.calendar
        )
        #expect(section.standing[1].best == 106)
        #expect(section.standing[1].bestDate == Self.daysAgo(190))
        let data = try InterchangeExportEncoder.makeEncoder().encode(section)
        let decoded = try InterchangeExportEncoder.makeDecoder().decode(InterchangeFocusSection.self, from: data)
        let rebuilt = try #require(decoded.standingAgainstFocus(now: Self.now, calendar: Self.calendar))
        let again = try #require(rebuilt.items.first { $0.subject == .lift(Self.bench) })
        #expect(again.best?.value == 106)
        #expect(again.recent?.value == 104)

        // The highest state wins, the earliest of equal ones; a state after now doesn't count.
        func state(_ days: Int, _ kilograms: Double) -> OneRepMaxEstimate.State {
            .init(date: Self.daysAgo(days), kilograms: kilograms, relativeDeviation: 0.02, dayReading: kilograms)
        }
        let best = FocusStanding.Estimate.highest(
            of: [state(30, 101), state(20, 103), state(10, 103), state(5, 102), state(-3, 110)],
            now: Self.now, calendar: Self.calendar
        )
        #expect(best == .init(value: 103, date: Self.daysAgo(20)))
        #expect(FocusStanding.Estimate.highest(of: [state(-3, 110)], now: Self.now, calendar: Self.calendar) == nil)
    }

    @Test func sr_f1b0eb3e_ak_p5qn_anEstimateWithoutRecentSessionsIsNotRecent() throws {
        let estimates = [
            Self.bench: FocusStanding.Estimate(value: 100, band: 6, sessions: 0, lastMeasured: Self.daysAgo(80))
        ]
        let standing = FocusStanding.standing(
            focus: Self.kneeFocus, appliedAt: Self.now, liftSamples: [:], liftEstimates: estimates,
            rides: [], weeks: [], now: Self.now, calendar: Self.calendar
        )
        let bench = try #require(standing.items.first { $0.subject == .lift(Self.bench) })
        #expect(bench.current?.date == Self.daysAgo(80))
        #expect(!bench.currentIsRecent)
    }

    @Test func sr_f1b0eb3e_ak_f940_barScaleCoversEveryValue() throws {
        let focus = AthleteFocus(lifts: [
            .init(exerciseId: Self.bench, stance: .build, goal: .init(value: 115), floor: 100)
        ])
        let standing = FocusStanding.standing(
            focus: focus, appliedAt: Self.now,
            liftSamples: [Self.bench: [.init(date: Self.daysAgo(3), value: 108), .init(date: Self.daysAgo(300), value: 112)]],
            rides: [], weeks: [], now: Self.now, calendar: Self.calendar
        )
        let item = try #require(standing.items.first)
        let scale = try #require(item.scale)
        #expect(scale.lowerBound < 100 && scale.upperBound > 115)
        #expect(item.position(of: 100) < item.position(of: 108))
        #expect(item.position(of: 108) < item.position(of: 115))
        #expect(item.position(of: 1_000) == 1)
    }

    @Test func sr_f1b0eb3e_ak_f940_limitedEntryIsNeverBelowItsFloor() throws {
        let focus = AthleteFocus(lifts: [.init(exerciseId: Self.squat, stance: .limited, note: "Knee", floor: 160)])
        let standing = FocusStanding.standing(
            focus: focus, appliedAt: Self.now,
            liftSamples: [Self.squat: [.init(date: Self.daysAgo(3), value: 120)]], rides: [], weeks: [],
            now: Self.now, calendar: Self.calendar
        )
        let item = try #require(standing.items.first)
        #expect(!item.isBelowFloor)
        #expect(item.since == Self.now)
    }

    @Test func sr_f1b0eb3e_ak_vgwt_rideUsesTheTwentyMinuteBests() throws {
        let rides = [
            FocusStanding.RideMark(date: Self.daysAgo(400), twentyMinutes: 221),
            FocusStanding.RideMark(date: Self.daysAgo(20), twentyMinutes: 180),
            FocusStanding.RideMark(date: Self.daysAgo(2), twentyMinutes: 175)
        ]
        let standing = FocusStanding.standing(
            focus: Self.kneeFocus, appliedAt: Self.now, liftSamples: [:], rides: rides, weeks: [],
            now: Self.now, calendar: Self.calendar
        )
        let ride = try #require(standing.items.last)
        #expect(ride.subject == .ride)
        #expect(ride.current?.value == 180)
        #expect(ride.best?.value == 221)
        #expect(ride.isBelowFloor)
    }

    @Test func sr_f1b0eb3e_ak_vgwt_rideNowIsTheFTPEstimateOnceTheHeartRatePlacesIt() throws {
        // Issue #748: the best 20 minutes of six weeks are 180 W, the estimate says 203 W ± 9 W.
        let rides = [
            FocusStanding.RideMark(date: Self.daysAgo(400), twentyMinutes: 221),
            FocusStanding.RideMark(date: Self.daysAgo(20), twentyMinutes: 180)
        ]
        let fromHeartRate = ThresholdEstimate.FromHeartRate(
            watts: 203.2, band: 9.1, rides: 7, thresholdHeartRate: 165
        )
        let current = ThresholdEstimate.Current(
            watts: 203, low: 194, high: 212, floorWatts: 171, fromHeartRate: fromHeartRate
        )
        let estimate = try #require(FocusStanding.RideEstimate(current, lastRide: Self.daysAgo(2)))
        #expect(abs(estimate.value - 203 / 0.95) < 1e-9)
        #expect(abs(estimate.band - 9 / 0.95) < 1e-9)
        #expect(estimate.sessions == 7)
        #expect(estimate.date == Self.daysAgo(2))
        #expect(estimate.isRecent)
        // The floor alone is only what was ridden; no ride with a segment, no date.
        let floorOnly = ThresholdEstimate.Current(watts: 171, low: 171, high: 171, floorWatts: 171)
        #expect(FocusStanding.RideEstimate(floorOnly, lastRide: Self.daysAgo(2)) == nil)
        #expect(FocusStanding.RideEstimate(current, lastRide: nil) == nil)
        // Carried over a gap: dated to its day, not recent.
        var carried = current
        carried.carriedFrom = Self.daysAgo(70)
        let old = try #require(FocusStanding.RideEstimate(carried, lastRide: Self.daysAgo(70)))
        #expect(old.date == Self.daysAgo(70) && !old.isRecent)

        let standing = FocusStanding.standing(
            focus: Self.kneeFocus, appliedAt: Self.now, liftSamples: [:], rides: rides, rideEstimate: estimate,
            weeks: [], now: Self.now, calendar: Self.calendar
        )
        let ride = try #require(standing.items.last)
        #expect(ride.current == .init(value: 203 / 0.95, date: Self.daysAgo(2)))
        #expect(ride.currentBand == estimate.band)
        #expect(ride.currentSessions == 7)
        #expect(ride.recent?.value == 180)
        #expect(ride.best?.value == 221)
        #expect(!ride.isBelowFloor)

        // The context file carries it, and the extension rebuilds the same bike from it.
        let version = AthleteFocusHistory.Version(appliedAt: Self.daysAgo(1), createdBy: "Claude", focus: Self.kneeFocus)
        let section = InterchangeFocusSection.make(
            current: version, mainLifts: [(Self.squat, "Squat")], liftSamples: [:], rides: rides,
            rideEstimate: estimate, weeks: [], now: Self.now, calendar: Self.calendar
        )
        let entry = try #require(section.standing.last)
        #expect(entry.name == "Bike")
        #expect(entry.now == 213.7)
        #expect(entry.nowBand == 9.5)
        #expect(entry.nowSessions == 7)
        #expect(entry.nowDate == Self.daysAgo(2))
        #expect(entry.nowRecent == true)
        #expect(entry.recent == 180)
        #expect(entry.best == 221)
        let data = try InterchangeExportEncoder.makeEncoder().encode(section)
        let decoded = try InterchangeExportEncoder.makeDecoder().decode(InterchangeFocusSection.self, from: data)
        let rebuilt = try #require(decoded.standingAgainstFocus(now: Self.now, calendar: Self.calendar))
        let again = try #require(rebuilt.items.first { $0.subject == .ride })
        #expect(again.current?.value == 213.7)
        #expect(again.currentBand == 9.5)
        #expect(again.currentSessions == 7)
        #expect(again.currentIsRecent)
        #expect(again.recent?.value == 180)
        #expect(again.best?.value == 221)
    }

    @Test func sr_f1b0eb3e_ak_vgwt_weeklyGoalsOverTwelveWeeks() throws {
        let calendar = Self.calendar
        let current = try #require(calendar.dateInterval(of: .weekOfYear, for: Self.now)?.start)
        func week(_ back: Int) -> Date {
            calendar.date(byAdding: .weekOfYear, value: -back, to: current) ?? current
        }
        let weeks = [
            FocusStanding.WeekCounts(start: week(0), rideSeconds: 3_600, rideSessions: 1, strengthSessions: 2),
            FocusStanding.WeekCounts(start: week(1), rideSeconds: 4 * 3_600, rideSessions: 3, strengthSessions: 1),
            FocusStanding.WeekCounts(start: week(20), rideSeconds: 9 * 3_600, rideSessions: 5, strengthSessions: 3)
        ]
        let standing = FocusStanding.standing(
            focus: Self.kneeFocus, appliedAt: Self.now, liftSamples: [:], rides: [], weeks: weeks,
            now: Self.now, calendar: calendar
        )
        let hours = try #require(standing.weekly.first { $0.goal.measure == .rideHours })
        #expect(hours.weeks.count == FocusStanding.weekCount)
        #expect(hours.weeks.last?.start == current)
        #expect(hours.weeks.last?.state == .open)
        #expect(hours.weeks[10].state == .met)
        #expect(hours.weeks[0].state == .missed)
        #expect(hours.metCount == 1)
        #expect(hours.decidedCount == 11)
        let strength = try #require(standing.weekly.first { $0.goal.measure == .strengthSessions })
        #expect(strength.weeks.last?.state == .met)
        #expect(strength.weeks[10].state == .missed)
    }

    // MARK: - Context file section

    @Test func sr_f1b0eb3e_ak_xgbd_contextSectionCarriesEveryLiftAndRebuildsTheStanding() throws {
        let version = AthleteFocusHistory.Version(appliedAt: Self.daysAgo(1), createdBy: "Claude", focus: Self.kneeFocus)
        let samples: [UUID: [ProgressTrend.Sample]] = [
            Self.bench: [.init(date: Self.daysAgo(200), value: 112), .init(date: Self.daysAgo(5), value: 104.04)],
            Self.squat: [.init(date: Self.daysAgo(90), value: 148)]
        ]
        let rides = [FocusStanding.RideMark(date: Self.daysAgo(3), twentyMinutes: 180)]
        let section = InterchangeFocusSection.make(
            current: version, mainLifts: [(Self.squat, "Squat"), (Self.bench, "Bench Press")],
            liftSamples: samples, rides: rides, weeks: [], now: Self.now, calendar: Self.calendar
        )
        #expect(section.standing.map(\.name) == ["Squat", "Bench Press", "Bike"])
        #expect(section.standing[1].now == 104)
        #expect(section.standing[0].nowRecent == false)
        #expect(section.standing[2].unit == "W")
        #expect(section.weeks.count == FocusStanding.weekCount)

        let data = try InterchangeExportEncoder.makeEncoder().encode(section)
        let decoded = try InterchangeExportEncoder.makeDecoder().decode(InterchangeFocusSection.self, from: data)
        let rebuilt = try #require(decoded.standingAgainstFocus(now: Self.now, calendar: Self.calendar))
        let direct = FocusStanding.standing(
            focus: Self.kneeFocus, appliedAt: version.appliedAt, liftSamples: samples, rides: rides, weeks: [],
            now: Self.now, calendar: Self.calendar
        )
        #expect(rebuilt.items.map(\.current?.value) == [148, 104, 180])
        #expect(rebuilt.items.map(\.best?.value) == direct.items.map { $0.best.map { ($0.value * 10).rounded() / 10 } })
        #expect(rebuilt.weekly.map(\.metCount) == direct.weekly.map(\.metCount))
    }

    @Test func sr_f1b0eb3e_ak_xgbd_contextSectionWithoutRidesOrFocusLeavesTheBikeOut() {
        let section = InterchangeFocusSection.make(
            current: nil, mainLifts: [(Self.squat, "Squat")], liftSamples: [:], rides: [], weeks: [],
            now: Self.now, calendar: Self.calendar
        )
        #expect(section.current == nil)
        #expect(section.standing.map(\.name) == ["Squat"])
        #expect(section.standing[0].now == nil)
        #expect(section.standingAgainstFocus(now: Self.now, calendar: Self.calendar) == nil)
    }

    // MARK: - Block plans against the focus

    static func plan(_ weeks: [InterchangePlan.Week]) -> InterchangePlan {
        InterchangePlan(
            format: InterchangePlan.formatIdentifier, formatVersion: 1, createdAt: nil, createdBy: nil,
            basedOnExportAt: nil, athleteId: nil,
            block: .init(name: "Winter", note: nil, trainingWeekdays: [2, 5], startOneRepMaxes: nil),
            newExercises: nil, rideTemplates: nil, weeks: weeks
        )
    }

    static func strengthDay(_ offset: Int, _ slots: [(UUID, Double)]) -> InterchangePlan.Day {
        InterchangePlan.Day(
            date: now.addingTimeInterval(Double(offset) * 86_400), note: nil, sessionType: nil,
            exercises: slots.map { .init(exerciseId: $0.0, newExerciseKey: nil, note: nil, sets: [.init(reps: 5, rpe: $0.1)]) },
            cycling: nil
        )
    }

    static func rideDay(_ offset: Int, minutes: Int) -> InterchangePlan.Day {
        InterchangePlan.Day(
            date: now.addingTimeInterval(Double(offset) * 86_400), note: nil, sessionType: "cycling", exercises: nil,
            cycling: .init(name: "Endurance", segments: [.init(name: "Z2", seconds: minutes * 60, mode: .free)])
        )
    }

    @Test func sr_1bb35fb1_ak_dpnr_fittingPlanHasNoHints() {
        let plan = Self.plan([
            .init(name: "W1", days: [
                Self.strengthDay(7, [(Self.pausedSquat, 6), (Self.bench, 8)]),
                Self.strengthDay(9, [(Self.bench, 7)]),
                Self.rideDay(8, minutes: 90), Self.rideDay(10, minutes: 90)
            ])
        ])
        #expect(FocusPlanCheck.hints(for: plan, focus: Self.kneeFocus, library: Self.library).isEmpty)
    }

    @Test func sr_1bb35fb1_ak_x35v_hintsForLimitedMissingAndShortWeeks() {
        let plan = Self.plan([
            .init(name: "W1", days: [
                Self.strengthDay(7, [(Self.pausedSquat, 8.5)]),
                Self.rideDay(8, minutes: 60)
            ]),
            .init(name: "W2", days: [Self.strengthDay(14, [(Self.bench, 7)])], deload: true)
        ])
        let hints = FocusPlanCheck.hints(for: plan, focus: Self.kneeFocus, library: Self.library)
        #expect(hints.allSatisfy { $0.severity == .warning })
        #expect(Self.codes(hints) == [.focusLimitedPlannedHeavy, .focusLiftMissing, .focusWeeklyGoalShort, .focusWeeklyGoalShort])
        #expect(hints[1].message.contains("W1"))
        #expect(!hints[1].message.contains("W2"))
        #expect(hints[2].message.contains("W1 1 h on the bike"))
    }

    @Test func sr_1bb35fb1_ak_x35v_libraryRideCountsWithItsTemplateLength() throws {
        let template = try #require(RideLibrary.template(id: RideLibrary.ids().sorted().first ?? ""))
        let day = InterchangePlan.Day(
            date: Self.now, note: nil, sessionType: "cycling", exercises: nil,
            cycling: .init(name: "", segments: [], templateId: template.id)
        )
        let week = InterchangePlan.Week(name: "W1", days: [day])
        #expect(FocusPlanCheck.planned(.rideHours, in: week, templates: []) == Double(template.totalSeconds) / 3_600)
        #expect(FocusPlanCheck.planned(.rideSessions, in: week, templates: []) == 1)
    }
}
