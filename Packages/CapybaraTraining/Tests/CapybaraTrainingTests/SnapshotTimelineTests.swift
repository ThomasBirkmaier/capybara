import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `SnapshotTimeline` is a faster way to ask `PhysiologyResolver` (issue #702), so it has to give
/// the resolver's answer for every date and every order the snapshots may come in, ties included.
@Suite("Snapshot timeline")
@MainActor
struct SnapshotTimelineTests {

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
        return calendar
    }

    /// Midnight of 2026-03-10 in Berlin plus `hours`.
    private static func instant(_ hours: Double) -> Date {
        let start = calendar.date(from: DateComponents(year: 2026, month: 3, day: 10)) ?? Date()
        return start.addingTimeInterval(hours * 3_600)
    }

    /// Snapshots at `hours`, in that order, kept alive by `container`.
    private func snapshots(at hours: [Double], in container: ModelContainer) -> [StrengthSnapshot] {
        hours.map { hour in
            let snapshot = StrengthSnapshot()
            snapshot.effectiveDate = Self.instant(hour)
            container.mainContext.insert(snapshot)
            return snapshot
        }
    }

    /// The orders a caller may hand the same snapshots over in: as given, reversed, rotated and
    /// with the two halves interleaved.
    private func orders(of snapshots: [StrengthSnapshot]) -> [[StrengthSnapshot]] {
        let half = snapshots.count / 2
        var interleaved: [StrengthSnapshot] = []
        for index in 0..<max(half, snapshots.count - half) {
            if half + index < snapshots.count { interleaved.append(snapshots[half + index]) }
            if index < half { interleaved.append(snapshots[index]) }
        }
        return [
            snapshots,
            Array(snapshots.reversed()),
            Array(snapshots[half...] + snapshots[..<half]),
            interleaved
        ]
    }

    /// Every hour from two days before the first snapshot to two days after the last, and the
    /// snapshots' own instants a second before, on and a second after.
    private func questions(around hours: [Double]) -> [Date] {
        let whole = stride(from: (hours.min() ?? 0) - 48, through: (hours.max() ?? 0) + 48, by: 1)
            .map { Self.instant($0) }
        let close = hours.flatMap { hour in
            [-1.0, 0, 1].map { Self.instant(hour).addingTimeInterval($0) }
        }
        return whole + close
    }

    /// Snapshots on several days, two on one day, two on the very same instant (twice), one at
    /// midnight exactly.
    private static let hours: [Double] = [0, 12, 12, 36.5, 60, 61, 120, 120, 240, 252.25]

    @Test("The snapshot of a date is the resolver's, in every order and at every hour")
    func sr_4c87ce8b_ak_dx22_snapshotOfADate() throws {
        let container = try TestSchema.makeContainer()
        let all = snapshots(at: Self.hours, in: container)
        for order in orders(of: all) {
            let timeline = SnapshotTimeline(order, calendar: Self.calendar)
            for date in questions(around: Self.hours) {
                let expected = PhysiologyResolver.snapshot(for: date, in: order, calendar: Self.calendar)
                #expect(timeline.snapshot(for: date) === expected, "for \(date)")
            }
        }
    }

    @Test("Without the fallback to the earliest snapshot it is the resolver's too")
    func sr_4c87ce8b_ak_dx22_snapshotOnOrBeforeADate() throws {
        let container = try TestSchema.makeContainer()
        let all = snapshots(at: Self.hours, in: container)
        for order in orders(of: all) {
            let timeline = SnapshotTimeline(order, calendar: Self.calendar)
            for date in questions(around: Self.hours) {
                let expected = PhysiologyResolver.snapshot(
                    onOrBefore: date, in: order, calendar: Self.calendar
                )
                #expect(timeline.snapshot(onOrBefore: date) === expected, "on or before \(date)")
            }
        }
    }

    @Test("The latest snapshot before an instant is what the resolver finds among the earlier ones")
    func sr_4c87ce8b_ak_dx22_latestBeforeAnInstant() throws {
        let container = try TestSchema.makeContainer()
        let all = snapshots(at: Self.hours, in: container)
        for order in orders(of: all) {
            let timeline = SnapshotTimeline(order, calendar: Self.calendar)
            for date in questions(around: Self.hours) {
                // The record test's baseline as it was written before the timeline.
                let expected = PhysiologyResolver.snapshot(
                    for: date, in: order.filter { $0.effectiveDate < date }
                )
                #expect(timeline.latest(before: date) === expected, "before \(date)")
            }
        }
    }

    @Test("Without snapshots there is no answer")
    func sr_4c87ce8b_ak_dx22_empty() {
        let timeline = SnapshotTimeline([])
        #expect(timeline.snapshot(for: Self.instant(0)) == nil)
        #expect(timeline.snapshot(onOrBefore: Self.instant(0)) == nil)
        #expect(timeline.latest(before: Self.instant(0)) == nil)
    }

    @Test("A date before every snapshot falls back to the earliest, the first one given of a tie")
    func sr_4c87ce8b_ak_dx22_earliestFallback() throws {
        let container = try TestSchema.makeContainer()
        let all = snapshots(at: [24, 24, 48], in: container)
        let timeline = SnapshotTimeline(all, calendar: Self.calendar)
        #expect(timeline.snapshot(for: Self.instant(-1)) === all[0])
        #expect(timeline.snapshot(onOrBefore: Self.instant(-1)) == nil)
        // Its day has begun: the later given of the two on one instant governs.
        #expect(timeline.snapshot(for: Self.instant(25)) === all[1])
    }
}
