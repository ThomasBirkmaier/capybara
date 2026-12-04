import SwiftUI
import CapybaraTraining

/// The tonnage sheet's muscle-group list (issue #297) — the calm, readable replacement for the
/// Sankey at its former call site. One row per `TonnageDistribution.Result.groups` entry, in the
/// order the engine already produced (heaviest first, the "No group" bucket last — never re-sorted
/// here): the group's `MuscleGroup+UI` symbol in its tint, name, absolute amount (hard sets per
/// week under `.hardSets`, issue #506; tonnage otherwise) and, for tonnage, the percentage share
/// of the total. Hard sets show no percentage (issue #862): a set counts for several muscles, so
/// the muscles add up to more than the hard sets and a share would read against the wrong total. Tapping a row hands its group index back so the container can present the
/// per-muscle drill-down (`MuscleGroupDetailSheet`); every row, "No group" included, is tappable.
struct MuscleGroupListView: View {
    let result: TonnageDistribution.Result
    /// The athlete's preferred display unit — see `WeightUnitPreference`.
    let unit: UnitSystem
    /// What `result` adds up — decides how each row's amount reads.
    var measure: TonnageDistribution.Measure = .tonnage
    /// Hands the tapped group's index into `result.groups` back to the container.
    let onSelect: (Int) -> Void
    /// Drives the accessibility-size row variant below — see `row(_:)`.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: CapyTheme.space8) {
            ForEach(Array(result.groups.enumerated()), id: \.offset) { index, slice in
                Button {
                    onSelect(index)
                } label: {
                    row(slice, index: index)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func row(_ slice: TonnageDistribution.GroupSlice, index: Int) -> some View {
        let tint = slice.group?.tint ?? .gray
        let symbolName = slice.group?.symbolName
        let name = slice.group?.displayName ?? String(localized: "No group")
        let load = measure.formatted(slice.tonnage, unit: unit)
        let percent: String? = measure == .hardSets ? nil : "\(Int((slice.share * 100).rounded())) %"
        // The horizontal layout can't fit at accessibility Dynamic Type sizes in either direction:
        // scaling the name down truncates it to one or two letters, while letting the load value
        // wrap splits it mid-digit ("20.88" / "0 kg" reads as two numbers). So accessibility sizes
        // reflow onto two lines instead — see `accessibilityRow`.
        return VStack(alignment: .leading, spacing: CapyTheme.space8) {
            if dynamicTypeSize.isAccessibilitySize {
                accessibilityRow(tint: tint, symbolName: symbolName, name: name, load: load, percent: percent)
            } else {
                singleLineRow(tint: tint, symbolName: symbolName, name: name, load: load, percent: percent)
            }
            shareBar(slice.share, index: index)
        }
        .capyRaisedChipBackground()
        .contentShape(RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous))
        // One combined element (issue #114's intent) so VoiceOver reads name + load + share as a
        // single tappable row rather than three fragments — true in both layout variants.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: ([name, load] + [percent].compactMap { $0 }).joined(separator: ", ")))
        .accessibilityAddTraits(.isButton)
    }

    /// Today's single-line layout: icon, name, trailing load + percent stack, chevron. Unchanged
    /// from before accessibility sizes got their own variant.
    private func singleLineRow(
        tint: Color,
        symbolName: String?,
        name: String,
        load: String,
        percent: String?
    ) -> some View {
        HStack(spacing: CapyTheme.space12) {
            groupIcon(symbolName: symbolName, tint: tint)
            Text(name)
                .font(.body.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: CapyTheme.space8)
            VStack(alignment: .trailing, spacing: 2) {
                loadText(load).fixedSize()
                if let percent { percentText(percent) }
            }
            chevron
        }
    }

    /// The accessibility-size variant: name is free to wrap onto its own first line (never
    /// truncated), and load + percent move to a leading-aligned second line where `.fixedSize()`
    /// keeps each number intact instead of wrapping mid-digit.
    private func accessibilityRow(
        tint: Color,
        symbolName: String?,
        name: String,
        load: String,
        percent: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            HStack(spacing: CapyTheme.space12) {
                groupIcon(symbolName: symbolName, tint: tint)
                Text(name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: CapyTheme.space8)
                chevron
            }
            HStack(spacing: CapyTheme.space8) {
                loadText(load).fixedSize()
                if let percent { percentText(percent).fixedSize() }
            }
        }
    }

    private func groupIcon(symbolName: String?, tint: Color) -> some View {
        CapyIconBadge(systemImage: symbolName ?? "questionmark", tint: tint)
    }

    /// The group's share as a 6 pt horizontal bar (issue #527), scaled to the largest group so
    /// the leader fills the track; the fill grows in when the list appears.
    private func shareBar(_ share: Double, index: Int) -> some View {
        let largest = result.groups.map(\.share).max() ?? 0
        let fraction = largest > 0 ? min(max(share / largest, 0), 1) : 0
        return Capsule()
            .fill(CapyTheme.surface)
            .frame(height: 6)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(CapyTheme.accent)
                        .frame(width: proxy.size.width * fraction)
                        .capyGrowIn(index: index, anchor: .leading)
                }
            }
            .accessibilityHidden(true)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.tertiary)
    }

    private func loadText(_ load: String) -> some View {
        Text(verbatim: load)
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(.primary)
    }

    private func percentText(_ percent: String) -> some View {
        Text(verbatim: percent)
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(.secondary)
    }
}

extension TonnageDistribution.Measure {
    /// One distribution amount as display text: "4.5 sets/wk" for hard sets per week (issue
    /// #506), "12,240 kg" for tonnage.
    func formatted(_ amount: Double, unit: UnitSystem) -> String {
        switch self {
        case .hardSets:
            String(localized: "\(IOSFormat.setsPerWeek(amount)) sets/wk")
        case .tonnage:
            "\(IOSFormat.tonnage(amount, unit: unit)) \(unit.unitLabel)"
        }
    }
}
