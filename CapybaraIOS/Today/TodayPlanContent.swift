import SwiftUI
import CapybaraTraining

/// The read-only plan of one day as the Today tab shows it (issue #512), on its card and in the
/// preview sheet: a strength day lists its exercises in three aligned columns, name, sets
/// ("4 × 5 @ 8") and weight ("82.5 kg", "BW" or "–"), on the card as a dense list (issue #1055), a ride its
/// length, headline power and profile chart (issue #989, in place of the segment list). Pure display over `TodaySessionPreview` lines and the
/// day's ride plan; it writes nothing.
struct TodayPlanContent: View {
    let day: TrainingDay
    let lines: [TodaySessionPreview.ExerciseLine]
    /// The Today card's dense list (issue #1055): tight rows without hairlines, one line per
    /// name, a dot that marks the leading exercises. The preview sheet keeps the full table.
    var compact = false

    var prefs = WeightUnitPreference()

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Half the cap height of the row title (17 pt body: 12 pt caps), so the leading dot sits on
    /// the middle of the capitals at every text size (issue #1099; a fixed 4 pt put it about 3 pt
    /// high at the smallest size).
    @ScaledMetric(relativeTo: .body) private var capMiddle: CGFloat = 6

    var body: some View {
        if day.isCycling {
            rideContent
        } else if lines.isEmpty {
            CapyEmptyState.row("No exercises planned.", systemImage: "list.bullet")
        } else if dynamicTypeSize.isAccessibilitySize {
            stackedRows
        } else if compact {
            compactTable
        } else {
            exerciseTable
        }
    }

    // MARK: - Strength

    /// Three aligned columns (issue #583): the name on the left, the sets in one shared
    /// left-aligned column, the weight right-aligned at the end. "BW" marks a bodyweight
    /// exercise, "–" one without a planned weight, so every row ends the same way.
    /// In the preview sheet each row is at least a row tall (44 pt), with a hairline between
    /// rows (design language §6); the card uses `compactTable`.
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
                    weightLabel(line.weight, to: line.lastWeight)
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

    /// The card's dense list (issue #1055): the same three columns, but each row only as tall as
    /// its text plus 8 pt, no hairlines, and the name on one line, cut at its end (the preview
    /// sheet shows it whole). Allowed below 44 pt because no row is a tap target of its own
    /// (design language §10). A filled dot in the strength color and a semibold name mark a
    /// main lift or its variation, a faint ring every other exercise.
    private var compactTable: some View {
        Grid(
            alignment: .leadingFirstTextBaseline,
            horizontalSpacing: CapyTheme.space12,
            verticalSpacing: CapyTheme.space8
        ) {
            ForEach(lines, id: \.id) { line in
                GridRow {
                    HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                        leadingDot(line.isLeading)
                        Text(line.name ?? String(localized: "Choose exercise"))
                            .font(line.isLeading ? Font.capyRowTitle.weight(.semibold) : Font.capyRowTitle)
                            .foregroundStyle(line.name == nil ? CapyTheme.muted : CapyTheme.ink)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(-1)
                    .accessibilityElement(children: .combine)
                    .accessibilityValue(line.isLeading ? Text("Main lift") : Text(verbatim: ""))
                    setsColumn(line)
                        .fixedSize()
                    weightLabel(line.weight, to: line.lastWeight)
                        .fixedSize()
                        .gridColumnAlignment(.trailing)
                }
            }
        }
    }

    /// Sits on the name's baseline: its centre raised by half the cap height reads as centred.
    private func leadingDot(_ isLeading: Bool) -> some View {
        let lift = capMiddle
        return Circle()
            .fill(isLeading ? CapyTheme.strength : Color.clear)
            .overlay {
                if !isLeading {
                    Circle().strokeBorder(CapyTheme.faint, lineWidth: 1.2)
                }
            }
            .frame(width: 7, height: 7)
            .alignmentGuide(.firstTextBaseline) { dimension in dimension[VerticalAlignment.center] + lift }
            .accessibilityHidden(true)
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
                        weightLabel(line.weight, to: line.lastWeight)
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

    /// `last` is the run's last set's weight when later sets are planned lighter (issue #1091):
    /// then the label reads from the first to the last, "80 → 72.5 kg".
    @ViewBuilder
    private func weightLabel(_ weight: TodaySessionPreview.Weight?, to last: Double? = nil) -> some View {
        switch weight {
        // The weight is the row's value: strong, its unit small and grey (design language §3).
        case .kilograms(let kilograms):
            let first = IOSFormat.weight(kilograms, unit: prefs.unit)
            if let last {
                ValueUnitText("\(first) → \(IOSFormat.weight(last, unit: prefs.unit))", unit: prefs.unit.unitLabel)
            } else {
                ValueUnitText(first, unit: prefs.unit.unitLabel)
            }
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
        return VStack(alignment: .leading, spacing: CapyTheme.space8) {
            HStack(spacing: CapyTheme.space8) {
                if day.plannedRideSeconds > 0 {
                    CapyTag(label: RideFormat.minutes(day.plannedRideSeconds))
                }
                if let peak = TodayOverview.peakPower(of: segments) {
                    CapyTag(label: RideFormat.range(peak, unit: TargetCorridor.Metric.power.unit, none: ""))
                }
            }
            if !segments.isEmpty {
                if dynamicTypeSize.isAccessibilitySize {
                    // At these sizes the readout box can't hold the targets, and the whole list
                    // would fill the card: the plain strip, the ride's page has the list (#698).
                    RideProfileStrip(segments: segments, height: 40, profile: day.ownerPowerProfile)
                } else {
                    RideDayProfileChart(
                        segments: segments, profile: day.ownerPowerProfile, barHeight: 72, showsFTP: false
                    )
                }
            }
        }
    }
}
