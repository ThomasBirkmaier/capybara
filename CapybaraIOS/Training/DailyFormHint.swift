import SwiftUI
import CapybaraTraining

/// The calm day-form hint on a training card (issues #511, #1091): "Day form: 135 kg instead of
/// 140 kg for the next set?" with Take / No, read again after every logged set; the other open
/// sets move by their own target reps/RPE. "No" ends the hints for the rest of the exercise.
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
        let feeling = suggestion.isHeavier
            ? String(localized: "The sets so far felt easier than planned.")
            : String(localized: "The sets so far felt harder than planned.")
        // The reps or the weight may have moved the day while the RPE was as planned.
        guard suggestion.targetRPE > 0, suggestion.loggedRPE != suggestion.targetRPE else { return feeling }
        return feeling + " " + String(localized: "Last set: RPE \(logged) instead of \(target).")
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
