import Testing
import Foundation
@testable import CapybaraTraining

@Suite("TrainingDayDateBounds")
struct TrainingDayDateBoundsTests {

    /// Fixed Gregorian calendar so day math is deterministic regardless of the machine's
    /// locale/time zone.
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
        return calendar
    }

    /// Builds a fixture date; hour lets tests exercise non-midnight neighbours.
    private func date(_ y: Int, _ m: Int, _ d: Int, hour: Int = 12) -> Date {
        var components = DateComponents()
        components.year = y; components.month = m; components.day = d; components.hour = hour
        guard let date = calendar.date(from: components) else {
            Issue.record("invalid fixture date \(y)-\(m)-\(d)")
            return Date()
        }
        return date
    }

    private func startOfDay(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.startOfDay(for: date(y, m, d))
    }

    /// A block-start fixture far enough in the past that it never becomes the binding
    /// constraint in tests where an earlier neighbour already exists.
    private var farPastBlockStart: Date { date(2026, 1, 1) }

    @Test("Both neighbours present → nearest earlier and later, fenced by ±1 day")
    func sr_31b4e21d_ak_r0mc_bothNeighbours() {
        let current = date(2026, 6, 10)
        let others: [(date: Date, status: TrainingDayStatus)] = [
            (date: date(2026, 6, 8), status: .planned),
            (date: date(2026, 6, 12), status: .planned)
        ]
        let bounds = TrainingDayDateBounds.bounds(
            for: current, others: others, blockStart: farPastBlockStart, calendar: calendar
        )

        #expect(bounds.lower == startOfDay(2026, 6, 9))
        #expect(bounds.upper == startOfDay(2026, 6, 11))
    }

    @Test("Only earlier neighbours → upper is nil, lower fenced by the nearest one")
    func sr_31b4e21d_ak_tkry_onlyEarlier() {
        let current = date(2026, 6, 10)
        let others: [(date: Date, status: TrainingDayStatus)] = [
            (date: date(2026, 6, 5), status: .planned),
            (date: date(2026, 6, 8), status: .planned)
        ]
        let bounds = TrainingDayDateBounds.bounds(
            for: current, others: others, blockStart: farPastBlockStart, calendar: calendar
        )

        #expect(bounds.lower == startOfDay(2026, 6, 9))
        #expect(bounds.upper == nil)
    }

    @Test("Only later neighbours → lower floors at the block start, upper fenced by the nearest one")
    func sr_31b4e21d_ak_tkry_onlyLater() {
        let current = date(2026, 6, 10)
        let blockStart = date(2026, 1, 1)
        let others: [(date: Date, status: TrainingDayStatus)] = [
            (date: date(2026, 6, 12), status: .planned),
            (date: date(2026, 6, 20), status: .planned)
        ]
        let bounds = TrainingDayDateBounds.bounds(
            for: current, others: others, blockStart: blockStart, calendar: calendar
        )

        #expect(bounds.lower == startOfDay(2026, 1, 1))
        #expect(bounds.upper == startOfDay(2026, 6, 11))
    }

    @Test("No others → lower floors at the block start, upper is nil")
    func sr_31b4e21d_ak_tkry_noOthers() {
        let current = date(2026, 6, 10)
        let blockStart = date(2026, 1, 1)
        let bounds = TrainingDayDateBounds.bounds(
            for: current, others: [], blockStart: blockStart, calendar: calendar
        )

        #expect(bounds.lower == startOfDay(2026, 1, 1))
        #expect(bounds.upper == nil)
    }

    @Test("Other on the SAME calendar day as current is ignored")
    func sr_31b4e21d_ak_vwt7_sameDayIgnored() {
        let current = date(2026, 6, 10, hour: 9)
        // Same day (different hour, status irrelevant) plus real earlier/later neighbours,
        // spaced ≥2 days out so the ±1 fence doesn't collapse onto `current`.
        let others: [(date: Date, status: TrainingDayStatus)] = [
            (date: date(2026, 6, 10, hour: 20), status: .planned),
            (date: date(2026, 6, 8), status: .planned),
            (date: date(2026, 6, 12), status: .planned)
        ]
        let bounds = TrainingDayDateBounds.bounds(
            for: current, others: others, blockStart: farPastBlockStart, calendar: calendar
        )

        #expect(bounds.lower == startOfDay(2026, 6, 9))
        #expect(bounds.upper == startOfDay(2026, 6, 11))
    }

    @Test("Same-day-only others → lower floors at the block start, upper is nil (not a bound)")
    func sr_31b4e21d_ak_vwt7_sameDayOnly() {
        let current = date(2026, 6, 10, hour: 9)
        let blockStart = date(2026, 1, 1)
        let others: [(date: Date, status: TrainingDayStatus)] = [
            (date: date(2026, 6, 10, hour: 0), status: .planned),
            (date: date(2026, 6, 10, hour: 23), status: .planned)
        ]
        let bounds = TrainingDayDateBounds.bounds(
            for: current, others: others, blockStart: blockStart, calendar: calendar
        )

        #expect(bounds.lower == startOfDay(2026, 1, 1))
        #expect(bounds.upper == nil)
    }

    @Test("Unsorted others with several per side → picks NEAREST, not the extremes")
    func sr_31b4e21d_ak_r0mc_unsortedPicksNearest() {
        let current = date(2026, 6, 15)
        let others: [(date: Date, status: TrainingDayStatus)] = [
            (date: date(2026, 6, 20), status: .planned), // later, far
            (date: date(2026, 6, 1), status: .planned),  // earlier, far
            (date: date(2026, 6, 17), status: .planned), // later, nearest
            (date: date(2026, 6, 13), status: .planned), // earlier, nearest
            (date: date(2026, 6, 30), status: .planned)  // later, farthest
        ]
        let bounds = TrainingDayDateBounds.bounds(
            for: current, others: others, blockStart: farPastBlockStart, calendar: calendar
        )

        #expect(bounds.lower == startOfDay(2026, 6, 14))
        #expect(bounds.upper == startOfDay(2026, 6, 16))
    }

    @Test("Non-midnight neighbours still yield startOfDay-normalised, ±1-fenced bounds")
    func sr_31b4e21d_ak_r0mc_nonMidnightNeighbour() {
        let current = date(2026, 6, 10)
        let others: [(date: Date, status: TrainingDayStatus)] = [
            (date: date(2026, 6, 8, hour: 23), status: .planned),
            (date: date(2026, 6, 12, hour: 1), status: .planned)
        ]
        let bounds = TrainingDayDateBounds.bounds(
            for: current, others: others, blockStart: farPastBlockStart, calendar: calendar
        )

        #expect(bounds.lower == startOfDay(2026, 6, 9))
        #expect(bounds.upper == startOfDay(2026, 6, 11))
        // Explicitly not the raw non-midnight instants.
        #expect(bounds.lower != date(2026, 6, 8, hour: 23))
        #expect(bounds.upper != date(2026, 6, 12, hour: 1))
    }

    @Test("Skipped neighbours are transparent on both sides")
    func sr_31b4e21d_ak_vwt7_skippedNeighboursAreTransparent() {
        let current = date(2026, 6, 15)
        let others: [(date: Date, status: TrainingDayStatus)] = [
            (date: date(2026, 6, 14), status: .skipped),
            (date: date(2026, 6, 10), status: .completed),
            (date: date(2026, 6, 16), status: .skipped),
            (date: date(2026, 6, 20), status: .planned)
        ]
        let bounds = TrainingDayDateBounds.bounds(
            for: current, others: others, blockStart: farPastBlockStart, calendar: calendar
        )

        #expect(bounds.lower == startOfDay(2026, 6, 11))
        #expect(bounds.upper == startOfDay(2026, 6, 19))
    }

    @Test("Bounds exclude the neighbour day by ±1")
    func sr_31b4e21d_ak_r0mc_excludesNeighbourDayByOffsetOne() {
        let current = date(2026, 6, 15)
        let others: [(date: Date, status: TrainingDayStatus)] = [
            (date: date(2026, 6, 10), status: .completed),
            (date: date(2026, 6, 20), status: .planned)
        ]
        let bounds = TrainingDayDateBounds.bounds(
            for: current, others: others, blockStart: farPastBlockStart, calendar: calendar
        )

        #expect(bounds.lower == startOfDay(2026, 6, 11))
        #expect(bounds.upper == startOfDay(2026, 6, 19))
        #expect(bounds.lower != startOfDay(2026, 6, 10))
        #expect(bounds.upper != startOfDay(2026, 6, 20))
    }

    @Test("First day floors at the block start")
    func sr_31b4e21d_ak_tkry_firstDayFloorsAtBlockStart() {
        let blockStart = date(2026, 6, 1) // Monday
        let current = date(2026, 6, 3) // Wednesday
        let others: [(date: Date, status: TrainingDayStatus)] = [
            (date: date(2026, 6, 5), status: .planned)
        ]
        let bounds = TrainingDayDateBounds.bounds(
            for: current, others: others, blockStart: blockStart, calendar: calendar
        )

        #expect(bounds.lower == startOfDay(2026, 6, 1))
        #expect(bounds.upper == startOfDay(2026, 6, 4))
    }

    @Test("Last day keeps an unbounded upper edge")
    func sr_31b4e21d_ak_tkry_lastDayUnboundedUpperEdge() {
        let current = date(2026, 6, 20)
        let others: [(date: Date, status: TrainingDayStatus)] = [
            (date: date(2026, 6, 15), status: .completed)
        ]
        let bounds = TrainingDayDateBounds.bounds(
            for: current, others: others, blockStart: farPastBlockStart, calendar: calendar
        )

        #expect(bounds.lower == startOfDay(2026, 6, 16))
        #expect(bounds.upper == nil)
    }

    @Test("A planned earlier neighbour still fences (order preserved)")
    func sr_31b4e21d_ak_r0mc_plannedEarlierNeighbourFences() {
        let current = date(2026, 6, 15)
        let others: [(date: Date, status: TrainingDayStatus)] = [
            (date: date(2026, 6, 12), status: .planned)
        ]
        let bounds = TrainingDayDateBounds.bounds(
            for: current, others: others, blockStart: farPastBlockStart, calendar: calendar
        )

        #expect(bounds.lower == startOfDay(2026, 6, 13))
        #expect(bounds.upper == nil)
    }

    @Test("All neighbours skipped falls back to floor and unbounded")
    func sr_31b4e21d_ak_vwt7_allNeighboursSkippedFallsBackToFloor() {
        let current = date(2026, 6, 15)
        let blockStart = date(2026, 1, 1)
        let others: [(date: Date, status: TrainingDayStatus)] = [
            (date: date(2026, 6, 10), status: .skipped),
            (date: date(2026, 6, 20), status: .skipped)
        ]
        let bounds = TrainingDayDateBounds.bounds(
            for: current, others: others, blockStart: blockStart, calendar: calendar
        )

        #expect(bounds.lower == startOfDay(2026, 1, 1))
        #expect(bounds.upper == nil)
    }

    @Test("A skipped earlier neighbour does not block the floor")
    func sr_31b4e21d_ak_vwt7_skippedEarlierNeighbourDoesNotBlockFloor() {
        let blockStart = date(2026, 6, 1) // Monday
        let current = date(2026, 6, 3)
        let others: [(date: Date, status: TrainingDayStatus)] = [
            (date: date(2026, 6, 2), status: .skipped)
        ]
        let bounds = TrainingDayDateBounds.bounds(
            for: current, others: others, blockStart: blockStart, calendar: calendar
        )

        #expect(bounds.lower == startOfDay(2026, 6, 1))
        #expect(bounds.upper == nil)
    }
}
