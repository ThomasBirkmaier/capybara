import Foundation

extension TrainingDay {
    /// Issue #903: the short line a strength day shows under its weekday in the block plan, so it
    /// says what is on it the way a ride shows its name: the day's main lifts in plan order
    /// ("Squat · Bench Press"), or its first two exercises when it has no main lift. Each name
    /// once, at most three; empty for a ride or a day without exercises.
    public var strengthSummary: String {
        guard !isCycling else { return "" }
        let planned = sortedExercises.compactMap(\.exercise)
        let mainLifts = planned.filter { $0.kind == .mainLift }
        let picked = mainLifts.isEmpty ? Array(Self.uniqueNames(planned).prefix(2))
            : Array(Self.uniqueNames(mainLifts).prefix(3))
        return picked.joined(separator: " · ")
    }

    private static func uniqueNames(_ exercises: [Exercise]) -> [String] {
        var seen = Set<String>()
        return exercises.map(\.name).filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
