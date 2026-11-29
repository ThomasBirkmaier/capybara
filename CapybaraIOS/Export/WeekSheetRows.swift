import SwiftUI
import CapybaraTraining

/// Print styling for the block exports: fixed point sizes and fixed ink colors — paper is not
/// an adaptive surface, so no Dynamic Type and no dark variants — with the light-appearance
/// brand purple as the default accent; each athlete can pick another (`ExportAccent`, issue #751),
/// which reaches the views as `\.exportAccent`.
nonisolated enum ExportStyle {
    static let ink = Color(white: 0.13)
    static let secondary = Color(white: 0.42)
    static let hairline = Color(white: 0.82)
    /// CapyPurple's light-appearance value (#7B6CF6), pinned so the PDF never picks up the
    /// render environment's color scheme.
    static let accent = color(for: .purple)

    /// An athlete's sheet accent (issue #751) as a fixed sRGB color.
    static func color(for accent: ExportAccent) -> Color {
        let parts = accent.components
        return Color(.sRGB, red: parts.red, green: parts.green, blue: parts.blue)
    }

    /// The faint plan-cell tint drawn under the accent text, and its swatch in the footer legend.
    static func tint(_ accent: Color) -> Color {
        accent.opacity(0.10)
    }
}

extension EnvironmentValues {
    /// Issue #751: the accent of the week sheet being rendered, the block's athlete's choice.
    @Entry var exportAccent: Color = ExportStyle.accent
}

/// Maps a `WeekSheetDocument` onto the generic renderer's rows (issue #582), for the blank form
/// and the block report alike (issue #604): per sheet a week header that always starts a fresh
/// page (on the report's first sheet followed by the block's KPIs), then per day a header, an
/// optional day note, the table's column captions and one row per exercise (its set groups
/// stacked beside one name column). Every row has a fixed height, so the page math is exact:
/// `ExportWeekSheet.rowHeight` shrinks a full week's rows just enough to fit its sheet, and a
/// sheet too full even at the minimum height is split into two sheets of the same week (each
/// with its own headers). An exercise whose note doesn't fit grows by whole note lines only out
/// of the space left free below the sheet's rows (issue #760). Only a single day too long for a
/// whole page still continues on the next page. Ink and sizes follow `ExportStyle` (paper is not
/// themed).
enum WeekSheetRows {

    /// Tight margins: the sheet is meant to be filled in, so the table gets the width. Rows
    /// inside a day sit flush (`tightRowSpacing` 0); `rowSpacing` separates days.
    static let layout = BlockPDFRenderer.Layout(
        contentInsets: EdgeInsets(top: 30, leading: 32, bottom: 46, trailing: 32),
        rowSpacing: 12,
        tightRowSpacing: 0,
        footerGap: 12
    )

    /// Fixed row heights in points, shared by the views and the fitting math below.
    enum Metrics {
        static let weekHeader: Double = 46
        static let dayHeader: Double = 22
        static let dayNote: Double = 12
        static let blockSummary: Double = 34
        static let tableHeader: Double = 21
        static let preferredRow: Double = 23
        static let minimumRow: Double = 16
        static let nameWidth: Double = 104
        static let planWidth: Double = 78
        /// Head room against rounding so a sheet that fits never spills a single row.
        static let slack: Double = 4
    }

    /// `accent` is the block's athlete's sheet color (issue #751), handed to every row.
    static func rows(for document: WeekSheetDocument, accent: ExportAccent = .purple) -> [BlockPDFRenderer.Row] {
        let color = ExportStyle.color(for: accent)
        return plainRows(for: document).map { row in
            BlockPDFRenderer.Row(
                keepWithNext: row.keepWithNext, spacing: row.spacing, pageBreakBefore: row.pageBreakBefore
            ) {
                row.view.environment(\.exportAccent, color)
            }
        }
    }

    private static func plainRows(for document: WeekSheetDocument) -> [BlockPDFRenderer.Row] {
        guard !document.sheets.isEmpty else {
            let text = String(localized: "No strength days in this block")
            return [BlockPDFRenderer.Row { WeekSheetEmptyRow(text: text) }]
        }
        let setAreaWidth = layout.contentWidth - Metrics.nameWidth - Metrics.planWidth
        return fittingSheets(document.sheets).flatMap { sheet in
            sheetRows(sheet, setAreaWidth: setAreaWidth, weightLabel: document.weightLabel, kind: document.kind)
        }
    }

    /// Splits every sheet whose rows don't fit one page even at the minimum row height into
    /// halves (by day, recursively), then renumbers the sheets within each week.
    private static func fittingSheets(_ sheets: [WeekSheetDocument.Sheet]) -> [WeekSheetDocument.Sheet] {
        func split(_ sheet: WeekSheetDocument.Sheet) -> [WeekSheetDocument.Sheet] {
            let needed = headerHeight(for: sheet) + Double(rowCount(of: sheet)) * Metrics.minimumRow
            guard sheet.days.count > 1, needed > layout.contentHeight else { return [sheet] }
            let middle = (sheet.days.count + 1) / 2
            var first = sheet
            var second = sheet
            first.days = Array(sheet.days[..<middle])
            second.days = Array(sheet.days[middle...])
            second.blockSummary = nil
            return split(first) + split(second)
        }
        let expanded = sheets.flatMap(split)
        var perWeek: [Int: Int] = [:]
        for sheet in expanded { perWeek[sheet.weekNumber, default: 0] += 1 }
        var seen: [Int: Int] = [:]
        return expanded.map { sheet in
            var numbered = sheet
            seen[sheet.weekNumber, default: 0] += 1
            numbered.sheetNumber = seen[sheet.weekNumber] ?? 1
            numbered.sheetCount = perWeek[sheet.weekNumber] ?? 1
            return numbered
        }
    }

    private static func sheetRows(
        _ sheet: WeekSheetDocument.Sheet, setAreaWidth: Double, weightLabel: String, kind: BlockExportKind
    ) -> [BlockPDFRenderer.Row] {
        let rowHeight = fittedRowHeight(for: sheet)
        let exercises = exerciseLayouts(for: sheet, rowHeight: rowHeight)
        let columns = WeekSheetColumns(
            count: sheet.columnCount, width: setAreaWidth / Double(sheet.columnCount)
        )
        var rows: [BlockPDFRenderer.Row] = [
            BlockPDFRenderer.Row(keepWithNext: true, pageBreakBefore: true) {
                WeekSheetWeekHeader(sheet: sheet, kind: kind)
            }
        ]
        if let summary = sheet.blockSummary {
            rows.append(BlockPDFRenderer.Row(keepWithNext: true, spacing: .tight) {
                WeekSheetBlockSummary(summary: summary)
            })
        }
        for day in sheet.days {
            rows.append(BlockPDFRenderer.Row(keepWithNext: true) { WeekSheetDayHeader(day: day) })
            if let note = day.note {
                rows.append(BlockPDFRenderer.Row(keepWithNext: true, spacing: .tight) {
                    WeekSheetDayNote(note: note)
                })
            }
            // A day without rows (skipped, or no exercises) prints only its line: column
            // captions over no fields would just be noise.
            if !day.rows.isEmpty {
                rows.append(BlockPDFRenderer.Row(keepWithNext: true, spacing: .tight) {
                    WeekSheetTableHeader(columns: columns, weightLabel: weightLabel, effortCaption: sheet.effortCaption)
                })
            }
            if day.rows.isEmpty {
                let text = day.report?.status == .skipped
                    ? String(localized: "Skipped, not trained")
                    : String(localized: "No exercises")
                rows.append(BlockPDFRenderer.Row(spacing: .tight) {
                    WeekSheetEmptyRow(text: text)
                        .frame(height: rowHeight)
                })
            }
            // One renderer row per exercise, so its group rows stay together across a page
            // break and its name column (name and note) spans all of them (issue #760).
            for exercise in exercises[day.id] ?? [] {
                rows.append(BlockPDFRenderer.Row(spacing: .tight) {
                    WeekSheetExerciseBlock(block: exercise, columns: columns, weightLabel: weightLabel)
                })
            }
        }
        return rows
    }

    /// Issue #760: every exercise of the sheet with its row height and how much of its name and
    /// note the name column shows. A note wraps down beside the exercise's set groups; where
    /// that isn't enough, its rows grow by whole note lines out of the free space left below
    /// the sheet's rows (`ExportWeekSheet.noteGrowth`), so the sheet never spills to a new page.
    private static func exerciseLayouts(
        for sheet: WeekSheetDocument.Sheet, rowHeight: Double
    ) -> [UUID: [WeekSheetExerciseLayout]] {
        let fonts = WeekSheetNameFonts(rowHeight: rowHeight)
        let textWidth = Metrics.nameWidth - 2 * WeekSheetNameFonts.horizontalPadding
        let exercises = sheet.days.flatMap { day in
            exerciseRows(in: day.rows).map { (dayID: day.id, rows: $0) }
        }
        let needs = exercises.map { exercise -> (name: Int, note: Int) in
            let first = exercise.rows.first
            let name = first?.exerciseName.map { fonts.lineCount($0, font: fonts.nameFont, width: textWidth) } ?? 1
            let note = first?.exerciseNote.map { fonts.lineCount($0, font: fonts.noteFont, width: textWidth) } ?? 0
            return (min(2, name), min(ExportWeekSheet.maxNoteLines, note))
        }
        let missing = zip(exercises, needs).map { exercise, need -> Int in
            guard need.note > 0 else { return 0 }
            let needed = Double(need.name) * fonts.nameLineHeight + Double(need.note) * fonts.noteLineHeight
            let inner = Double(exercise.rows.count) * rowHeight - 2 * WeekSheetNameFonts.verticalPadding
            return max(0, Int(((needed - inner) / fonts.noteLineHeight - 0.001).rounded(.up)))
        }
        let spare = layout.contentHeight - headerHeight(for: sheet) - Double(rowCount(of: sheet)) * rowHeight
        let growth = ExportWeekSheet.noteGrowth(
            missingLines: missing, spare: max(0, spare), lineHeight: fonts.noteLineHeight
        )
        var result: [UUID: [WeekSheetExerciseLayout]] = [:]
        for (index, exercise) in exercises.enumerated() {
            let total = Double(exercise.rows.count) * rowHeight + Double(growth[index]) * fonts.noteLineHeight
            let fit = ExportWeekSheet.nameCellFit(
                nameLinesNeeded: needs[index].name, noteLinesNeeded: needs[index].note,
                nameLineHeight: fonts.nameLineHeight, noteLineHeight: fonts.noteLineHeight,
                height: total - 2 * WeekSheetNameFonts.verticalPadding
            )
            result[exercise.dayID, default: []].append(WeekSheetExerciseLayout(
                rows: exercise.rows, baseRowHeight: rowHeight,
                rowHeight: total / Double(exercise.rows.count), fit: fit, fonts: fonts
            ))
        }
        return result
    }

    /// A day's rows cut into exercises: each runs up to and including its `endsExercise` row.
    private static func exerciseRows(in rows: [WeekSheetDocument.Row]) -> [[WeekSheetDocument.Row]] {
        var result: [[WeekSheetDocument.Row]] = []
        var current: [WeekSheetDocument.Row] = []
        for row in rows {
            current.append(row)
            if row.endsExercise {
                result.append(current)
                current = []
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// The row height that fits the sheet's rows below its fixed headers (see `Metrics`).
    private static func fittedRowHeight(for sheet: WeekSheetDocument.Sheet) -> Double {
        ExportWeekSheet.rowHeight(
            rowCount: rowCount(of: sheet),
            available: layout.contentHeight - headerHeight(for: sheet),
            preferred: Metrics.preferredRow,
            minimum: Metrics.minimumRow
        )
    }

    /// Exercise rows on a sheet; an empty day still prints one "No exercises" row.
    private static func rowCount(of sheet: WeekSheetDocument.Sheet) -> Int {
        sheet.days.reduce(0) { $0 + max(1, $1.rows.count) }
    }

    /// Everything on a sheet above and between its exercise rows, plus a little slack.
    private static func headerHeight(for sheet: WeekSheetDocument.Sheet) -> Double {
        let summary = sheet.blockSummary == nil ? 0 : layout.tightRowSpacing + Metrics.blockSummary
        return sheet.days.reduce(Metrics.weekHeader + summary + Metrics.slack) { total, day in
            total + layout.rowSpacing + Metrics.dayHeader + Metrics.tableHeader
                + (day.note == nil ? 0 : Metrics.dayNote)
        }
    }

    /// Page footer: legend, a one-line instruction (the blank form's with the RPE scale), and
    /// "page / count".
    static func footer(
        kind: BlockExportKind, page: Int, pageCount: Int, accent: ExportAccent = .purple
    ) -> AnyView {
        AnyView(
            WeekSheetFooter(kind: kind, page: page, pageCount: pageCount)
                .environment(\.exportAccent, ExportStyle.color(for: accent))
        )
    }
}

/// The set columns of one sheet: how many, and each one's width in points.
struct WeekSheetColumns {
    let count: Int
    let width: Double

    /// Inner widths of the three pen fields in one set column (weight wider than reps and RPE).
    var fieldWidths: FieldWidths {
        let inner = max(0, width - 2 * WeekSheetColumns.padding - 2 * WeekSheetColumns.gap)
        let unit = inner / 2.6
        return FieldWidths(weight: unit, effort: unit * 0.8, rpe: unit * 0.8)
    }

    struct FieldWidths {
        let weight: Double
        let effort: Double
        let rpe: Double
    }

    static let padding: Double = 3
    static let gap: Double = 2
}

// MARK: - Rows

enum WeekSheetStyle {
    static let grid = Color(white: 0.88)
    static let faint = Color(white: 0.68)
}

private struct WeekSheetWeekHeader: View {
    let sheet: WeekSheetDocument.Sheet
    let kind: BlockExportKind

    @Environment(\.exportAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: sheet.caption)
                        .font(.system(size: 7.5))
                        .foregroundStyle(ExportStyle.secondary)
                        .lineLimit(1)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("Week \(sheet.weekNumber)")
                            .font(.system(size: 19, weight: .heavy))
                        Text("of \(sheet.weekCount)")
                            .font(.system(size: 9))
                            .foregroundStyle(ExportStyle.secondary)
                        if sheet.isDeload {
                            Text("Deload")
                                .font(.system(size: 6.5, weight: .bold))
                                .textCase(.uppercase)
                                .foregroundStyle(accent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .overlay(Capsule().strokeBorder(accent, lineWidth: 0.6))
                        }
                        if sheet.sheetCount > 1 {
                            Text("Sheet \(sheet.sheetNumber) of \(sheet.sheetCount)")
                                .font(.system(size: 8))
                                .foregroundStyle(ExportStyle.secondary)
                        }
                        if kind == .filledOverview {
                            Text("Report")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(accent)
                        }
                    }
                    .foregroundStyle(ExportStyle.ink)
                }
                Spacer(minLength: 12)
                // The report is no form: it names a coached athlete but draws no empty line.
                if kind == .blankForm || sheet.athleteName != nil {
                    WeekSheetWriteLine(
                        caption: String(localized: "Athlete"), width: 130, size: 8, filledIn: sheet.athleteName
                    )
                }
            }
            .padding(.bottom, 5)
            Rectangle().fill(ExportStyle.ink).frame(height: 0.8)
        }
        .frame(height: WeekSheetRows.Metrics.weekHeader, alignment: .bottom)
        .overlay(alignment: .topTrailing) {
            // Issue #589: Claude matches a scanned, hand-filled sheet to athlete, block and week
            // by this code. Only the form is filled by hand.
            if kind == .blankForm, let code = sheet.code {
                Text(verbatim: InterchangeSheetCode.label + " " + code)
                    .font(.system(size: 7.5, design: .monospaced))
                    .foregroundStyle(ExportStyle.secondary)
                    .lineLimit(1)
            }
        }
    }
}

private struct WeekSheetDayHeader: View {
    let day: WeekSheetDocument.Day

    @Environment(\.exportAccent) private var accent

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .lastTextBaseline, spacing: 8) {
                Text("Day \(day.number)")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(ExportStyle.ink)
                Text(verbatim: day.dateText)
                    .font(.system(size: 8))
                    .foregroundStyle(ExportStyle.secondary)
                Spacer(minLength: 8)
                if let report = day.report {
                    WeekSheetDayReportLine(report: report)
                } else {
                    WeekSheetWriteLine(caption: String(localized: "Done on"), width: 70, size: 6.5)
                    WeekSheetWriteLine(caption: String(localized: "Notes"), width: 190, size: 6.5)
                }
            }
            .padding(.bottom, 3)
            Rectangle().fill(accent).frame(height: 1.2)
        }
        .frame(height: WeekSheetRows.Metrics.dayHeader, alignment: .bottom)
    }
}

private struct WeekSheetDayNote: View {
    let note: String

    var body: some View {
        Text(verbatim: note)
            .font(.system(size: 7).italic())
            .foregroundStyle(ExportStyle.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: WeekSheetRows.Metrics.dayNote)
    }
}

/// A caption followed by a blank line to write on ("Done on ____").
private struct WeekSheetWriteLine: View {
    let caption: String
    let width: Double
    let size: Double
    /// Printed on the line instead of leaving it blank (issue #579: a coached athlete's name).
    var filledIn: String?

    var body: some View {
        // The caption keeps its natural width (it wrapped or collapsed to nothing in the day
        // header), and the rule is 0.8 pt: the PDF render dropped a 0.6 pt rule after "Athlete".
        HStack(alignment: .bottom, spacing: 4) {
            Text(verbatim: caption)
                .font(.system(size: size, weight: .semibold))
                .textCase(.uppercase)
                .foregroundStyle(ExportStyle.secondary)
                .lineLimit(1)
                .fixedSize()
            Color.clear
                .frame(width: width, height: size)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(ExportStyle.hairline).frame(height: 0.8)
                }
                .overlay(alignment: .bottomLeading) {
                    if let filledIn {
                        Text(verbatim: filledIn)
                            .font(.system(size: size + 1, weight: .semibold))
                            .foregroundStyle(ExportStyle.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .padding(.leading, 2)
                            .padding(.bottom, 1.5)
                            .frame(width: width, alignment: .leading)
                    }
                }
        }
    }
}

private struct WeekSheetTableHeader: View {
    let columns: WeekSheetColumns
    let weightLabel: String
    let effortCaption: String

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 0) {
                caption(String(localized: "Exercise"), width: WeekSheetRows.Metrics.nameWidth)
                caption(String(localized: "Plan"), width: WeekSheetRows.Metrics.planWidth)
                ForEach(0..<columns.count, id: \.self) { index in
                    setCaption(index + 1)
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 2)
            Rectangle().fill(ExportStyle.hairline).frame(height: 0.5)
        }
        .frame(height: WeekSheetRows.Metrics.tableHeader)
    }

    private func caption(_ text: String, width: Double) -> some View {
        Text(verbatim: text)
            .font(.system(size: 6.5, weight: .semibold))
            .foregroundStyle(ExportStyle.secondary)
            .padding(.leading, 3)
            .frame(width: width, alignment: .leading)
    }

    private func setCaption(_ number: Int) -> some View {
        let widths = columns.fieldWidths
        return VStack(spacing: 1) {
            Text("Set \(number)")
                .font(.system(size: 6.5, weight: .semibold))
                .foregroundStyle(ExportStyle.secondary)
            HStack(spacing: WeekSheetColumns.gap) {
                fieldCaption(weightLabel, width: widths.weight)
                fieldCaption(effortCaption, width: widths.effort)
                fieldCaption(String(localized: "RPE"), width: widths.rpe)
            }
        }
        .frame(width: columns.width)
        .overlay(alignment: .leading) {
            Rectangle().fill(WeekSheetStyle.grid).frame(width: 0.5)
        }
    }

    private func fieldCaption(_ text: String, width: Double) -> some View {
        Text(verbatim: text)
            .font(.system(size: 5, weight: .semibold))
            .textCase(.uppercase)
            .foregroundStyle(WeekSheetStyle.faint)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(width: width)
    }
}

private struct WeekSheetEmptyRow: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 9).italic())
            .foregroundStyle(ExportStyle.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 3)
    }
}
