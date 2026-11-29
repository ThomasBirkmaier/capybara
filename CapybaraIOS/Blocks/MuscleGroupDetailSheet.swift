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
/// with its attributed amount, its percentage within the group and a read-only capsule bar
/// (fill = exercise ÷ group total). The bars are decorative — each row's combined accessibility
/// label carries the numbers.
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
    private var tint: Color { group?.group?.tint ?? .gray }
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
                        VStack(spacing: CapyTheme.space8) {
                            ForEach(contributions, id: \.exerciseId) { exerciseRow($0) }
                        }
                    }
                }
                .padding(20)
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
                .foregroundStyle(tint)
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.primary)
                Text(verbatim: measure.formatted(group?.tonnage ?? 0, unit: unit))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(name), \(measure.formatted(group?.tonnage ?? 0, unit: unit)) total"))
    }

    private var emptyState: some View {
        Text("No contributing exercises")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, 24)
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
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Spacer(minLength: CapyTheme.space8)
                Text(verbatim: load)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize()
                if onSelectExercise != nil {
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: CapyTheme.space12) {
                bar(fraction: contribution.share)
                Text(verbatim: percent)
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 46, alignment: .trailing)
            }
        }
        .capyRaisedChipBackground()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(contribution.name), \(load), \(percent) of \(name)"))

        return Group {
            if let onSelectExercise {
                Button {
                    onSelectExercise(contribution.exerciseId)
                    dismiss()
                } label: {
                    // frame/contentShape go on the label, AFTER capyRaisedChipBackground's own
                    // padding — a RoundedRectangle matching the chip's own corner radius, so the
                    // hit area is exactly the visible chip rather than overshooting it.
                    content
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(Text("Shows this exercise's trend"))
            } else {
                content
            }
        }
    }

    /// Read-only share bar: a quiet capsule track with a tint fill to `fraction` of the width —
    /// the `MuscleShareSlider` capsule adapted without its draggable thumb. Decorative; the row's
    /// accessibility label already carries the load and percentage.
    private func bar(fraction: Double) -> some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let clamped = min(1, max(0, fraction))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 8)
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [tint, tint.opacity(0.55)],
                            startPoint: .leading, endPoint: .trailing
                        )
                    )
                    .frame(width: max(6, width * clamped), height: 8)
            }
            .frame(maxHeight: .infinity, alignment: .center)
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }
}
