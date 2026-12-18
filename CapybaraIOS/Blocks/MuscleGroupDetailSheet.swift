import SwiftUI
import CapybaraTraining

/// The per-muscle drill-down of the Statistics screen's Distribution segment (issue #297): a
/// themed `.medium` half sheet (the `OptionPickerSheet` chrome — NavigationStack + Cancel, medium
/// detent, drag indicator) presented when a `MuscleGroupListView` row is tapped. A sheet over a
/// pushed screen (issue #365), rather than the sheet-on-sheet it used to be.
///
/// Header: the muscle's name and its group total. Body: every exercise contributing to the group
/// — hard sets per week under `.hardSets` (issue #506), tonnage otherwise — via
/// `MuscleGroupBreakdown` (cross-group attribution through `Result.links`), largest first, each
/// with its attributed amount, its percentage within the group and a read-only bar in strength's
/// color (fill = exercise ÷ group total), the rows in one list card (#957). The bars are
/// decorative — each row's combined accessibility label carries the numbers.
///
/// Issue #416: when `onSelectExercise` is set, every row becomes a drill-in into that exercise's
/// own plan-vs-actual trend (the Statistics screen's Exercise segment) — tapped, it hands the
/// exercise id back and dismisses the sheet, leaving the caller to switch segments.
struct MuscleGroupDetailSheet: View {
    let result: TonnageDistribution.Result
    /// Index into `result.groups` for the tapped muscle.
    let groupIndex: Int
    /// The athlete's preferred display unit — see `WeightUnitPreference`.
    let unit: UnitSystem
    /// What `result` adds up (issue #506) — decides how the amounts read.
    var measure: TonnageDistribution.Measure = .tonnage
    /// Drill-in target (issue #416); nil = today's plain, non-tappable row.
    var onSelectExercise: ((UUID) -> Void)?

    @Environment(\.dismiss) private var dismiss

    private var group: TonnageDistribution.GroupSlice? {
        result.groups.indices.contains(groupIndex) ? result.groups[groupIndex] : nil
    }
    /// Hard sets and tonnage are strength data (#957).
    private var tint: Color { CapyTheme.strength }
    private var name: String { group?.group?.displayName ?? String(localized: "No group") }
    private var contributions: [MuscleGroupBreakdown.Contribution] {
        MuscleGroupBreakdown.contributions(in: result, groupIndex: groupIndex)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: CapyTheme.space16) {
                    header
                    if contributions.isEmpty {
                        emptyState
                    } else {
                        CapyRowGroup {
                            ForEach(Array(contributions.enumerated()), id: \.element.exerciseId) { index, item in
                                if index > 0 {
                                    CapyRowDivider()
                                }
                                exerciseRow(item)
                            }
                        }
                    }
                }
                .padding(.horizontal, CapyTheme.screenMargin)
                .padding(.vertical, CapyTheme.space16)
            }
            .background(CapyTheme.background)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: CapyTheme.space12) {
            Image(systemName: group?.group?.symbolName ?? "questionmark")
                .font(.title2)
                .foregroundStyle(CapyTheme.muted)
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.capyScreenTitle)
                    .foregroundStyle(CapyTheme.ink)
                ValueUnitText(formatted: measure.formatted(group?.tonnage ?? 0, unit: unit), size: .rowValue)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(name), \(measure.formatted(group?.tonnage ?? 0, unit: unit)) total"))
    }

    private var emptyState: some View {
        CapyEmptyState.row(
            "No contributing exercises.", systemImage: "figure.strengthtraining.traditional", framed: true
        )
    }

    // MARK: - Exercise row

    private func exerciseRow(_ contribution: MuscleGroupBreakdown.Contribution) -> some View {
        let load = measure.formatted(contribution.tonnage, unit: unit)
        let percent = "\(Int((contribution.share * 100).rounded())) %"
        // Unmodified from before issue #416 (no frame/contentShape) — the non-tappable path
        // below renders exactly this, untouched.
        let content = VStack(alignment: .leading, spacing: CapyTheme.space8) {
            HStack(spacing: CapyTheme.space8) {
                Text(contribution.name)
                    .font(.capyRowTitle)
                    .foregroundStyle(CapyTheme.ink)
                    .lineLimit(2)
                Spacer(minLength: CapyTheme.space8)
                ValueUnitText(formatted: load, size: .rowValue)
                    .fixedSize()
                if onSelectExercise != nil {
                    Image(systemName: "chevron.right")
                        .font(.capyCaption.weight(.semibold))
                        .foregroundStyle(CapyTheme.faint)
                }
            }
            HStack(spacing: CapyTheme.space12) {
                bar(fraction: contribution.share)
                Text(verbatim: percent)
                    .font(.capyCaption)
                    .monospacedDigit()
                    .foregroundStyle(CapyTheme.muted)
                    .frame(width: 46, alignment: .trailing)
            }
        }
        .capyGroupRow()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(contribution.name), \(load), \(percent) of \(name)"))

        return Group {
            if let onSelectExercise {
                Button {
                    onSelectExercise(contribution.exerciseId)
                    dismiss()
                } label: {
                    // The whole row is the target (`capyGroupRow` sets its content shape).
                    content
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(Text("Shows this exercise's trend"))
            } else {
                content
            }
        }
    }

    /// Read-only share bar: a quiet raised track with a tint fill to `fraction` of the width —
    /// the `MuscleShareSlider` track adapted without its draggable thumb. Decorative; the row's
    /// accessibility label already carries the load and percentage.
    private func bar(fraction: Double) -> some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let clamped = min(1, max(0, fraction))
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(CapyTheme.surfaceRaised)
                    .frame(height: 8)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(tint)
                    .frame(width: max(6, width * clamped), height: 8)
            }
            .frame(maxHeight: .infinity, alignment: .center)
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }
}
