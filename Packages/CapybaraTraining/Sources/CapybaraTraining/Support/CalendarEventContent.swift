import Foundation

/// Composes the title + notes text of the calendar event PASS B (EventKit, issue #392) creates
/// from a finished/skipped training day. Reads the `TrainingDay` model directly, read-only —
/// mirroring `TrainingDay+Aggregates`' own extension-on-the-model shape rather than flattening
/// the whole exercise/set tree into parameters, the way `RestTimeAnalytics`/`ExportKPILine`'s few
/// scalar inputs do — the notes body walks every exercise's every performed set, which a flat
/// argument list would make unwieldy. No SwiftData writes, no `EventKit` import: PASS B owns
/// turning these two strings into the actual `EKEvent`.
///
/// Per issue #321 (see `ExportFileName`), user-facing strings do not live in the package: every
/// label here is a plain, non-localized literal, like `ExportSetCells`/`ExportKPILine`'s own
/// fixed-appearance output — a caller that surfaces these strings in a localized context supplies
/// its own localized text instead of relying on this composer's wording.
public enum CalendarEventContent {

    /// "<block name> · <day label>" — the day label is weekday, day, abbreviated month and
    /// year. A block
    /// with no name (blank `TrainingBlock.name`, or a day whose cycle/block relationship was
    /// severed entirely) falls back to "Training" in its place, so the title is never a bare
    /// " · <date>".
    public static func title(for day: TrainingDay, locale: Locale = .current) -> String {
        let blockName = day.cycle?.block?.name ?? ""
        let name = blockName.isEmpty ? "Training" : blockName
        return "\(name) · \(dayLabel(day, locale: locale))"
    }

    private static func dayLabel(_ day: TrainingDay, locale: Locale) -> String {
        day.date.formatted(
            .dateTime.weekday(.abbreviated).day().month(.abbreviated).year().locale(locale)
        )
    }

    /// The event's notes body: one section per exercise (`sortedExercises` order, skipping an
    /// exercise with nothing actually performed) — the exercise name, then one line per PERFORMED
    /// set (set number, weight/reps or hold duration, RPE when logged) — followed by a trailing
    /// summary of the day as a whole. A day with nothing performed anywhere (no exercises, or
    /// every set skipped) falls back to a bare placeholder line rather than an empty string.
    public static func notes(for day: TrainingDay, unit: UnitSystem, locale: Locale = .current) -> String {
        let sections = day.sortedExercises.compactMap { exercise in
            exerciseSection(for: exercise, unit: unit, locale: locale)
        }
        let summary = summaryLines(for: day, unit: unit, locale: locale)
        guard !sections.isEmpty || !summary.isEmpty else {
            return "No sets logged."
        }
        var blocks = sections
        if !summary.isEmpty {
            blocks.append(summary.joined(separator: "\n"))
        }
        return blocks.joined(separator: "\n\n")
    }

    // MARK: - Per-exercise sections

    /// One exercise's section — its name followed by one line per performed set — or `nil` when
    /// nothing on this exercise was actually performed (an unlogged slot has nothing to report).
    private static func exerciseSection(
        for exercise: PlannedExercise, unit: UnitSystem, locale: Locale
    ) -> String? {
        let performed = exercise.performedSets
        guard !performed.isEmpty else { return nil }
        let name = exercise.displayName ?? "Exercise"
        let target = exercise.effectiveExercise?.target ?? .reps
        let load = exercise.effectiveExercise?.load ?? .loaded
        let lines = performed.map { set in
            setLine(set, target: target, load: load, unit: unit, locale: locale)
        }
        return ([name] + lines).joined(separator: "\n")
    }

    /// "Set <n>: <weight> <unit> × <reps> @ RPE <rpe>" for a loaded reps-targeted set; the reps
    /// slot becomes the hold duration for a `.time`-targeted set (`ExportSetCells`'s own
    /// "reps column shows the hold time" convention); a non-loaded exercise drops the weight
    /// entirely, mirroring `OneRepMaxCelebrationView`'s "<weight> <unit> × <reps>" provenance
    /// line for the loaded case. A bodyweight + weight exercise (issue #430) prefixes a positive
    /// added weight ("Set 1: +10 kg × 8"), and reads like bodyweight when it is 0. The RPE suffix is omitted
    /// entirely when unset (0 or nil) rather than a dash placeholder — this is prose, not a table cell.
    private static func setLine(
        _ set: LoggedSet, target: SetTarget, load: SetLoad, unit: UnitSystem, locale: Locale
    ) -> String {
        let number = set.setIndex + 1
        let reps = target == .time
            ? IOSFormat.hold(set.durationSeconds ?? 0)
            : "\(set.reps)"
        let value: String
        if load == .loaded {
            let weightText = "\(IOSFormat.weight(set.weight, unit: unit, locale: locale)) \(unit.unitLabel)"
            value = "\(weightText) × \(reps)"
        } else if load == .bodyweightPlus, set.weight > 0 {
            let weightText = "\(IOSFormat.addedWeight(set.weight, unit: unit, locale: locale)) \(unit.unitLabel)"
            value = "\(weightText) × \(reps)"
        } else {
            value = reps
        }
        let rpeSuffix: String
        if let rpe = set.rpe, rpe > 0 {
            rpeSuffix = " @ RPE \(IOSFormat.rpe(rpe, locale: locale))"
        } else {
            rpeSuffix = ""
        }
        return "Set \(number): \(value)\(rpeSuffix)"
    }

    // MARK: - Bottom line

    /// The day-as-a-whole summary lines, in this fixed order: tonnage, performed set count,
    /// duration, Ø time between sets, time to first set, average RPE. Each line is included only
    /// when its value exists/is non-zero — a bodyweight-only day, for instance, has no tonnage
    /// line at all (mirrors `BlockDaysList`'s and the block report's own "omit the tonnage
    /// line entirely when the day moved no external load"), and a day never finished has neither
    /// duration nor the two #269 metrics.
    private static func summaryLines(for day: TrainingDay, unit: UnitSystem, locale: Locale) -> [String] {
        var lines: [String] = []
        let tonnage = day.loggedTonnage
        if tonnage > 0 {
            let tonnageText = IOSFormat.tonnage(tonnage, unit: unit, locale: locale)
            lines.append("Tonnage: \(tonnageText) \(unit.unitLabel)")
        }
        let performedCount = day.sortedExercises.reduce(0) { $0 + $1.performedSets.count }
        if performedCount > 0 {
            lines.append("Sets: \(performedCount)")
        }
        if let duration = day.durationSeconds {
            lines.append("Duration: \(IOSFormat.stopwatch(duration))")
        }
        if let averageGap = day.averageSetGapSeconds {
            lines.append("Ø between sets: \(IOSFormat.stopwatch(averageGap))")
        }
        if let timeToFirstSet = day.timeToFirstSetSeconds {
            lines.append("First set: \(IOSFormat.stopwatch(timeToFirstSet))")
        }
        if let averageRPE = TrainingDayMetrics.averageRPE(day.exerciseResults) {
            lines.append("Avg RPE: \(IOSFormat.rpe(averageRPE, locale: locale))")
        }
        return lines
    }
}
