import Foundation

/// What the day's form button beside a ride's Start shows (issue #999): the percentage of all
/// values, whether any value differs from 0 % (drawn in the accent colour) and whether one of the
/// single values does (a dot), so a changed FTP is seen even while "All values" reads ±0 %.
nonisolated public struct DailyFormButtonState: Equatable, Sendable {
    public let overallPercent: Int
    /// Any value, all values or a single one, differs from 0 %.
    public let isChanged: Bool
    /// One of the four single values differs from 0 %.
    public let hasSingleChange: Bool

    public init(_ scaling: DailyScaling) {
        overallPercent = scaling.overallPercent
        hasSingleChange = PowerProfile.Reference.allCases.contains { scaling.percent(for: $0) != 0 }
        isChanged = !scaling.isNeutral
    }
}

/// The rows of the day's form sheet (issue #999): "All values" first, then the value the ride's
/// hard work is written against (marked), the other values the ride uses, and the unused ones
/// last. A ride written in watts has no reference values, so it lists "All values" alone.
nonisolated public enum DailyFormRows {
    nonisolated public enum Row: Equatable, Hashable, Sendable {
        case all
        case reference(PowerProfile.Reference, isMain: Bool)
    }

    /// The order the single values stand in among themselves, longest effort first, as before.
    static let referenceOrder: [PowerProfile.Reference] = [.threshold, .map, .anaerobic, .sprint]

    /// The rows for a library ride; nil (a ride written in watts) gives "All values" alone.
    public static func rows(for template: RideTemplate?) -> [Row] {
        guard let template, let main = template.mainReference else { return [.all] }
        let used = template.usedReferences
        let others = referenceOrder.filter { $0 != main }
        let ordered = others.filter { used.contains($0) } + others.filter { !used.contains($0) }
        return [.all, .reference(main, isMain: true)] + ordered.map { .reference($0, isMain: false) }
    }
}

nonisolated extension RideTemplate {
    /// Every reference value a segment's power target is written against (issue #999).
    public var usedReferences: Set<PowerProfile.Reference> {
        Set(segments.compactMap { $0.power?.reference })
    }
}

nonisolated extension DailyScaling {
    /// Issue #999: "Reset" in the form sheet, every value back to 0 %.
    public mutating func reset() {
        self = DailyScaling()
    }
}
