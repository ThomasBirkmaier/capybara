import Testing
import Foundation
@testable import CapybaraTraining

/// The sort button of the interval library (issue #572).
@Suite("RideLibrarySort")
struct RideLibrarySortTests {

    private static func template(_ id: String, _ name: String, minutes: Int) -> RideTemplate {
        RideTemplate(
            id: id, name: name, category: .custom,
            segments: [RideTemplate.Segment("Main", seconds: minutes * 60)]
        )
    }

    private static let templates = [
        template("c", "Threshold 3x8", minutes: 50),
        template("a", "endurance", minutes: 90),
        template("b", "VO2max 30/15", minutes: 40),
        template("d", "Activation", minutes: 40)
    ]

    @Test("A tap steps alphabetical → time ascending → time descending → alphabetical")
    func sr_00f7cc6f_ak_hhtg_cycle() {
        #expect(RideLibrarySort.alphabetical.next == .durationAscending)
        #expect(RideLibrarySort.durationAscending.next == .durationDescending)
        #expect(RideLibrarySort.durationDescending.next == .alphabetical)
    }

    @Test("Alphabetical ignores case")
    func sr_00f7cc6f_ak_hhtg_alphabetical() {
        let names = RideLibrarySort.alphabetical.sorted(Self.templates).map(\.name)
        #expect(names == ["Activation", "endurance", "Threshold 3x8", "VO2max 30/15"])
    }

    @Test("Time ascending and descending, equal durations by name")
    func sr_00f7cc6f_ak_hhtg_byDuration() {
        #expect(RideLibrarySort.durationAscending.sorted(Self.templates).map(\.id) == ["d", "b", "c", "a"])
        #expect(RideLibrarySort.durationDescending.sorted(Self.templates).map(\.id) == ["a", "c", "d", "b"])
    }
}
