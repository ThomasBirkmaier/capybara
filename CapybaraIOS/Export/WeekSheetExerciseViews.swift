import SwiftUI
import UIKit
import CapybaraTraining

// The week sheet's exercise rows (issues #582, #604), split out of `WeekSheetRows`: an
// exercise's name column spans all its set-group rows, so a long note wraps beside them
// instead of being cut after one line (issue #760).

/// One exercise's line height and name-column fit on a sheet (issue #760).
struct WeekSheetExerciseLayout {
    let rows: [WeekSheetDocument.Row]
    /// The sheet's fitted row height, which sets the font scale and the pen fields' size.
    let baseRowHeight: Double
    /// Each of the exercise's rows, grown above `baseRowHeight` when its note got extra lines.
    let rowHeight: Double
    let fit: ExportWeekSheet.NameCellFit
    let fonts: WeekSheetNameFonts

    var totalHeight: Double { rowHeight * Double(rows.count) }

    /// The name and note centred in the exercise's first row, or, when they need more room,
    /// top-aligned in as much of the exercise's height as they take.
    var nameBoxHeight: Double {
        let content = Double(fit.nameLines) * fonts.nameLineHeight + Double(fit.noteLines) * fonts.noteLineHeight
        return min(totalHeight, max(rowHeight, content + 2 * WeekSheetNameFonts.verticalPadding))
    }
}

/// The name column's fonts at a sheet's row height, and how to count their lines. The sizes
/// shrink with a row squeezed below the preferred height, so the name and note stay inside it.
struct WeekSheetNameFonts {
    static let horizontalPadding: Double = 3
    static let verticalPadding: Double = 1

    let scale: Double

    init(rowHeight: Double) {
        scale = WeekSheetRows.fontScale(rowHeight: rowHeight)
    }

    var nameSize: Double { 7.5 * scale }
    var noteSize: Double { 6 * scale }
    var nameFont: UIFont { UIFont.systemFont(ofSize: nameSize, weight: .semibold) }
    var noteFont: UIFont { UIFont.italicSystemFont(ofSize: noteSize) }
    /// A touch above UIKit's line height, so a line budgeted here never ends up cut in SwiftUI.
    var nameLineHeight: Double { Double(nameFont.lineHeight) * 1.04 }
    var noteLineHeight: Double { Double(noteFont.lineHeight) * 1.04 }

    /// Lines `text` wraps to at `width` points in `font`.
    func lineCount(_ text: String, font: UIFont, width: Double) -> Int {
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        )
        return max(1, Int((Double(bounds.height) / Double(font.lineHeight) - 0.05).rounded(.up)))
    }
}

extension WeekSheetRows {
    /// The font scale for a row squeezed below the preferred height, so the two text lines of
    /// the name and plan cells stay inside the row (at 16 pt they would spill over by ~1 pt).
    static func fontScale(rowHeight: Double) -> Double {
        min(1, max(0.85, rowHeight / Metrics.preferredRow * 1.2))
    }
}

/// One exercise: its name column (name and wrapped note) spanning all its rows, beside one
/// row per set group (issue #760).
struct WeekSheetExerciseBlock: View {
    let block: WeekSheetExerciseLayout
    let columns: WeekSheetColumns
    let weightLabel: String

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            nameCell
            VStack(spacing: 0) {
                ForEach(block.rows) { row in
                    WeekSheetExerciseRow(
                        row: row, columns: columns, weightLabel: weightLabel,
                        height: block.rowHeight, baseHeight: block.baseRowHeight
                    )
                }
            }
        }
        .frame(height: block.totalHeight)
        .overlay(alignment: .bottomLeading) {
            Rectangle().fill(WeekSheetStyle.grid).frame(width: WeekSheetRows.Metrics.nameWidth, height: 0.5)
        }
    }

    private var nameCell: some View {
        let first = block.rows.first
        return VStack(alignment: .leading, spacing: 0) {
            if let name = first?.exerciseName {
                Text(verbatim: name)
                    .font(.system(size: block.fonts.nameSize, weight: .semibold))
                    .foregroundStyle(ExportStyle.ink)
                    .lineLimit(block.fit.nameLines)
                    .minimumScaleFactor(0.7)
            }
            if let note = first?.exerciseNote {
                Text(verbatim: note)
                    .font(.system(size: block.fonts.noteSize).italic())
                    .foregroundStyle(ExportStyle.secondary)
                    .lineLimit(block.fit.noteLines)
                    .minimumScaleFactor(block.fit.noteLines == 1 ? 0.8 : 1)
                    .truncationMode(.tail)
            }
        }
        .padding(.horizontal, WeekSheetNameFonts.horizontalPadding)
        .frame(width: WeekSheetRows.Metrics.nameWidth, height: block.nameBoxHeight, alignment: .leading)
        .frame(height: block.totalHeight, alignment: .top)
    }
}

/// One set-group row beside the exercise's name column: the tinted plan cell, then per set
/// column three labelled pen fields — or a hatched cell where this row has no such set.
struct WeekSheetExerciseRow: View {
    let row: WeekSheetDocument.Row
    let columns: WeekSheetColumns
    let weightLabel: String
    /// The row's height, grown above `baseHeight` when the exercise's note needed the room.
    let height: Double
    /// The sheet's row height: fonts and pen fields keep their size in a grown row.
    let baseHeight: Double

    @Environment(\.exportAccent) private var accent

    var body: some View {
        HStack(spacing: 0) {
            planCell
            ForEach(0..<columns.count, id: \.self) { index in
                setCell(isPlanned: index < row.setCount, value: index < row.filled.count ? row.filled[index] : nil)
            }
        }
        .frame(height: height)
        .overlay(alignment: .bottom) { bottomRule }
    }

    private func fontSize(_ preferred: Double) -> Double {
        preferred * WeekSheetRows.fontScale(rowHeight: baseHeight)
    }

    private var planCell: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: row.plan.prescription)
                .font(.system(size: fontSize(8), weight: .bold).monospacedDigit())
            if !row.plan.detail.isEmpty {
                Text(verbatim: row.plan.detail)
                    .font(.system(size: fontSize(6.5), weight: .semibold).monospacedDigit())
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .foregroundStyle(row.isExtra ? ExportStyle.secondary : accent)
        .padding(.horizontal, 4)
        .frame(width: WeekSheetRows.Metrics.planWidth, height: height, alignment: .leading)
        .background(row.isExtra ? Color.clear : ExportStyle.tint(accent))
    }

    @ViewBuilder
    private func setCell(isPlanned: Bool, value: ExportWeekSheet.FilledSet?) -> some View {
        Group {
            if isPlanned {
                let widths = columns.fieldWidths
                HStack(spacing: WeekSheetColumns.gap) {
                    if row.hasWeight {
                        penField(weightLabel, value: value?.weight, width: widths.weight)
                    } else {
                        Color.clear.frame(width: widths.weight)
                    }
                    penField(row.effortLabel, value: value?.effort, width: widths.effort)
                    penField(String(localized: "RPE"), value: value?.rpe, width: widths.rpe)
                }
            } else {
                HatchShape()
                    .stroke(WeekSheetStyle.grid, lineWidth: 0.5)
                    .clipped()
            }
        }
        .frame(width: columns.width, height: height)
        .overlay(alignment: .leading) {
            Rectangle().fill(WeekSheetStyle.grid).frame(width: 0.5)
        }
    }

    /// One field: on the blank form an empty box with its faint label for the pen; on the
    /// report the logged value in it ("—" in grey for a set not done), and no label, since the
    /// column captions already name the fields.
    private func penField(_ label: String, value: String?, width: Double) -> some View {
        RoundedRectangle(cornerRadius: 2)
            .strokeBorder(ExportStyle.hairline, lineWidth: 0.6)
            .frame(width: width, height: max(8, min(height, baseHeight) - 5))
            .overlay {
                if let value {
                    Text(verbatim: value)
                        .font(.system(size: fontSize(8), weight: .semibold).monospacedDigit())
                        .foregroundStyle(value == "—" ? WeekSheetStyle.faint : ExportStyle.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(.horizontal, 1)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if value == nil, row.filled.isEmpty {
                    Text(verbatim: label)
                        .font(.system(size: 4.5))
                        .foregroundStyle(WeekSheetStyle.faint)
                        .lineLimit(1)
                        .padding(.trailing, 1.5)
                        .padding(.bottom, 1)
                }
            }
    }

    /// The rule under the row's plan and set cells; the exercise block draws the one under
    /// its name column, so an exercise's group rows read as one block.
    private var bottomRule: some View {
        Rectangle().fill(WeekSheetStyle.grid).frame(height: 0.5)
    }
}

/// Diagonal hatching for a set column a row doesn't have.
nonisolated private struct HatchShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let step: CGFloat = 4
        var x = rect.minX - rect.height
        while x < rect.maxX {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += step
        }
        return path
    }
}
