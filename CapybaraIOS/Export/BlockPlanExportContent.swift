import Foundation
import CapybaraTraining

/// The two flavors of the block PDF the export menu offers, both one weekly sheet per week
/// (`WeekSheetDocument`, rendered by `WeekSheetRows`): the printable **blank form**
/// (`BlockPlanExportContent`, issue #582) and the **filled overview**, the block report with
/// the logged values written into the set fields (`BlockReportExportContent`, issue #604).
enum BlockExportKind: Equatable {
    case blankForm
    case filledOverview
}

/// Inputs shared by both assemblers' per-set-row resolution — bundled once at the entry point
/// and threaded down instead of re-deriving per set.
struct BlockExportInputs {
    let block: TrainingBlock
    let allMetrics: [Exercise]
    let unit: UnitSystem
    let stepKg: Double
    /// Issue #734: the athlete's load curves, learned once for the whole PDF.
    var curves: LoadCurves = .standard
}

/// The one place a `SetPlan` becomes display cells — shared by the blank-form assembler
/// (`BlockPlanExportContent`) and the filled-overview assembler (`BlockReportExportContent`) so
/// the plan side of a set row (weight-suggestion range, block-frozen 1RMs first, same resolution
/// as the plan cards) is identical in both exports.
enum BlockExportSetCellBuilder {

    static func context(for exercise: PlannedExercise, unit: UnitSystem) -> ExportSetCells.Context {
        let effective = exercise.effectiveExercise
        return ExportSetCells.Context(
            target: effective?.target ?? .reps, load: effective?.load ?? .loaded, unit: unit
        )
    }

    static func planCells(
        for exercise: PlannedExercise,
        plan: SetPlan,
        row: Int,
        snapshot: StrengthSnapshot?,
        inputs: BlockExportInputs
    ) -> ExportSetCells.Cells {
        let context = context(for: exercise, unit: inputs.unit)
        // Issue #1091: a later row at the same RPE is printed at its lighter weight.
        let range = context.isLoaded ? SessionSuggestions.range(
            for: exercise, plan: plan, allMetrics: inputs.allMetrics,
            snapshot: snapshot, block: inputs.block, increment: inputs.stepKg, curves: inputs.curves,
            priorSets: SetPosition.priorSets(beforeRow: row, of: exercise)
        ) : nil
        // Review 26: a weight planned for the exercise swapped out isn't printed for the one done.
        return ExportSetCells.planCells(plan: exercise.shownPlan(plan), range: range, context: context)
    }
}

/// The block PDF's **weekly sheet** (issue #582), resolved down to plain strings: one sheet per
/// week (more only for a week with over `ExportWeekSheet.maxDaysPerSheet` strength days), the
/// week's strength days stacked, one row per exercise — or per group of identical sets — with
/// the plan and a field per set. The blank form leaves the fields empty for the pen; the block
/// report (issue #604) carries the logged values in them, a status and KPIs per day and the
/// block's KPIs on its first sheet. Rendered by `WeekSheetRows`.
struct WeekSheetDocument {
    var kind: BlockExportKind
    var title: String
    /// The display unit's label ("kg"/"lb") for the set fields' column captions.
    var weightLabel: String
    var sheets: [Sheet]

    struct Sheet: Identifiable {
        let id = UUID()
        /// 1-based position of the week in the block, and the block's week count.
        var weekNumber: Int
        var weekCount: Int
        var isDeload: Bool
        /// Small line above the week title: block name, week name and date span.
        var caption: String
        /// 1-based sheet within the week and the week's sheet count (1 for almost every week).
        var sheetNumber: Int
        var sheetCount: Int
        /// Issue #579: a coached athlete's name, printed on the "Athlete" line; nil leaves it blank.
        var athleteName: String?
        /// Issue #589: athlete, block and week as a short code (`InterchangeSheetCode`), printed on
        /// the blank form so Claude can match a scanned sheet; nil without a profile.
        var code: String?
        /// Report only, on the block's first sheet: the block-level KPIs below the week header.
        var blockSummary: BlockSummary?
        var days: [Day]

        /// Set columns every day on this sheet prints (`ExportWeekSheet.columnCount`).
        var columnCount: Int {
            ExportWeekSheet.columnCount(days.flatMap { $0.rows.map(\.setCount) })
        }

        /// The middle field's column caption ("reps", "time" or "reps/time").
        var effortCaption: String {
            ExportWeekSheet.effortCaption(days.flatMap { $0.rows.map(\.effortLabel) })
        }
    }

    /// The report's block line: its date span and the plan-vs-actual KPIs (issue #275), nil KPIs
    /// while no day is resolved yet.
    struct BlockSummary {
        var dateRange: String
        var kpi: ExportKPILine.Line?
    }

    struct Day: Identifiable {
        let id: UUID
        /// 1-based among the week's strength days ("Day 2").
        var number: Int
        var dateText: String
        var note: String?
        var rows: [Row]
        /// Report only: the day's status, KPIs and tonnage in place of the pen lines.
        var report: DayReport?
    }

    struct DayReport {
        var status: TrainingDayStatus
        /// nil for a day not resolved yet.
        var kpi: ExportKPILine.Line?
        /// "4,730 kg", nil when the day moved no external load.
        var tonnage: String?
    }

    /// One printed line: an exercise with all-identical sets, one group of an exercise whose
    /// sets differ, or (report only) sets logged beyond the plan. Only an exercise's first row
    /// names it.
    struct Row: Identifiable {
        let id = UUID()
        var exerciseName: String?
        var exerciseNote: String?
        var plan: ExportWeekSheet.PlanLabel
        var setCount: Int
        /// The middle field's label: "reps", or "time" for a hold.
        var effortLabel: String
        /// False for a pure bodyweight exercise, which gets no weight field.
        var hasWeight: Bool
        /// False for every group row but an exercise's last, so the renderer keeps an
        /// exercise's group rows together and draws its rule only under the last one.
        var endsExercise: Bool
        /// Report only: the logged values per set field, in order. Shorter than `setCount` (or
        /// nil entries) where a set wasn't logged yet; those fields stay empty. Always empty on
        /// the blank form.
        var filled: [ExportWeekSheet.FilledSet?] = []
        /// Report only: sets logged beyond the plan, printed with an "Extra" plan cell.
        var isExtra = false
    }
}

/// The parts both weekly-sheet assemblers share, so the blank form and the report can never
/// drift apart again: how the block splits into sheets, and how an exercise becomes rows.
enum WeekSheetAssembler {

    /// The block's sheets: per week its strength days (ride days are left out, the sheet is for
    /// strength training only), numbered within the week and built by `makeDay`.
    static func sheets(
        for block: TrainingBlock,
        title: String,
        makeDay: (_ day: TrainingDay, _ number: Int) -> WeekSheetDocument.Day
    ) -> [WeekSheetDocument.Sheet] {
        let cycles = block.sortedCycles
        let athleteName = (block.profile?.isCoachedAthlete ?? false) ? block.profile?.name : nil
        let profileID = block.profile?.id
        var sheets: [WeekSheetDocument.Sheet] = []
        for (weekIndex, cycle) in cycles.enumerated() {
            let strengthDays = cycle.sortedDays.filter { !$0.isCycling }
            let days = strengthDays.enumerated().map { offset, day in makeDay(day, offset + 1) }
            let caption = weekCaption(blockTitle: title, cycle: cycle, days: strengthDays)
            let chunks = ExportWeekSheet.dayChunks(dayCount: days.count)
            for (chunkIndex, chunk) in chunks.enumerated() {
                sheets.append(WeekSheetDocument.Sheet(
                    weekNumber: weekIndex + 1,
                    weekCount: cycles.count,
                    isDeload: cycle.isDeloadWeek,
                    caption: caption,
                    sheetNumber: chunkIndex + 1,
                    sheetCount: chunks.count,
                    athleteName: athleteName,
                    code: profileID.map {
                        InterchangeSheetCode(
                            profileID: $0, blockID: block.id, weekNumber: weekIndex + 1,
                            weekID: cycle.id, strengthDayIDs: strengthDays.map(\.id)
                        ).text
                    },
                    days: Array(days[chunk])
                ))
            }
        }
        return sheets
    }

    /// "H-Block · W1 · 4–6 Dec": block, week name, and the span of the week's strength days.
    private static func weekCaption(blockTitle: String, cycle: TrainingCycle, days: [TrainingDay]) -> String {
        var parts = [blockTitle]
        if !cycle.name.isEmpty { parts.append(cycle.name) }
        let dates = days.map(\.date)
        if let first = dates.min(), let last = dates.max() {
            let style = Date.FormatStyle.dateTime.day().month(.abbreviated)
            let firstText = first.formatted(style)
            let lastText = last.formatted(style)
            parts.append(firstText == lastText ? firstText : firstText + " – " + lastText)
        }
        return parts.joined(separator: " · ")
    }

    /// The day's date and note, shared by both sheets' day headers.
    static func dateText(for day: TrainingDay) -> String {
        day.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    static func note(for day: TrainingDay) -> String? {
        let note = day.note.trimmingCharacters(in: .whitespacesAndNewlines)
        return note.isEmpty ? nil : note
    }

    private struct Line {
        let plan: ExportWeekSheet.PlanLabel
        let count: Int
        let filled: [ExportWeekSheet.FilledSet?]
        let isExtra: Bool
    }

    /// One exercise's printed rows: one per group of identical consecutive planned sets. With
    /// `logged` (the report), those values fill the groups' fields in set order and any beyond
    /// the plan follow as "Extra" rows; without it (the blank form) the fields stay empty and a
    /// log-only slot (`plannedSets == 0`, nothing preplanned) is left out.
    static func rows(
        for exercise: PlannedExercise,
        snapshot: StrengthSnapshot?,
        inputs: BlockExportInputs,
        logged: [ExportWeekSheet.FilledSet?]? = nil
    ) -> [WeekSheetDocument.Row] {
        let cells = exercise.resolvedSetPlans.enumerated().map { row, plan in
            BlockExportSetCellBuilder.planCells(
                for: exercise, plan: plan, row: row, snapshot: snapshot, inputs: inputs
            )
        }
        let groups = ExportWeekSheet.groups(cells)
        var lines: [Line]
        if let logged {
            let split = ExportWeekSheet.distribute(logged, over: groups.map(\.count))
            lines = zip(groups, split.grouped).map { group, filled in
                Line(plan: ExportWeekSheet.planLabel(for: group), count: group.count, filled: filled, isExtra: false)
            }
            let extraLabel = ExportWeekSheet.PlanLabel(
                prescription: String(localized: "Extra"), detail: String(localized: "not in the plan")
            )
            lines += split.extra.map { filled in
                Line(plan: extraLabel, count: filled.count, filled: filled, isExtra: true)
            }
        } else {
            lines = groups.map { group in
                Line(plan: ExportWeekSheet.planLabel(for: group), count: group.count, filled: [], isExtra: false)
            }
        }
        let context = BlockExportSetCellBuilder.context(for: exercise, unit: inputs.unit)
        let isTime = context.target == .time
        let note = exercise.note.trimmingCharacters(in: .whitespacesAndNewlines)
        return lines.enumerated().map { index, line in
            WeekSheetDocument.Row(
                exerciseName: index == 0 ? (exercise.displayName ?? String(localized: "Choose exercise")) : nil,
                exerciseNote: index == 0 && !note.isEmpty ? note : nil,
                plan: line.plan,
                setCount: line.count,
                effortLabel: isTime ? String(localized: "time") : String(localized: "reps"),
                hasWeight: context.load != .bodyweight,
                endsExercise: index == lines.count - 1,
                filled: line.filled,
                isExtra: line.isExtra
            )
        }
    }
}

/// Assembles the **blank form** from a planned block: per week its strength days, and per day
/// every exercise's planned sets (`resolvedSetPlans`) with the same plan cells as the plan
/// cards — the computed weight suggestion (block-frozen 1RMs first, see `OneRepMax.effective`)
/// or the manual weight, bare reps for bodyweight work, the hold for `.time` exercises —
/// grouped into rows by `ExportWeekSheet`. Usable for a block in any state. Weights leave here
/// formatted in the athlete's display unit, so the document is pure strings.
enum BlockPlanExportContent {

    static func document(
        for block: TrainingBlock,
        allMetrics: [Exercise],
        snapshots: [StrengthSnapshot],
        unit: UnitSystem,
        stepKg: Double
    ) -> WeekSheetDocument {
        let inputs = BlockExportInputs(
            block: block, allMetrics: allMetrics, unit: unit, stepKg: stepKg,
            curves: LoadCurves.learned(for: block.profile)
        )
        let title = block.name.isEmpty ? String(localized: "Block") : block.name
        let sheets = WeekSheetAssembler.sheets(for: block, title: title) { day, number in
            // Resolve the day's governing snapshot once, not once per set (same pattern as
            // `SessionSuggestions.plannedTonnage`).
            let snapshot = PhysiologyResolver.snapshot(for: day.date, in: snapshots)
            return WeekSheetDocument.Day(
                id: day.id,
                number: number,
                dateText: WeekSheetAssembler.dateText(for: day),
                note: WeekSheetAssembler.note(for: day),
                rows: day.sortedExercises.flatMap { exercise in
                    WeekSheetAssembler.rows(for: exercise, snapshot: snapshot, inputs: inputs)
                }
            )
        }
        return WeekSheetDocument(kind: .blankForm, title: title, weightLabel: unit.unitLabel, sheets: sheets)
    }
}
