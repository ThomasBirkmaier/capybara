import Foundation

/// The record test behind the ★ of the block statistics and the exercise history: its inputs
/// (`RecordContext`), the test itself (`isRecord`), the bar it has to clear (`recordBar`) and the
/// 1RM it compares against (`recordBaseline`). Shared by `LiftProgression.points` and `ExerciseHistory.points`.
extension LiftProgression {

    /// The record-test inputs `applyActual` needs beyond the pooled sets themselves, bundled for
    /// the same reason as `LiftAxis`. Internal: `ExerciseHistory` builds the same context.
    struct RecordContext {
        let allMetrics: [Exercise]
        /// The profile's 1RM snapshots, put in order once for the whole pass (issue #702).
        let timeline: SnapshotTimeline
        /// The lift's measurements and running estimate (`recordHistory`).
        let estimate: OneRepMaxEstimate.RecordHistory
        let increment: Double
        let oneRMIncrement: Double
        let calendar: Calendar
        var testsRecords = true
    }

    /// The history the record test reads (issues #704, #708); empty for anything but a main
    /// lift, which never has a record. Shared with `ExerciseHistory`.
    static func recordHistory(
        for metric: Exercise, curves: LoadCurves = .standard, calendar: Calendar
    ) -> OneRepMaxEstimate.RecordHistory {
        metric.kind == .mainLift
            ? OneRepMaxEstimate.recordHistory(for: metric, curves: curves, calendar: calendar) : .none
    }

    /// True when one rated performed set clears `OneRepMax.newRecord` against the tracked max in
    /// force just before it (`recordBaseline`). Always false for anything but a main lift. `ref`
    /// is the set's `completedAt`, else `fallbackDate` (the day's date). Block-independent: the
    /// baseline comes from the profile's snapshots alone, so `ExerciseHistory` reuses it verbatim.
    /// As in the session (issues #704, #708), the set must clear the bar of the lift's history as
    /// of before its day (by `fallbackDate`: the history counts sets by their day's date,
    /// wherever `completedAt` fell).
    static func isRecord(
        set: LoggedSet, rpe: Double, metric: Exercise, fallbackDate: Date, context: RecordContext
    ) -> Bool {
        guard context.testsRecords, metric.kind == .mainLift else { return false }
        let ref = set.completedAt ?? fallbackDate
        guard let bar = recordBar(for: metric, ref: ref, day: fallbackDate, context: context) else { return false }
        return OneRepMax.newRecord(
            weight: set.weight, reps: set.reps, rpe: rpe, bar: bar,
            increment: context.increment, oneRMIncrement: context.oneRMIncrement
        ) != nil
    }

    /// The bar a set at `ref` on the day of `day` has to clear; nil without a tracked max before it.
    ///
    /// Ordinarily the history's bar for the tracked max of `recordBaseline` and its source. One
    /// case needs more (issue #708): a record adopted earlier that day that lies BELOW the max
    /// from before the day. That only happens when the estimate was adopted that morning (a
    /// lower max) and a set then beat it; the record overwrote the morning's value in place, so
    /// it can't be read back. The session compared that set with the best of the last six weeks
    /// (or the adopted estimate, when higher), so the ★ takes the best of the last six weeks too,
    /// never above the max from before the day.
    static func recordBar(
        for metric: Exercise, ref: Date, day: Date, context: RecordContext
    ) -> OneRepMaxEstimate.RecordBar? {
        let baseline = recordBaseline(for: metric, ref: ref, context: context)
        guard let tracked = OneRepMax.effective(for: metric, allMetrics: context.allMetrics, snapshot: baseline)
        else { return nil }
        var bar = context.estimate.bar(
            tracked: tracked, source: baseline?.oneRMSources[metric.id], before: day, calendar: context.calendar
        )
        let latest = context.timeline.latest(before: ref)
        if let latest, latest !== baseline, let adopted = latest.oneRepMaxes[metric.id], adopted < tracked,
           let recent = context.estimate.recentBest(before: day, calendar: context.calendar) {
            bar.baseline = min(tracked, recent)
        }
        return bar
    }

    /// The snapshot the record test compares a performed set against: ordinarily the latest
    /// snapshot strictly before `ref` (`set.completedAt`, or the day's date as a fallback).
    ///
    /// `OneRepMax.record` updates an existing SAME-calendar-day snapshot IN PLACE rather than
    /// creating a new one (`OneRepMax+Mutations.swift`), so when an earlier set that same day
    /// already adopted a record, the ordinary resolution above would read that adopted value back
    /// as `set`'s own baseline — the test would then compare a set against a max it just caused to
    /// be written. Detected by: the candidate sits on the same calendar day as `ref`, AND its
    /// value for `metric` carries an `OneRMSource.projected` provenance (only a same-day adopted
    /// record writes that combination). When both hold, this instead resolves against the latest
    /// snapshot strictly before the START of that calendar day, skipping the overwritten value
    /// entirely.
    ///
    /// Known remaining gap, accepted: a record adopted in an EARLIER session on the same calendar
    /// day is skipped over too, so a second same-day session may show a ★ the live celebration
    /// didn't fire for.
    ///
    /// Shared by `ExerciseHistory` (issue #431): it reads only the profile's snapshots, never a
    /// block, so the same test holds across every block an exercise was ever trained in.
    static func recordBaseline(
        for metric: Exercise, ref: Date, context: RecordContext
    ) -> StrengthSnapshot? {
        let candidate = context.timeline.latest(before: ref)
        guard let candidate,
              context.calendar.isDate(candidate.effectiveDate, inSameDayAs: ref),
              candidate.oneRMSources[metric.id] == .projected
        else {
            return candidate
        }
        return context.timeline.latest(before: context.calendar.startOfDay(for: ref))
    }
}
