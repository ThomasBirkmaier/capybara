import SwiftUI
import CapybaraTraining

/// The "Exercise changes" section of a Claude plan preview (issues #603, #862): each exercise
/// whose 1RM factor, systemic load or muscle shares the plan changes, old → new, with Claude's
/// reason. Shared by the block and the week plan and the revision preview.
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
                Text("Exercise changes")
            } footer: {
                if changes.contains(where: { $0.newSystemicLoad != nil || $0.newMuscleShares != nil }) {
                    // swiftlint:disable:next line_length
                    Text("Applies from now on, also to the rest of the running block. Logged sets stay as they are; the muscle and load statistics of past weeks count with the new values.")
                } else {
                    Text("Applies from now on, also to the rest of the running block. Logged sets stay as they are.")
                }
            }
        }
    }

    private func row(_ change: InterchangeFactorChange) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: change.name)
                .font(.body.weight(.semibold))
            ForEach(valueLines(change), id: \.self) { line in
                Text(verbatim: line)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(CapyTheme.accentText)
            }
            if change.newMuscleShares != nil, !change.oldMuscleShares.isEmpty {
                Text(verbatim: String(localized: "Before: \(sharesText(change.oldMuscleShares))"))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(CapyTheme.muted)
            }
            Text(verbatim: change.reason)
                .font(.caption)
                .foregroundStyle(CapyTheme.muted)
        }
        .accessibilityElement(children: .combine)
    }

    /// One line per changed part: the factor, the systemic load, the new muscle shares.
    private func valueLines(_ change: InterchangeFactorChange) -> [String] {
        var lines: [String] = []
        if let factor = change.newFactor {
            lines.append(factorText(factor, change: change))
        }
        if let load = change.newSystemicLoad {
            let new = IOSFormat.weight(load)
            lines.append(change.oldSystemicLoad.map {
                String(localized: "Systemic load \(IOSFormat.weight($0)) → \(new)")
            } ?? String(localized: "Systemic load \(new)"))
        }
        if let shares = change.newMuscleShares {
            lines.append(String(localized: "Muscles \(sharesText(shares))"))
        }
        return lines
    }

    /// "Bench Press × 0.85 → × 0.92", or "× 0.92" without an old factor.
    private func factorText(_ factor: Double, change: InterchangeFactorChange) -> String {
        let new = "× \(IOSFormat.weight(factor))"
        let base = change.baseName.map { "\($0) " } ?? ""
        guard let old = change.oldFactor else { return base + new }
        return "\(base)× \(IOSFormat.weight(old)) → \(new)"
    }

    /// "Chest 60 % · Triceps 25 % · Shoulders 15 %", largest share first; a group this build
    /// doesn't know shows by its slug.
    private func sharesText(_ shares: [String: Double]) -> String {
        shares.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map { slug, share in
                let name = MuscleGroup(rawValue: slug)?.displayName ?? slug
                return "\(name) \(Int((share * 100).rounded())) %"
            }
            .joined(separator: " · ")
    }
}
