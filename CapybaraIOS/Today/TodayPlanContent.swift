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
            Text("No exercises planned.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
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
    private var exerciseTable: some View {
        Grid(
            alignment: .leadingFirstTextBaseline,
            horizontalSpacing: CapyTheme.space12,
            verticalSpacing: CapyTheme.space8
        ) {
            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                GridRow {
                    nameText(line)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    setsColumn(line)
                        .fixedSize()
                    weightLabel(line.weight)
                        .fixedSize()
                        .gridColumnAlignment(.trailing)
                }
                if index < lines.count - 1 {
                    Divider().overlay(CapyTheme.separator)
                }
            }
        }
        .padding(.vertical, CapyTheme.space8)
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
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, CapyTheme.space8)
                .accessibilityElement(children: .combine)
                if index < lines.count - 1 {
                    Divider().overlay(CapyTheme.separator)
                }
            }
        }
    }

    private func nameText(_ line: TodaySessionPreview.ExerciseLine) -> some View {
        Text(line.name ?? String(localized: "Choose exercise"))
            .font(.body.weight(.semibold))
            .foregroundStyle(line.name == nil ? Color.secondary : Color.primary)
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
        .font(.subheadline)
        .monospacedDigit()
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func weightLabel(_ weight: TodaySessionPreview.Weight?) -> some View {
        switch weight {
        case .kilograms(let kilograms):
            Text(verbatim: "\(IOSFormat.weight(kilograms, unit: prefs.unit)) \(prefs.unit.unitLabel)")
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.primary)
        case .added(let kilograms):
            Text("BW \(IOSFormat.addedWeight(kilograms, unit: prefs.unit)) \(prefs.unit.unitLabel)")
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.primary)
        case .bodyweight:
            Text("BW")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityLabel(Text("Bodyweight"))
        case nil:
            Text(verbatim: "–")
                .font(.subheadline)
                .foregroundStyle(.tertiary)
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
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: CapyTheme.space8)
                    Text(verbatim: RideFormat.segmentLine(segment))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }
            if shown.count < segments.count {
                Text("+\(segments.count - shown.count) more segments")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
