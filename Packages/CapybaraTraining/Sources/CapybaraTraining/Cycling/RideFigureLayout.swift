import Foundation

/// Issue #1094: which figures of a finished ride stand large at the top of its page and which
/// follow as a quiet list. Three lead figures fit the kind of ride; every other figure the ride
/// has follows below them, so nothing drops out.
nonisolated public enum RideFigureLayout {

    /// One figure of a ride's page.
    public enum Figure: String, CaseIterable, Sendable {
        /// Moving time, else the elapsed time.
        case time
        /// The elapsed time beside a moving time that differs from it.
        case elapsed
        case distance
        case climbing
        case speed
        case weightedPower
        case averagePower
        case maxPower
        case heartRate
        case maxHeartRate
        case cadence
        case decoupling
        /// The share of the time in the planned power target.
        case inTarget
        case cadenceInTarget
        /// Work in kJ, else the energy in kcal.
        case work
        case intensity
    }

    /// What decides the lead figures.
    public enum Kind: Equatable, Sendable {
        /// Ridden against a plan: how well it held the targets.
        case planned
        /// Ridden outside with a route: how far, how long, how high.
        case outdoor
        /// Anything else (a free ride, an indoor import): how hard and how long.
        case other
    }

    /// How many figures stand large.
    public static let leadCount = 3

    /// The kind of a ride: `planned` when it has a time in target, else `outdoor` when it has a
    /// route, else `other`.
    public static func kind(hasTimeInTarget: Bool, hasRoute: Bool) -> Kind {
        if hasTimeInTarget { return .planned }
        return hasRoute ? .outdoor : .other
    }

    /// Every figure in the order of the list below the lead.
    public static let order: [Figure] = [
        .time, .elapsed, .distance, .climbing, .speed, .weightedPower, .averagePower, .maxPower,
        .heartRate, .maxHeartRate, .cadence, .decoupling, .inTarget, .cadenceInTarget, .work, .intensity
    ]

    /// The lead figures of `kind` among `available`, at most `leadCount`. Each place takes the
    /// first figure of its choices the ride has; a place the ride has none for goes to the next
    /// figure of the fallbacks.
    public static func lead(_ kind: Kind, available: Set<Figure>) -> [Figure] {
        let places: [[Figure]]
        let fallbacks: [Figure]
        switch kind {
        case .planned:
            places = [[.inTarget], [.weightedPower, .averagePower], [.heartRate]]
            fallbacks = [.time, .cadenceInTarget, .distance]
        case .outdoor:
            places = [[.distance], [.time], [.climbing]]
            fallbacks = [.speed, .weightedPower, .averagePower, .heartRate]
        case .other:
            places = [[.weightedPower, .averagePower], [.time], [.heartRate]]
            fallbacks = [.distance, .cadence, .work]
        }
        var lead = places.compactMap { choices in choices.first(where: available.contains) }
        for figure in fallbacks where lead.count < leadCount && available.contains(figure) && !lead.contains(figure) {
            lead.append(figure)
        }
        return Array(lead.prefix(leadCount))
    }

    /// The figures below the lead: every one of `available` that isn't in `lead`, in `order`.
    public static func rest(available: Set<Figure>, lead: [Figure]) -> [Figure] {
        order.filter { available.contains($0) && !lead.contains($0) }
    }
}
