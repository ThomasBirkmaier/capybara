import CapybaraTraining
import Foundation

extension PlanTools {

    /// Issue #603: the adjusted exercises, old → new; null without any. "from"/"to" is the 1RM
    /// factor, "systemicLoad" and "muscleShares" (issue #862) only where the entry sets them.
    static func factorChanges(_ changes: [InterchangeFactorChange]) -> JSONValue {
        guard !changes.isEmpty else { return .null }
        return .array(changes.map { change in
            .compact([
                "exercise": .string(change.name),
                "from": change.newFactor == nil ? .null : .decimal(change.oldFactor),
                "to": .decimal(change.newFactor),
                "systemicLoad": change.newSystemicLoad.map {
                    JSONValue.compact(["from": .decimal(change.oldSystemicLoad), "to": .decimal($0)])
                } ?? .null,
                "muscleShares": change.newMuscleShares.map {
                    JSONValue.object(["from": Self.shares(change.oldMuscleShares), "to": Self.shares($0)])
                } ?? .null,
                "reason": .string(change.reason)
            ])
        })
    }

    private static func shares(_ shares: [String: Double]) -> JSONValue {
        .object(shares.mapValues { .decimal($0) })
    }
}
