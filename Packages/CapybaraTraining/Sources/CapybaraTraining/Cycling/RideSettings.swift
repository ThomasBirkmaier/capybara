import Foundation

/// What a ride was ridden with (issue #486): the profile values and the day's form frozen at
/// its start (`AppliedRideScaling`, #462), as rows for the ride's overview and the comparison
/// of two rides. A ride without frozen values (logged by hand, or ridden before #462) has none.
nonisolated public enum RideSettings {
    public enum Item: Hashable, Sendable {
        /// A power-profile value in watts.
        case reference(PowerProfile.Reference)
        /// The maximum heart rate in bpm.
        case maxHeartRate
        /// The lactate threshold heart rate in bpm (issue #631).
        case thresholdHeartRate
        /// The form for all values, in percent.
        case form
        /// The form for one value, in percent; only when it isn't 0.
        case referenceForm(PowerProfile.Reference)
    }

    public struct Row: Equatable, Sendable {
        public let item: Item
        public let value: Int
    }

    public struct Comparison: Equatable, Sendable {
        public let item: Item
        public let newer: Int?
        public let older: Int?

        /// The two rides ran with different values here.
        public var differs: Bool { newer != older }
    }

    /// The display order: the references from the longest effort to the shortest, the heart
    /// rate, then the form.
    static let order: [Item] = {
        let references: [PowerProfile.Reference] = [.threshold, .map, .anaerobic, .sprint]
        return references.map(Item.reference) + [.maxHeartRate, .thresholdHeartRate, .form]
            + references.map(Item.referenceForm)
    }()

    /// The values `applied` holds, in display order.
    public static func rows(_ applied: AppliedRideScaling?) -> [Row] {
        guard let applied else { return [] }
        return order.compactMap { item in value(item, in: applied).map { Row(item: item, value: $0) } }
    }

    /// Both rides' values side by side; a value only one of them has still shows, with the other
    /// side empty. A ride without frozen values has no form either, so its side stays empty.
    public static func compare(newer: AppliedRideScaling?, older: AppliedRideScaling?) -> [Comparison] {
        order.compactMap { item in
            let newerValue = newer.flatMap { value(item, in: $0) }
            let olderValue = older.flatMap { value(item, in: $0) }
            guard newerValue != nil || olderValue != nil else { return nil }
            return Comparison(item: item, newer: newerValue, older: olderValue)
        }
    }

    static func value(_ item: Item, in applied: AppliedRideScaling) -> Int? {
        switch item {
        case .reference(let reference):
            return applied.profile?.watts(for: reference)
        case .maxHeartRate:
            return applied.profile?.maxHeartRate.flatMap { $0 > 0 ? $0 : nil }
        case .thresholdHeartRate:
            return applied.profile?.value(.thresholdHeartRate)
        case .form:
            return applied.scaling.overallPercent
        case .referenceForm(let reference):
            let percent = applied.scaling.percent(for: reference)
            return percent == 0 ? nil : percent
        }
    }
}
