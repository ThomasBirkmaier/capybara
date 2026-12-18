import SwiftUI
import CapybaraTraining

/// The "Ride templates" section of a Claude block plan preview (review M3): each of the athlete's
/// own templates the plan replaces, old against new, and how many planned days ride the new one.
struct ClaudeTemplateReplacementsSection: View {
    let replacements: [InterchangeTemplateReplacement]

    var body: some View {
        if !replacements.isEmpty {
            Section {
                ForEach(replacements, id: \.id) { replacement in
                    row(replacement)
                        .capyListRow()
                }
            } header: {
                Text("Replaced ride templates")
            } footer: {
                Text("Your own template is overwritten. Ridden days keep what they rode.")
            }
        }
    }

    private func row(_ replacement: InterchangeTemplateReplacement) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: replacement.newName)
                .font(.body.weight(.semibold))
            Text(verbatim: changeText(replacement))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(CapyTheme.accentText)
            Text(daysText(replacement.plannedDays))
                .font(.caption)
                .foregroundStyle(CapyTheme.muted)
        }
        .accessibilityElement(children: .combine)
    }

    /// "Sweet Spot 3×12 · 60 min → 75 min".
    private func changeText(_ replacement: InterchangeTemplateReplacement) -> String {
        let old = RideFormat.minutes(replacement.oldSeconds)
        let new = RideFormat.minutes(replacement.newSeconds)
        return "\(replacement.oldName) · \(old) → \(new)"
    }

    private func daysText(_ count: Int) -> String {
        switch count {
        case 0: String(localized: "No planned day uses it yet.")
        case 1: String(localized: "1 planned day will ride the new version.")
        default: String(localized: "\(count) planned days will ride the new version.")
        }
    }
}
