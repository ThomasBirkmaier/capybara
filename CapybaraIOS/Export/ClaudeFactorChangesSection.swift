import SwiftUI
import CapybaraTraining

/// The "Factors" section of a Claude plan preview (issue #603): each variation whose 1RM factor the
/// plan changes, old → new, with Claude's reason. Shared by the block and the week plan preview.
struct ClaudeFactorChangesSection: View {
    let changes: [InterchangeFactorChange]

    var body: some View {
        if !changes.isEmpty {
            Section {
                ForEach(changes, id: \.exerciseId) { change in
                    row(change)
                        .capyListRow()
                }
            } header: {
                Text("Factors")
            } footer: {
                Text("Applies from now on, also to the rest of the running block. Logged sets stay as they are.")
            }
        }
    }

    private func row(_ change: InterchangeFactorChange) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: change.name)
                .font(.body.weight(.semibold))
            Text(verbatim: factorText(change))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(CapyTheme.accent)
            Text(verbatim: change.reason)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    /// "Bench Press × 0.85 → × 0.92", or "× 0.92" without an old factor.
    private func factorText(_ change: InterchangeFactorChange) -> String {
        let new = "× \(IOSFormat.weight(change.newFactor))"
        let base = change.baseName.map { "\($0) " } ?? ""
        guard let old = change.oldFactor else { return base + new }
        return "\(base)× \(IOSFormat.weight(old)) → \(new)"
    }
}
