import SwiftUI
import SwiftData
import CapybaraTraining

// MARK: - Running 1RM estimate before the training (issue #664)

extension TrainingSessionScreen {
    /// Works out which of the day's main lifts get an offer to plan with their running
    /// estimate: planned, not substituted away, with a due proposal the athlete hasn't declined.
    /// Only while the session can still be started; once it runs, the weights stay as they are.
    func refreshEstimateOffers() {
        guard let day, offersStart else {
            estimateOffers = []
            return
        }
        let ctx = makeCtx()
        var seen: Set<UUID> = []
        let lifts = day.sortedExercises.compactMap { slot -> Exercise? in
            guard slot.plannedSets > 0, slot.status != .skipped, let lift = slot.effectiveExercise,
                  lift.kind == .mainLift, seen.insert(lift.id).inserted else { return nil }
            return lift
        }
        let now = Date()
        estimateOffers = OneRepMaxEstimate.liftEstimates(
            lifts, allMetrics: ctx.allMetrics,
            snapshot: PhysiologyResolver.snapshot(for: day.date, in: ctx.snapshots),
            block: day.cycle?.block, oneRMIncrement: ctx.oneRMIncrement, curves: ctx.curves, now: now
        ).filter { offer in
            guard let proposal = offer.proposal else { return false }
            return OneRepMaxEstimate.isNews(
                proposal, declined: OneRepMaxEstimateDeclines.declined(offer.id, working: proposal.working),
                oneRMIncrement: ctx.oneRMIncrement
            )
        }
    }

    /// "Use estimate": the estimate becomes the lift's working 1RM, for the running block too.
    /// Dated today, or on the training day when that lies in the past (a planned day trained
    /// late), so this session's weights follow it either way.
    func adoptEstimate(_ offer: OneRepMaxEstimate.LiftEstimate) {
        guard let profile, let day, let proposal = offer.proposal else { return }
        let ctx = makeCtx()
        OneRepMax.adoptEstimate(
            proposal.proposed, for: offer.id, profile: profile, snapshots: ctx.snapshots,
            context: ctx.context, block: day.cycle?.block, at: min(day.date, Date())
        )
        OneRepMaxEstimateDeclines.clear(offer.id)
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            estimateOffers.removeAll { $0.id == offer.id }
        }
    }

    /// "Not now": remembered until the estimate has moved on by a 1RM step.
    func declineEstimate(_ offer: OneRepMaxEstimate.LiftEstimate) {
        if let proposal = offer.proposal {
            OneRepMaxEstimateDeclines.decline(proposal, for: offer.id)
        }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            estimateOffers.removeAll { $0.id == offer.id }
        }
    }
}
