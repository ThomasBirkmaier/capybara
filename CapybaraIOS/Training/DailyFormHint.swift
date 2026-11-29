import SwiftUI
import CapybaraTraining

/// The calm day-form hint on a training card (issue #511): "Day form: 135 kg instead of 140 kg
/// for the next set?" with Take / No; the other open sets move by their own target reps/RPE.
/// Rendered as the shared `CapyHintBand` (design spec §2.5a). Only a suggestion — taking it
/// stages the weight on the open sets of this session, never the plan
/// (`TrainingSessionModel.applyDailyForm`).
struct DailyFormHint: View {
    let suggestion: DailyForm.Suggestion
    let unit: UnitSystem
    let onTake: () -> Void
    let onDismiss: () -> Void

    private func weight(_ kilograms: Double) -> String {
        "\(IOSFormat.weight(kilograms, unit: unit)) \(unit.unitLabel)"
    }

    private var reason: String {
        let logged = IOSFormat.rpe(suggestion.loggedRPE)
        let target = IOSFormat.rpe(suggestion.targetRPE)
        return suggestion.isHeavier
            ? String(localized: "First set felt easier than planned (RPE \(logged) instead of \(target)).")
            : String(localized: "First set felt harder than planned (RPE \(logged) instead of \(target)).")
    }

    private var question: String {
        let suggested = weight(suggestion.suggestedWeight)
        let planned = weight(suggestion.plannedWeight)
        return String(localized: "Day form: \(suggested) instead of \(planned) for the next set?")
    }

    var body: some View {
        CapyHintBand(
            title: question,
            message: reason + " " + String(localized: "The other open sets adjust the same way."),
            acceptTitle: String(localized: "Take it"),
            declineTitle: String(localized: "No"),
            onAccept: onTake,
            onDecline: onDismiss
        )
    }
}
