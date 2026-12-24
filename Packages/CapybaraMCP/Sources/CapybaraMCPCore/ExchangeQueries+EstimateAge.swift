import CapybaraTraining
import Foundation

/// Issue #1140: how old a main lift's running 1RM estimate is. One rule for every tool: an
/// estimate is stale when the lift has no measured day in the last six weeks (`nowSessions` 0),
/// the rule the app's focus card reads as `nowRecent` (`FocusStanding.Item.currentIsRecent`).
extension ExchangeQueries {

    /// A main lift's running estimate from the focus section's standing, with its age.
    struct EstimateAge {
        var exerciseId: UUID
        var name: String
        var kg: Double
        var band: Double?
        var lastMeasured: Date?
        /// Whole days from the last measured day to today.
        var ageDays: Int?
        var isStale: Bool
    }

    /// The running estimate of every main lift that has one, by its id; empty for an export
    /// written before the estimates (#708).
    func estimateAges() -> [UUID: EstimateAge] {
        var ages: [UUID: EstimateAge] = [:]
        let today = calendar.startOfDay(for: now)
        for entry in data.context.focus?.standing ?? [] {
            guard let id = entry.exerciseId, let kg = entry.now, entry.nowBand != nil else { continue }
            let sessions = entry.nowSessions ?? (entry.nowRecent == true ? 1 : 0)
            let age = entry.nowDate.flatMap {
                calendar.dateComponents([.day], from: calendar.startOfDay(for: $0), to: today).day
            }
            ages[id] = EstimateAge(
                exerciseId: id, name: entry.name, kg: kg, band: entry.nowBand, lastMeasured: entry.nowDate,
                ageDays: age, isStale: sessions == 0
            )
        }
        return ages
    }

    /// The stale estimates among `liftIds` (all with nil), sorted by name.
    func staleEstimates(for liftIds: Set<UUID>? = nil) -> [EstimateAge] {
        estimateAges().values
            .filter { $0.isStale && (liftIds?.contains($0.exerciseId) ?? true) }
            .sorted { $0.name < $1.name }
    }

    /// One sentence naming each stale estimate: "Squat last measured 2026-09-14 (100 days): the
    /// estimate rests on old sets."; nil without one.
    func staleHint(_ stale: [EstimateAge]) -> String? {
        guard !stale.isEmpty else { return nil }
        let names = stale.map { age -> String in
            guard let date = age.lastMeasured else { return "\(age.name) has no measured day in 6 weeks" }
            let days = age.ageDays.map { " (\($0) days)" } ?? ""
            return "\(age.name) last measured \(ExchangeDates.day(date, calendar: calendar))\(days)"
        }
        let verb = stale.count == 1 ? "the estimate rests" : "the estimates rest"
        return names.joined(separator: "; ") + ": \(verb) on old sets."
    }
}
