import Testing
import Foundation
@testable import CapybaraTraining

/// Issue #1146: a focus may begin on a later day (`focus.from`), e.g. the first day of the block it
/// was written for. Until then the focus before it stays in force.
@Suite("AthleteFocus start day")
@MainActor
struct AthleteFocusStartTests {
    static var calendar: Calendar { AthleteFocusTests.calendar }
    static var now: Date { AthleteFocusTests.now }

    static func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)) ?? now
    }

    static func focus(_ note: String, from: Date? = nil) -> AthleteFocus {
        AthleteFocus(
            note: note, from: from,
            lifts: [.init(exerciseId: AthleteFocusTests.bench, stance: .build, floor: 100)]
        )
    }

    static func version(_ note: String, applied offset: Int, from: Date? = nil) -> AthleteFocusHistory.Version {
        .init(
            appliedAt: day(offset).addingTimeInterval(12 * 3_600), createdBy: "Claude", focus: focus(note, from: from)
        )
    }

    @Test func sr_1bb88f9c_ak_g9dm_theFocusInForceStaysShownWithTheNextOnesStart() throws {
        let history = AthleteFocusHistory(versions: [
            Self.version("Maintain", applied: -60),
            Self.version("Build", applied: -1, from: Self.day(10))
        ])
        let shown = try #require(history.display(on: Self.now, calendar: Self.calendar))
        #expect(shown.version.focus.note == "Maintain")
        #expect(shown.startsOn == nil)
        #expect(shown.nextStartsOn == Self.day(10))
        // On its start day the new focus takes over, with nothing waiting.
        let later = try #require(history.display(on: Self.day(10).addingTimeInterval(60), calendar: Self.calendar))
        #expect(later.version.focus.note == "Build")
        #expect(later.startsOn == nil)
        #expect(later.nextStartsOn == nil)
        #expect(history.current?.focus.note == "Build")
    }

    @Test func sr_1bb88f9c_ak_tv4y_withoutAFocusInForceTheWaitingOneIsShownWithItsStart() throws {
        let history = AthleteFocusHistory(versions: [Self.version("Build", applied: -1, from: Self.day(10))])
        #expect(history.inForce(on: Self.now, calendar: Self.calendar) == nil)
        let shown = try #require(history.display(on: Self.now, calendar: Self.calendar))
        #expect(shown.version.focus.note == "Build")
        #expect(shown.startsOn == Self.day(10))
        #expect(shown.nextStartsOn == nil)
        #expect(AthleteFocusHistory().display(on: Self.now, calendar: Self.calendar) == nil)
    }

    @Test func sr_1bb88f9c_ak_p6mr_aReplacedWaitingFocusNeverComesIntoForce() {
        let history = AthleteFocusHistory(versions: [
            Self.version("Maintain", applied: -60),
            Self.version("Build from the 4th", applied: -2, from: Self.day(10)),
            Self.version("Build from the 14th", applied: -1, from: Self.day(20))
        ])
        #expect(history.inForce(on: Self.day(12), calendar: Self.calendar)?.focus.note == "Maintain")
        #expect(history.upcoming(on: Self.day(12), calendar: Self.calendar)?.focus.note == "Build from the 14th")
        #expect(history.inForce(on: Self.day(21), calendar: Self.calendar)?.focus.note == "Build from the 14th")
        // A newer focus without a start day applies at once and replaces the waiting one.
        let atOnce = AthleteFocusHistory(versions: [
            Self.version("Build from the 4th", applied: -2, from: Self.day(10)),
            Self.version("Now", applied: -1)
        ])
        #expect(atOnce.inForce(on: Self.day(12), calendar: Self.calendar)?.focus.note == "Now")
        #expect(atOnce.upcoming(on: Self.now, calendar: Self.calendar) == nil)
        // A focus begun before a newer one was applied stays the one in force before it.
        let begun = AthleteFocusHistory(versions: [
            Self.version("Since the 1st", applied: -10, from: Self.day(-5)),
            Self.version("Later", applied: -1, from: Self.day(10))
        ])
        #expect(begun.inForce(on: Self.now, calendar: Self.calendar)?.focus.note == "Since the 1st")
    }

    @Test func sr_1bb88f9c_ak_p6mr_aFocusWithoutStartDayAppliesAtOnceEvenWithTheClockSetBack() {
        // `applying` stamps a version after the one it replaces, so with the clock set back its
        // appliedAt can lie after now; it still applies at once.
        let history = AthleteFocusHistory(versions: [Self.version("Old", applied: 5)])
            .applying(Self.focus("New"), createdBy: "Claude", at: Self.now)
        #expect(history.inForce(on: Self.now, calendar: Self.calendar)?.focus.note == "New")
    }

    @Test func sr_1bb88f9c_ak_g1t6_anEntryWithoutSinceCountsFromTheStartDay() throws {
        let limited = AthleteFocus(
            from: Self.day(10),
            lifts: [
                .init(exerciseId: AthleteFocusTests.squat, stance: .limited, note: "Back"),
                .init(exerciseId: AthleteFocusTests.bench, stance: .limited, note: "Shoulder", since: Self.day(-3))
            ]
        )
        let standing = FocusStanding.standing(
            focus: limited, appliedAt: Self.now, liftSamples: [:], rides: [], weeks: [],
            now: Self.now, calendar: Self.calendar
        )
        let squat = try #require(standing.items.first { $0.subject == .lift(AthleteFocusTests.squat) })
        let bench = try #require(standing.items.first { $0.subject == .lift(AthleteFocusTests.bench) })
        #expect(squat.since == Self.day(10))
        #expect(bench.since == Self.day(-3))
        let without = FocusStanding.standing(
            focus: Self.focus("At once"), appliedAt: Self.now, liftSamples: [:], rides: [], weeks: [],
            now: Self.now, calendar: Self.calendar
        )
        #expect(without.items.first?.since == Self.now)
    }

    @Test func sr_1bb88f9c_ak_by50_aStartDayInThePastWarnsAndStaysValid() {
        let past = AthleteFocusTests.validate(Self.focus("Build", from: Self.day(-3)))
        #expect(past.validatedFocus != nil)
        #expect(AthleteFocusTests.codes(past.warnings).contains(.focusStartInPast))
        let today = AthleteFocusTests.validate(Self.focus("Build", from: Self.day(0)))
        #expect(!AthleteFocusTests.codes(today.warnings).contains(.focusStartInPast))
        let ahead = AthleteFocusTests.validate(
            Self.focus("Build", from: Self.day(10)), current: Self.focus("Build", from: Self.day(5))
        )
        #expect(ahead.validatedFocus?.startChanged == true)
        #expect(!AthleteFocusTests.codes(ahead.warnings).contains(.focusUnchanged))
    }

    @Test func sr_1bb88f9c_ak_z9kd_theExportCarriesTheStartDayAndTheFocusInForce() throws {
        let old = Self.version("Maintain", applied: -60)
        let new = Self.version("Build", applied: -1, from: Self.day(10))
        let section = InterchangeFocusSection.make(
            current: new, inForce: old, mainLifts: [(AthleteFocusTests.bench, "Bench Press")], liftSamples: [:],
            rides: [], weeks: [], now: Self.now, calendar: Self.calendar
        )
        #expect(section.current?.focus.from == Self.day(10))
        #expect(section.inForce?.focus.note == "Maintain")
        let data = try InterchangeExportEncoder.makeEncoder().encode(section)
        let decoded = try InterchangeExportEncoder.makeDecoder().decode(InterchangeFocusSection.self, from: data)
        #expect(decoded == section)
        // Once the newest focus is the one in force, the section carries it only once.
        let same = InterchangeFocusSection.make(
            current: new, inForce: new, mainLifts: [(AthleteFocusTests.bench, "Bench Press")], liftSamples: [:],
            rides: [], weeks: [], now: Self.now, calendar: Self.calendar
        )
        #expect(same.inForce == nil)
    }

    @Test func sr_03d323eb_ak_rwv0_aFocusFileWithStartDayDecodesAndAStoredHistoryWithoutOneStillReads() throws {
        let json = """
        {
          "format": "capybara.plan", "formatVersion": 1, "kind": "focus",
          "focus": { "from": "2027-01-04T00:00:00.000+01:00",
            "lifts": [ { "exerciseId": "\(AthleteFocusTests.bench.uuidString)", "stance": "build" } ] }
        }
        """
        let plan = try InterchangeFocusPlan.decode(Data(json.utf8)).get()
        let from = try #require(plan.focus.from)
        let parts = Self.calendar.dateComponents([.year, .month, .day], from: from)
        #expect(parts == DateComponents(year: 2027, month: 1, day: 4))
        // A history stored before #1146 has no `from` and reads unchanged; one with it round-trips.
        let stored = AthleteFocusHistory(versions: [Self.version("Maintain", applied: -60)])
        let data = try JSONEncoder().encode(stored)
        #expect(!String(decoding: data, as: UTF8.self).contains("\"from\""))
        #expect(try JSONDecoder().decode(AthleteFocusHistory.self, from: data) == stored)
        let withStart = AthleteFocusHistory(versions: [Self.version("Build", applied: -1, from: Self.day(10))])
        let roundTrip = try JSONDecoder().decode(AthleteFocusHistory.self, from: JSONEncoder().encode(withStart))
        #expect(roundTrip.current?.focus.from == Self.day(10))
    }
}
