import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #1094: the Ride tab shows the three library rides ridden most often.
@Suite("RideLibraryPicks")
@MainActor
struct RideLibraryPicksTests {

    private static func template(_ id: String, _ name: String, minutes: [Int], basedOn: String? = nil) -> RideTemplate {
        RideTemplate(
            id: id, name: name, category: .custom,
            segments: minutes.map { RideTemplate.Segment("Part", seconds: $0 * 60, mode: .free) },
            basedOn: basedOn
        )
    }

    private static let alpha = template("alpha", "Alpha", minutes: [10, 20])
    private static let bravo = template("bravo", "Bravo", minutes: [10, 30])
    private static let charlie = template("charlie", "Charlie", minutes: [10, 40])
    private static let delta = template("delta", "Delta", minutes: [10, 50])
    private static let echo = template("echo", "Echo", minutes: [10, 60])
    private static let library = [echo, delta, charlie, bravo, alpha]

    private static func day(_ number: Int) -> Date {
        Date(timeIntervalSince1970: Double(number) * 86_400)
    }

    private static func key(_ template: RideTemplate, custom: [RideTemplate] = []) throws -> String {
        try #require(RideHistory.key(of: template, custom: custom))
    }

    /// `count` rides of `template` on day `number`, as the Ride tab counts them.
    private static func rides(
        _ template: RideTemplate, _ count: Int, on number: Int, custom: [RideTemplate] = []
    ) throws -> [(key: String?, riddenAt: Date)] {
        let key: String? = try Self.key(template, custom: custom)
        return (0..<count).map { _ in (key: key, riddenAt: day(number)) }
    }

    @Test("More rides first, on equal rides the one ridden last, then the next")
    func sr_a57a7a_ak_x908_mostRiddenFirst() throws {
        let rides = try Self.rides(Self.delta, 5, on: 1) + Self.rides(Self.bravo, 3, on: 2)
            + Self.rides(Self.charlie, 1, on: 9) + Self.rides(Self.charlie, 2, on: 3)
            + Self.rides(Self.alpha, 1, on: 20)
        let usage = RideLibraryPicks.usage(rides)
        #expect(try usage[Self.key(Self.charlie)] == RideLibraryPicks.Usage(rides: 3, lastRide: Self.day(9)))
        let picks = RideLibraryPicks.mostRidden(Self.library, custom: [], usage: usage)
        #expect(picks.map(\.id) == ["delta", "charlie", "bravo"])
    }

    @Test("Under three ridden rides, the library fills up by name")
    func sr_a57a7a_ak_tj39_fillsUpByName() throws {
        let usage = try RideLibraryPicks.usage(Self.rides(Self.delta, 1, on: 1) + Self.rides(Self.delta, 1, on: 2))
        #expect(RideLibraryPicks.mostRidden(Self.library, custom: [], usage: usage).map(\.id)
            == ["delta", "alpha", "bravo"])
        // Nothing ridden: the first three by name, as before.
        #expect(RideLibraryPicks.mostRidden(Self.library, custom: [], usage: [:]).map(\.id)
            == ["alpha", "bravo", "charlie"])
        // A smaller library shows what it has.
        #expect(RideLibraryPicks.mostRidden([Self.echo], custom: [], usage: usage).map(\.id) == ["echo"])
    }

    @Test("A copy with the same segments and its original count once")
    func sr_a57a7a_ak_x2bc_sameSessionCountsOnce() throws {
        let base = Self.template("tempo", "Tempo", minutes: [10, 20])
        let copy = Self.template("custom-tempo", "Tempo copy", minutes: [10, 20], basedOn: "tempo")
        let custom = [copy]
        #expect(try Self.key(base, custom: custom) == Self.key(copy, custom: custom))
        let usage = try RideLibraryPicks.usage(
            Self.rides(copy, 2, on: 1, custom: custom) + Self.rides(Self.echo, 1, on: 3)
        )
        let picks = RideLibraryPicks.mostRidden([copy, Self.echo, base, Self.alpha], custom: custom, usage: usage)
        // Tempo takes the session's place; the copy gets no place of its own (it would come second).
        #expect(picks.map(\.id) == ["tempo", "echo", "alpha"])
    }

    @Test("A coached athlete's, a free and an unfinished ride count for none")
    func sr_a57a7a_ak_nq0s_onlyOwnFinishedRidesCount() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let own = AthleteProfile()
        context.insert(own)
        let coached = AthleteProfile()
        coached.isCoachedAthlete = true
        context.insert(coached)

        func cycle(of profile: AthleteProfile) -> TrainingCycle {
            let block = TrainingBlock()
            context.insert(block)
            block.profile = profile
            let cycle = TrainingCycle()
            context.insert(cycle)
            cycle.block = block
            return cycle
        }
        let ownCycle = cycle(of: own)
        let coachedCycle = cycle(of: coached)

        func ride(_ number: Int, template: String?, in cycle: TrainingCycle, finished: Bool = true,
                  origin: RideOrigin? = nil) -> TrainingDay {
            let made = TrainingDay()
            context.insert(made)
            made.cycle = cycle
            made.sessionType = .cycling
            made.rideTemplateId = template
            made.rideName = "Ride"
            made.rideOrigin = origin
            made.date = Self.day(number)
            made.rideSegments = [RideSegment(name: "Part", seconds: 600, mode: .free)]
            if finished {
                made.status = .completed
                made.rideResult = RideResult(
                    source: .manual, startedAt: made.date, finishedAt: made.date, durationSeconds: 600
                )
            }
            return made
        }
        let counted = ride(1, template: "alpha", in: ownCycle)
        let days = [
            counted,
            ride(2, template: "alpha", in: coachedCycle),
            ride(3, template: nil, in: ownCycle, origin: .free),
            ride(4, template: "alpha", in: ownCycle, finished: false)
        ]
        let usage = RideLibraryPicks.usage(days: days)
        let key = try #require(RideHistory.key(of: counted))
        #expect(usage == [key: RideLibraryPicks.Usage(rides: 1, lastRide: Self.day(1))])
    }
}
