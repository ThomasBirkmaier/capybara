import Foundation
import CapybaraTraining

/// Assembles the **filled overview**, the block report (issue #604), as the same weekly sheets
/// as the blank form (`WeekSheetAssembler`): same sheets, days, rows and plan cells, with the
/// logged weight, reps and RPE written into the set fields. A planned set never done on a
/// resolved day shows dashes; sets logged beyond the plan follow as "Extra" rows; a day not
/// trained yet keeps its fields empty, apart from sets already checked off. Each day carries its
/// status, plan-vs-actual KPIs and tonnage, the first sheet the block's KPIs (single source:
/// `PlanAdherence`, issue #275). A skipped day prints its header and a "Skipped" line. Ride days
/// are left out like on the blank form. Usable for a block in any state.
enum BlockReportExportContent {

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
        let adherence = PlanAdherence.summary(days: block.allDays)
        let dayBreakdowns = Dictionary(adherence.days.map { ($0.dayID, $0) }, uniquingKeysWith: { first, _ in first })
        var sheets = WeekSheetAssembler.sheets(for: block, title: title) { day, number in
            daySection(for: day, number: number, snapshots: snapshots, inputs: inputs, breakdown: dayBreakdowns[day.id])
        }
        if !sheets.isEmpty {
            sheets[0].blockSummary = WeekSheetDocument.BlockSummary(
                dateRange: dateRange(for: block),
                // No resolved day at all ⇒ no KPIs, mirroring the in-app no-empty-shells rule.
                kpi: adherence.days.isEmpty ? nil : kpiLine(for: adherence)
            )
        }
        return WeekSheetDocument(kind: .filledOverview, title: title, weightLabel: unit.unitLabel, sheets: sheets)
    }

    private static func kpiLine(for summary: PlanAdherence.Summary) -> ExportKPILine.Line {
        ExportKPILine.format(
            completion: summary.planCompletion,
            extraExercises: summary.extraExercises,
            extraSets: summary.extraSets,
            fullRepsSets: summary.fullRepsSets,
            repsComparedSets: summary.repsComparedSets,
            rpeDeviation: summary.rpeDeviation
        )
    }

    private static func kpiLine(for breakdown: PlanAdherence.DayBreakdown) -> ExportKPILine.Line {
        ExportKPILine.format(
            completion: breakdown.planCompletion,
            extraExercises: breakdown.extraExercises,
            extraSets: breakdown.extraSets,
            fullRepsSets: breakdown.fullRepsSets,
            repsComparedSets: breakdown.repsComparedSets,
            rpeDeviation: breakdown.rpeDeviation
        )
    }

    /// "21 Oct 2026 – 25 Nov 2026" over all the block's days, empty for a block without days.
    private static func dateRange(for block: TrainingBlock) -> String {
        let dates = block.allDays.map(\.date)
        guard let first = dates.min(), let last = dates.max() else { return "" }
        return first.formatted(date: .abbreviated, time: .omitted)
            + " – " + last.formatted(date: .abbreviated, time: .omitted)
    }

    private static func daySection(
        for day: TrainingDay,
        number: Int,
        snapshots: [StrengthSnapshot],
        inputs: BlockExportInputs,
        breakdown: PlanAdherence.DayBreakdown?
    ) -> WeekSheetDocument.Day {
        let status = day.status
        // A resolved day (.completed/.skipped) always has a breakdown; a still-.planned day has
        // none. A skipped day keeps its honest figures (0 % where sets were planned).
        let report = WeekSheetDocument.DayReport(
            status: status,
            kpi: breakdown.map { kpiLine(for: $0) },
            tonnage: day.loggedTonnage > 0
                ? "\(IOSFormat.tonnage(day.loggedTonnage, unit: inputs.unit)) \(inputs.unit.unitLabel)"
                : nil
        )
        var rows: [WeekSheetDocument.Row] = []
        if status != .skipped {
            let snapshot = PhysiologyResolver.snapshot(for: day.date, in: snapshots)
            rows = day.sortedExercises.flatMap { exercise in
                WeekSheetAssembler.rows(
                    for: exercise, snapshot: snapshot, inputs: inputs,
                    logged: loggedValues(for: exercise, dayIsResolved: status == .completed, inputs: inputs)
                )
            }
        }
        return WeekSheetDocument.Day(
            id: day.id,
            number: number,
            // With the year: a report also covers imported history and blocks across New Year.
            dateText: day.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year()),
            note: WeekSheetAssembler.note(for: day),
            rows: rows,
            report: report
        )
    }

    /// The exercise's logged sets as field values (`ExportWeekSheet.fieldValues`). A set counts
    /// as done when it isn't skipped and, on a day not finished yet, was actually recorded (the
    /// session pre-creates rows with reps filled in).
    private static func loggedValues(
        for exercise: PlannedExercise, dayIsResolved: Bool, inputs: BlockExportInputs
    ) -> [ExportWeekSheet.FilledSet?] {
        let context = BlockExportSetCellBuilder.context(for: exercise, unit: inputs.unit)
        let logged: [ExportWeekSheet.FilledSet?] = exercise.sortedLoggedSets.map { set in
            guard !set.isSkipped, dayIsResolved || set.holdsRecordedValue else { return nil }
            let cells = ExportSetCells.actualCells(
                reps: set.reps, rpe: set.rpe, weight: set.weight, durationSeconds: set.durationSeconds,
                context: context
            )
            return ExportWeekSheet.filledSet(cells, unitLabel: inputs.unit.unitLabel)
        }
        return ExportWeekSheet.fieldValues(
            logged, plannedCount: exercise.resolvedSetPlans.count, dayIsResolved: dayIsResolved
        )
    }
}
