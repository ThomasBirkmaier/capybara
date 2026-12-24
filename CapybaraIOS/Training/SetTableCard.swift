import SwiftUI
import CapybaraTraining

/// One value of a set row, drawn as a `ValueUnitText`.
struct SetTableCell {
    let text: String
    var unit: String?
    /// A quiet second line under the value (an AMRAP plan's "5+" base).
    var detail: String?
}

/// One set row of a `SetTableCard`: its marker, its values in the card's column order, and, under
/// a done set that departed from its plan, the plan in one quiet line.
struct SetTableRow: Identifiable {
    enum Marker {
        /// A planned set, or a set of a trained day that was not done: its number in `muted`.
        case number(Int)
        /// A done set: the check in `accentText` (green is for bests only, design language §2.3).
        case done
    }

    let id: Int
    let marker: Marker
    let cells: [SetTableCell]
    /// Planned values read quiet, done ones strong (§3).
    let emphasis: CapyValueEmphasis
    var planNote: String?
}

/// The one exercise card of a planned and a trained strength session (issue #1030): the
/// strength mark of the live training view and the name, the sets' short form on the right, the
/// column captions, then one row per set separated by hairlines like every list card (§6). The
/// planned day shows its targets quiet with each set's number, the trained day what was done
/// strong behind a check. Display only: editing a plan keeps `PlanExerciseCardView`, logging the
/// live view.
struct SetTableCard<Footer: View>: View {
    let name: String
    let accent: ExerciseAccent
    let shortForm: String?
    let columns: [SetTable.Column]
    let rows: [SetTableRow]
    /// "substituted", "Skipped", "Added at the gym": quiet tags after the name.
    var tags: [CapyTag] = []
    /// A skipped exercise's rows step back.
    var isDimmed = false
    /// The one plan every done set departed from (issue #1095): it stands once under the column
    /// captions, and the rows keep their own note only for VoiceOver.
    var sharedPlanNote: String?
    @ViewBuilder var footer: () -> Footer

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The marker column: the check and the set numbers line up in it.
    private var markerWidth: CGFloat { 22 }

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space8) {
                header
                if !rows.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        captions
                        if let sharedPlanNote {
                            planLine(sharedPlanNote)
                                .padding(.bottom, CapyTheme.space4)
                                .accessibilityHidden(true)
                        }
                        ForEach(rows) { row in
                            divider
                            rowView(row)
                        }
                    }
                    .opacity(isDimmed ? 0.45 : 1)
                }
                footer()
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: CapyTheme.space8) {
            ExerciseAccentDot(accent: accent)
            Text(name)
                .font(.capyCardTitle)
                .foregroundStyle(CapyTheme.ink)
                .lineLimit(2)
            ForEach(tags.indices, id: \.self) { index in tags[index] }
            Spacer(minLength: CapyTheme.space8)
            if let shortForm {
                Text(verbatim: shortForm)
                    .font(.capyCaption)
                    .monospacedDigit()
                    .foregroundStyle(CapyTheme.muted)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: - Columns

    private var captions: some View {
        HStack(spacing: CapyTheme.space8) {
            Color.clear.frame(width: markerWidth, height: 1)
            ForEach(columns.indices, id: \.self) { index in
                cell(at: index) {
                    Text(caption(columns[index]))
                }
            }
        }
        .capySubhead()
        .foregroundStyle(CapyTheme.muted)
        .padding(.bottom, CapyTheme.space4)
        .accessibilityHidden(true)
    }

    private func caption(_ column: SetTable.Column) -> LocalizedStringKey {
        switch column {
        case .weight: "Weight"
        case .reps: "Reps"
        case .time: "Time"
        case .rpe: "RPE"
        }
    }

    /// The first column takes the free width and sits leading; the others are fixed and trailing,
    /// so the values stand in columns from card to card.
    @ViewBuilder
    private func cell(at index: Int, @ViewBuilder content: () -> some View) -> some View {
        if index == 0 {
            content().frame(maxWidth: .infinity, alignment: .leading)
        } else {
            content().frame(width: columnWidth, alignment: .trailing)
        }
    }

    /// The trailing columns (reps, RPE) fit "AMRAP" and "8,5"; wider at the accessibility sizes.
    private var columnWidth: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? 76 : 52
    }

    // MARK: - Rows

    /// A hairline that starts at the values, past the marker column, as in every list card.
    private var divider: some View {
        Rectangle()
            .fill(CapyTheme.separator)
            .frame(height: CapyTheme.hairlineWidth)
            .padding(.leading, markerWidth + CapyTheme.space8)
            .accessibilityHidden(true)
    }

    private func rowView(_ row: SetTableRow) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: CapyTheme.space8) {
                marker(row.marker)
                ForEach(columns.indices, id: \.self) { index in
                    cell(at: index) {
                        value(row.cells.indices.contains(index) ? row.cells[index] : SetTableCell(text: "—"),
                              emphasis: row.emphasis)
                    }
                }
            }
            if let planNote = row.planNote, sharedPlanNote == nil {
                planLine(planNote)
            }
        }
        .padding(.vertical, 2)
        .frame(minHeight: CapyTheme.rowHeight)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel(row))
    }

    /// "Plan 72.5–75 kg · 6 · RPE 6" in one quiet line, aligned with the values.
    private func planLine(_ note: String) -> some View {
        Text(verbatim: note)
            .font(.capyCaption)
            .monospacedDigit()
            .foregroundStyle(CapyTheme.muted)
            .padding(.leading, markerWidth + CapyTheme.space8)
    }

    @ViewBuilder
    private func marker(_ marker: SetTableRow.Marker) -> some View {
        switch marker {
        case let .number(number):
            Text(verbatim: "\(number)")
                .font(.capyCaption)
                .monospacedDigit()
                .foregroundStyle(CapyTheme.muted)
                .frame(width: markerWidth)
        case .done:
            Image(systemName: "checkmark")
                .font(.capyLabel.weight(.semibold))
                .foregroundStyle(CapyTheme.accentText)
                .frame(width: markerWidth)
        }
    }

    private func value(_ cell: SetTableCell, emphasis: CapyValueEmphasis) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            ValueUnitText(cell.text, unit: cell.text == "—" ? nil : cell.unit, size: .row, emphasis: emphasis)
                .lineLimit(1)
                // A range ("107.5–112.5 kg") keeps its unit at the accessibility sizes too.
                .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 0.45 : 0.7)
            if let detail = cell.detail {
                Text(verbatim: detail)
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
        }
    }

    /// "Set 2, done, 72.5 kg, 6 reps, RPE 6" and the plan when it departs.
    private func accessibilityLabel(_ row: SetTableRow) -> Text {
        let number = row.id + 1
        var parts: [String] = [String(localized: "Set \(number)")]
        if case .done = row.marker { parts.append(String(localized: "Done")) }
        for (index, column) in columns.enumerated() where row.cells.indices.contains(index) {
            let cell = row.cells[index]
            // Review CR30: an AMRAP plan's "5+" belongs to what is read ("AMRAP 5+ reps").
            let value = [cell.text, cell.unit, cell.detail].compactMap { $0 }.joined(separator: " ")
            switch column {
            case .weight, .time: parts.append(value)
            case .reps: parts.append(value == "1" ? CountText.reps(1) : String(localized: "\(value) reps"))
            case .rpe: parts.append(String(localized: "RPE \(value)"))
            }
        }
        if let planNote = row.planNote { parts.append(planNote) }
        return Text(verbatim: parts.joined(separator: ", "))
    }
}

extension SetTableCard where Footer == EmptyView {
    init(
        name: String, accent: ExerciseAccent, shortForm: String?, columns: [SetTable.Column],
        rows: [SetTableRow], tags: [CapyTag] = [], isDimmed: Bool = false, sharedPlanNote: String? = nil
    ) {
        self.init(
            name: name, accent: accent, shortForm: shortForm, columns: columns, rows: rows,
            tags: tags, isDimmed: isDimmed, sharedPlanNote: sharedPlanNote, footer: { EmptyView() }
        )
    }
}
