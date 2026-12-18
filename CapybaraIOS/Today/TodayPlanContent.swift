import SwiftUI
import CapybaraTraining

/// The read-only plan of one day as the Today tab shows it (issue #512), on its card and in the
/// preview sheet: a strength day lists its exercises in three aligned columns, name, sets
/// ("4 × 5 @ 8") and weight ("82.5 kg", "BW" or "–"), a ride its
/// length, headline power and segments. Pure display over `TodaySessionPreview` lines and the
/// day's ride plan; it writes nothing.
struct TodayPlanContent: View {
    let day: TrainingDay
    let lines: [TodaySessionPreview.ExerciseLine]
    /// The card caps a long ride at a few segments; the preview shows them all.
    var segmentLimit: Int?

    var prefs = WeightUnitPreference()

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if day.isCycling {
            rideContent
        } else if lines.isEmpty {
            CapyEmptyState.row("No exercises planned.", systemImage: "list.bullet")
        } else if dynamicTypeSize.isAccessibilitySize {
            stackedRows
        } else {
            exerciseTable
        }
    }

    // MARK: - Strength

    /// Three aligned columns (issue #583): the name on the left, the sets in one shared
    /// left-aligned column, the weight right-aligned at the end. "BW" marks a bodyweight
    /// exercise, "–" one without a planned weight, so every row ends the same way.
    /// Each row is at least a row tall (44 pt), with a hairline between rows (design language §6).
    private var exerciseTable: some View {
        Grid(
            alignment: .leadingFirstTextBaseline,
            horizontalSpacing: CapyTheme.space12,
            verticalSpacing: 0
        ) {
            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                GridRow {
                    nameText(line)
                        .padding(.vertical, CapyTheme.space8)
                        .frame(maxWidth: .infinity, minHeight: CapyTheme.rowHeight, alignment: .leading)
                    setsColumn(line)
                        .fixedSize()
                    weightLabel(line.weight)
                        .fixedSize()
                        .gridColumnAlignment(.trailing)
                }
                if index < lines.count - 1 {
                    separator
                        .gridCellUnsizedAxes(.horizontal)
                }
            }
        }
    }

    /// The hairline between two rows of the plan.
    private var separator: some View {
        Rectangle()
            .fill(CapyTheme.separator)
            .frame(height: CapyTheme.hairlineWidth)
            .accessibilityHidden(true)
    }

    /// At accessibility text sizes three columns no longer fit: the name gets its own line and
    /// the sets and weight sit below it.
    private var stackedRows: some View {
        VStack(spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                VStack(alignment: .leading, spacing: CapyTheme.space4) {
                    nameText(line)
                    HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space12) {
                        setsColumn(line)
                        Spacer(minLength: CapyTheme.space8)
                        weightLabel(line.weight)
                    }
                }
                .padding(.vertical, CapyTheme.space8)
                .frame(maxWidth: .infinity, minHeight: CapyTheme.rowHeight, alignment: .leading)
                .accessibilityElement(children: .combine)
                if index < lines.count - 1 {
                    separator
                }
            }
        }
    }

    private func nameText(_ line: TodaySessionPreview.ExerciseLine) -> some View {
        Text(line.name ?? String(localized: "Choose exercise"))
            .font(.capyRowTitle)
            .foregroundStyle(line.name == nil ? CapyTheme.muted : CapyTheme.ink)
            .lineLimit(3)
    }

    /// One line per run of sets, so a top set with back-offs stacks instead of stretching
    /// the column.
    private func setsColumn(_ line: TodaySessionPreview.ExerciseLine) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(setsTexts(line).enumerated()), id: \.offset) { _, text in
                Text(verbatim: text)
            }
        }
        .font(.capyRowSubtitle)
        .monospacedDigit()
        .foregroundStyle(CapyTheme.muted)
    }

    @ViewBuilder
    private func weightLabel(_ weight: TodaySessionPreview.Weight?) -> some View {
        switch weight {
        // The weight is the row's value: strong, its unit small and grey (design language §3).
        case .kilograms(let kilograms):
            ValueUnitText(IOSFormat.weight(kilograms, unit: prefs.unit), unit: prefs.unit.unitLabel)
        case .added(let kilograms):
            let added = IOSFormat.addedWeight(kilograms, unit: prefs.unit)
            ValueUnitText(formatted: String(localized: "BW \(added) \(prefs.unit.unitLabel)"))
        case .bodyweight:
            Text("BW")
                .font(.capyRowValue)
                .foregroundStyle(CapyTheme.muted)
                .accessibilityLabel(Text("Bodyweight"))
        case nil:
            Text(verbatim: "–")
                .font(.capyRowValue)
                .foregroundStyle(CapyTheme.faint)
                .accessibilityLabel(Text("No weight planned"))
        }
    }

    /// "4 × 5 @ 8" per run; a top set and back-offs as "1 × 3 @ 9" and "3 × 5 @ 8", AMRAP as
    /// "5+", a hold as "3 × 0:45". Empty for a gym-added slot without planned sets.
    private func setsTexts(_ line: TodaySessionPreview.ExerciseLine) -> [String] {
        line.groups.map { group in
            let set = group.set
            var text = line.target == .time
                ? "\(group.count) × \(IOSFormat.hold(set.durationSeconds ?? 0))"
                : "\(group.count) × \(set.reps)\(set.isAMRAP(for: line.target) ? "+" : "")"
            if set.rpe > 0 { text += " @ \(IOSFormat.rpe(set.rpe))" }
            return text
        }
    }

    // MARK: - Ride

    private var segments: [RideSegment] {
        day.previewRideSegments(profile: day.ownerPowerProfile)
    }

    private var rideContent: some View {
        let segments = segments
        let shown = segmentLimit.map { Array(segments.prefix($0)) } ?? segments
        return VStack(alignment: .leading, spacing: CapyTheme.space8) {
            HStack(spacing: CapyTheme.space8) {
                if day.plannedRideSeconds > 0 {
                    CapyTag(label: RideFormat.minutes(day.plannedRideSeconds))
                }
                if let peak = TodayOverview.peakPower(of: segments) {
                    CapyTag(label: RideFormat.range(peak, unit: TargetCorridor.Metric.power.unit, none: ""))
                }
            }
            ForEach(Array(shown.enumerated()), id: \.offset) { _, segment in
                HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space12) {
                    Text(verbatim: segment.name)
                        .font(.capyRowSubtitle)
                        .foregroundStyle(CapyTheme.ink)
                        .lineLimit(1)
                    Spacer(minLength: CapyTheme.space8)
                    Text(verbatim: RideFormat.segmentLine(segment))
                        .font(.capyCaption)
                        .monospacedDigit()
                        .foregroundStyle(CapyTheme.muted)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }
            if shown.count < segments.count {
                Text("+\(segments.count - shown.count) more segments")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
        }
    }
}
