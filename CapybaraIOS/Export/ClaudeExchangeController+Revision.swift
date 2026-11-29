import Foundation
import CapybaraTraining

extension ClaudeExchangeController {
    /// Issue #762: whether the pending revision still fits the store, checked before the block's
    /// screens close (as `pendingReplacementIsPossible` for "Update block"); otherwise
    /// `importError` says why and nothing happens. "Apply" checks everything once more.
    func pendingRevisionIsPossible(_ planID: PendingClaudePlan.ID) -> Bool {
        guard let pending = pendingPlan, pending.id == planID, case .revisionReady(let validated) = pending.verdict
        else { return false }
        do {
            let profile = try importProfile(for: pending)
            let inputs = try InterchangeBlockRevisionImporter.inputs(for: profile, context: container.mainContext)
            let check = InterchangeBlockRevisionValidator.validate(
                validated.plan, state: inputs.state, library: inputs.library,
                runningDayIDs: Set(Self.sessionDayIDs().compactMap { $0 }), now: Date()
            )
            if case .invalid(let errors, _) = check {
                importError = InterchangeBlockRevisionImporter.ImportError.noLongerValid(errors).localizedDescription
                return false
            }
            importError = nil
            return true
        } catch {
            importError = error.localizedDescription
            return false
        }
    }
}
