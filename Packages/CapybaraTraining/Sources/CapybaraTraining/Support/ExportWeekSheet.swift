import Foundation

/// The pure decisions behind the block PDF's **weekly sheet** (issue #582): one A4 sheet per
/// week, the strength days stacked, one row per exercise (or per group of identical sets) with
/// the plan on the left and the sets side by side as fields. The blank form leaves the fields
/// for the pen; the block report (issue #604) writes the logged values into them. The app shell
/// draws the rows; how sets group into rows, what the plan cell says, how a week splits over
/// sheets and how tall a row may be are decided here so they stay headless-testable. Like
/// `ExportSetCells`, its strings are plain, non-localized print output.
nonisolated public enum ExportWeekSheet {

    /// A run of consecutive sets with identical plan cells — printed as one row with `count`
    /// set fields. An exercise whose sets are all alike is a single group.
    public struct SetGroup: Equatable, Sendable {
        public var count: Int
        public var cells: ExportSetCells.Cells

        public init(count: Int, cells: ExportSetCells.Cells) {
            self.count = count
            self.cells = cells
        }
    }

    /// The plan cell's two lines: the prescription ("4 × 6", "1 × AMRAP", "3 × 0:45") and the
    /// load/effort detail ("75–80 kg · RPE 7", "BW · RPE 8"), empty when neither is set.
    public struct PlanLabel: Equatable, Sendable {
        public var prescription: String
        public var detail: String

        public init(prescription: String, detail: String) {
            self.prescription = prescription
            self.detail = detail
        }
    }

    /// The most days one sheet holds; a longer week is split over several sheets.
    public static let maxDaysPerSheet = 4

    /// The most set fields one row holds, so a set column always stays wide enough to write in.
    /// A longer run of identical sets continues on the next row (10 × 3 → 6 + 4).
    public static let maxSetsPerRow = 6

    /// Placeholder `ExportSetCells` uses for an empty cell.
    private static let missing = "—"

    /// Collapses an exercise's planned sets into runs of consecutive identical sets, in order.
    /// Only neighbours merge: 1×1, 2×2, then another single stays three groups, so the sheet
    /// reads exactly in the order the sets are done. A run longer than `maxPerRow` splits into
    /// several groups of the same cells.
    public static func groups(_ sets: [ExportSetCells.Cells], maxPerRow: Int = maxSetsPerRow) -> [SetGroup] {
        var result: [SetGroup] = []
        for cells in sets {
            if let last = result.last, last.cells == cells, last.count < max(1, maxPerRow) {
                result[result.count - 1].count += 1
            } else {
                result.append(SetGroup(count: 1, cells: cells))
            }
        }
        return result
    }

    /// One set field as the block report fills it in: the logged weight without its unit (the
    /// column caption carries "kg"/"lb"), the reps or hold, and the RPE.
    public struct FilledSet: Equatable, Sendable {
        public var weight: String
        public var effort: String
        public var rpe: String

        public init(weight: String, effort: String, rpe: String) {
            self.weight = weight
            self.effort = effort
            self.rpe = rpe
        }
    }

    /// A field for a planned set that was never done: dashes in all three boxes.
    public static let notDone = FilledSet(weight: missing, effort: missing, rpe: missing)

    /// A logged set's cells (`ExportSetCells.actualCells`) as field values. Only a trailing
    /// " <unitLabel>" is dropped, so "82.5 kg" reads "82.5", "+10 kg" reads "+10" and "BW" stays.
    /// A value the set didn't record (no RPE given) leaves its box empty: "—" is reserved for a
    /// planned set not done (`notDone`), as the legend says.
    public static func filledSet(_ cells: ExportSetCells.Cells, unitLabel: String) -> FilledSet {
        let suffix = " " + unitLabel
        let weight = cells.weight.hasSuffix(suffix) ? String(cells.weight.dropLast(suffix.count)) : cells.weight
        func recorded(_ value: String) -> String { value == missing ? "" : value }
        return FilledSet(weight: recorded(weight), effort: recorded(cells.reps), rpe: recorded(cells.rpe))
    }

    /// An exercise's field values for the report, from its logged sets in set order (nil for a
    /// set not done: skipped, or a pre-created row nobody checked off). On a resolved day every
    /// planned set gets a field and a set not done reads `notDone`; a not-done row beyond the
    /// plan is dropped, so it never prints as an "Extra" row of dashes. On a day not trained yet
    /// a set not done stays an empty field, and trailing ones are dropped for the same reason.
    public static func fieldValues(
        _ logged: [FilledSet?], plannedCount: Int, dayIsResolved: Bool
    ) -> [FilledSet?] {
        var values = logged
        if dayIsResolved {
            values = values.map { $0 ?? notDone }
            if values.count < plannedCount {
                values += Array(repeating: notDone, count: plannedCount - values.count)
            }
            while values.count > plannedCount, values.last == notDone { values.removeLast() }
        } else {
            while let last = values.last, last == nil { values.removeLast() }
        }
        return values
    }

    /// Hands an exercise's logged values, in set order, to its printed rows: the first
    /// `groupCounts[0]` values fill the first group's fields, the next ones the second group's,
    /// and so on. A group may get fewer values than it has fields (a day still in progress); its
    /// remaining fields stay empty. Values beyond the plan become `extra` rows of at most
    /// `maxPerRow` fields each.
    public static func distribute<Value>(
        _ values: [Value], over groupCounts: [Int], maxPerRow: Int = maxSetsPerRow
    ) -> (grouped: [[Value]], extra: [[Value]]) {
        var start = 0
        var grouped: [[Value]] = []
        for count in groupCounts {
            let end = min(values.count, start + max(0, count))
            grouped.append(start < end ? Array(values[start..<end]) : [])
            start += max(0, count)
        }
        var extra: [[Value]] = []
        var index = start
        let chunk = max(1, maxPerRow)
        while index < values.count {
            let end = min(values.count, index + chunk)
            extra.append(Array(values[index..<end]))
            index = end
        }
        return (grouped, extra)
    }

    /// The plan cell for one group. Missing values ("—") are left out of the detail line
    /// rather than printed as dashes.
    public static func planLabel(for group: SetGroup) -> PlanLabel {
        let prescription = "\(group.count) × \(group.cells.reps)"
        var parts: [String] = []
        if group.cells.weight != missing { parts.append(group.cells.weight) }
        if group.cells.rpe != missing { parts.append("RPE \(group.cells.rpe)") }
        return PlanLabel(prescription: prescription, detail: parts.joined(separator: " · "))
    }

    /// How many set columns a sheet prints: the largest group anywhere on it, so every day on
    /// the sheet lines up. At least one, so an empty sheet still has a well-formed table.
    public static func columnCount(_ groupCounts: [Int]) -> Int {
        max(1, groupCounts.max() ?? 1)
    }

    /// Splits a week's `dayCount` strength days over sheets of at most `maxPerSheet` days, as
    /// evenly as possible with the larger sheets first (5 → 3 + 2, 7 → 4 + 3, 9 → 3 + 3 + 3).
    /// Returns the day index ranges per sheet; no days yields no sheets.
    public static func dayChunks(dayCount: Int, maxPerSheet: Int = maxDaysPerSheet) -> [Range<Int>] {
        guard dayCount > 0, maxPerSheet > 0 else { return [] }
        let sheetCount = (dayCount + maxPerSheet - 1) / maxPerSheet
        let base = dayCount / sheetCount
        let larger = dayCount % sheetCount
        var chunks: [Range<Int>] = []
        var start = 0
        for sheet in 0..<sheetCount {
            let size = base + (sheet < larger ? 1 : 0)
            chunks.append(start..<(start + size))
            start += size
        }
        return chunks
    }

    /// The middle pen field's column caption for a sheet: "reps" or "time" when every row on it
    /// agrees, "reps/time" when it mixes both.
    public static func effortCaption(_ labels: [String]) -> String {
        let distinct = labels.reduce(into: [String]()) { result, label in
            if !result.contains(label) { result.append(label) }
        }
        return distinct.isEmpty ? "reps" : distinct.joined(separator: "/")
    }

    /// The set-row height for a sheet: the comfortable `preferred` height when all `rowCount`
    /// rows fit into `available` points, otherwise shrunk to fit but never below `minimum` (a
    /// sheet that still overflows then continues on a follow-up page of the same week).
    public static func rowHeight(
        rowCount: Int, available: Double, preferred: Double, minimum: Double
    ) -> Double {
        guard rowCount > 0, available > 0 else { return preferred }
        let fitted = available / Double(rowCount)
        return min(preferred, max(minimum, fitted))
    }

    /// The most lines an exercise note prints (issue #760): enough for a guide like "Kurzhanteln,
    /// kg je Hand. Startgewicht …", short of turning the name column into a paragraph.
    public static let maxNoteLines = 4

    /// How many lines of the exercise name and of its note the name column shows (issue #760).
    public struct NameCellFit: Equatable, Sendable {
        public var nameLines: Int
        public var noteLines: Int

        public init(nameLines: Int, noteLines: Int) {
            self.nameLines = nameLines
            self.noteLines = noteLines
        }
    }

    /// Fits an exercise's name and note into its name column of `height` points (all of the
    /// exercise's rows together, so a note wraps down beside its set groups). The name keeps up
    /// to two lines, but only one when a second would push the note out; the note gets every
    /// remaining whole line, at least one, at most what it needs (`noteLinesNeeded`, 0 = none).
    public static func nameCellFit(
        nameLinesNeeded: Int, noteLinesNeeded: Int,
        nameLineHeight: Double, noteLineHeight: Double, height: Double
    ) -> NameCellFit {
        var nameLines = min(2, max(1, nameLinesNeeded))
        let noteNeeded = min(maxNoteLines, max(0, noteLinesNeeded))
        guard noteNeeded > 0 else { return NameCellFit(nameLines: nameLines, noteLines: 0) }
        if nameLines == 2, height < 2 * nameLineHeight + noteLineHeight {
            nameLines = 1
        }
        let room = height - Double(nameLines) * nameLineHeight
        let fitting = noteLineHeight > 0 ? Int((room / noteLineHeight + 0.001).rounded(.down)) : 1
        return NameCellFit(nameLines: nameLines, noteLines: min(noteNeeded, max(1, fitting)))
    }

    /// Extra note lines per exercise out of a sheet's free space (issue #760): `missingLines`
    /// is how many lines each exercise's note lacks in its rows, `spare` the points left
    /// on the sheet below its rows. Lines go round-robin, one per exercise and pass, so the
    /// free space is shared fairly and the sheet never grows past its page.
    public static func noteGrowth(missingLines: [Int], spare: Double, lineHeight: Double) -> [Int] {
        var granted = Array(repeating: 0, count: missingLines.count)
        guard lineHeight > 0 else { return granted }
        var left = spare
        var progress = true
        while progress {
            progress = false
            for index in missingLines.indices where granted[index] < missingLines[index] {
                guard left >= lineHeight else { return granted }
                granted[index] += 1
                left -= lineHeight
                progress = true
            }
        }
        return granted
    }
}
