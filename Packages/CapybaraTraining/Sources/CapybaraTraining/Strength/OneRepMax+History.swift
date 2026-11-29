import Foundation

/// `OneRepMax` history view: the settings change-point list. See
/// `OneRepMax.swift` for the pure resolution queries this builds on.
public extension OneRepMax {

    /// The exercise's own-1RM history as distinct change-points (ascending): every snapshot that
    /// carries a value for `exerciseId`, with consecutive equal values collapsed — the snapshots
    /// created by unrelated edits (which copy the value forward) don't show as repeated points. UI
    /// list source for the settings 1RM history; reverse for newest-first.
    ///
    /// Collapsing stays keyed on the **value** only (unchanged): if the same value is re-recorded
    /// later under a different source (e.g. a projection adopted at the exact weight already
    /// entered), that later point is still collapsed into the earlier one and its distinct source
    /// does not surface as its own change-point.
    nonisolated static func changePoints(
        for exerciseId: UUID,
        snapshots: [StrengthSnapshot]
    ) -> [OneRepMaxChange] {
        let series = snapshots
            .compactMap { snapshot -> OneRepMaxChange? in
                guard let kilograms = snapshot.oneRepMaxes[exerciseId] else { return nil }
                let source = snapshot.oneRMSources[exerciseId] ?? .entered
                return OneRepMaxChange(date: snapshot.effectiveDate, kilograms: kilograms, source: source)
            }
            .sorted { $0.date < $1.date }
        var result: [OneRepMaxChange] = []
        for point in series where result.last?.kilograms != point.kilograms {
            result.append(point)
        }
        return result
    }
}
