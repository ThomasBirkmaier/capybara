import Foundation
import SwiftData

/// `OneRepMax` writers: recording a new 1RM value and undoing a change-point. See
/// `OneRepMax.swift` for the pure resolution queries this builds on.
public extension OneRepMax {

    /// Records an own 1RM value (nil = remove) effective from `date` (default: today), following
    /// the snapshot convention: the snapshot on that same day is updated in place, otherwise a new
    /// snapshot is created (copy of the one in effect at `date`, so other 1RMs carry over) —
    /// historical training days keep resolving against the values that were valid then.
    ///
    /// The new value is propagated forward across later snapshots that still carry the superseded
    /// value (their frozen copies), so a backfilled/changed value stays consistent up to the next
    /// explicit change. The common "record today" case has no later snapshots, so propagation is a
    /// no-op. A backfill *before* every existing snapshot supersedes nothing, so it never rewrites a
    /// later, independent change-point — an existing 1RM is only overwritten by a same-day entry.
    ///
    /// `source` tags the provenance of this write: `.entered` (default — manual Settings entry or
    /// the real lifted weight) or `.projected` (an adopted RPE-table estimate, see
    /// `SessionLogStore.adoptRecord`). `nil` clears the value and its source together.
    @discardableResult
    static func record(
        _ value: Double?,
        for exerciseId: UUID,
        profile: AthleteProfile,
        snapshots: [StrengthSnapshot],
        context: ModelContext,
        at date: Date? = nil,
        calendar: Calendar = .current,
        now: Date = Date(),
        source: OneRMSource = .entered
    ) -> StrengthSnapshot {
        let effectiveDate = date ?? now
        // The value being replaced (for the forward propagation below), read before mutating. It is
        // the value genuinely inherited from the PAST — an existing same-day snapshot's current
        // value, or the most recent *strictly-earlier* snapshot. Never a future-fallback (as
        // `PhysiologyResolver.snapshot(for:)` would give): a value only propagates forward if a
        // later snapshot merely copied it, and a pre-history backfill copies nothing forward.
        let target: StrengthSnapshot
        let superseded: Double?
        if let sameDay = snapshots.first(
            where: { calendar.isDate($0.effectiveDate, inSameDayAs: effectiveDate) }
        ) {
            target = sameDay
            superseded = sameDay.oneRepMaxes[exerciseId]
        } else {
            let prior = snapshots
                .filter { $0.effectiveDate < effectiveDate }
                .max { $0.effectiveDate < $1.effectiveDate }
            superseded = prior?.oneRepMaxes[exerciseId]

            // Carry-over uses the date-resolved snapshot (future-fallback included) so a
            // pre-history snapshot still gets the other 1RMs; this exercise's own value is set below.
            let base = PhysiologyResolver.snapshot(for: effectiveDate, in: snapshots)
            let snapshot = StrengthSnapshot()
            snapshot.effectiveDate = effectiveDate
            if let base {
                snapshot.oneRepMaxes = base.oneRepMaxes
                snapshot.oneRMSources = base.oneRMSources
            }
            snapshot.profile = profile
            context.insert(snapshot)
            target = snapshot
        }

        var maxes = target.oneRepMaxes
        maxes[exerciseId] = value
        target.oneRepMaxes = maxes

        var sources = target.oneRMSources
        sources[exerciseId] = value == nil ? nil : source
        target.oneRMSources = sources

        propagateForward(
            exerciseId, afterDate: target.effectiveDate,
            oldValue: superseded,
            new: TaggedOneRM(value: value, source: value == nil ? nil : source),
            in: snapshots
        )
        context.saveChanges()
        return target
    }

    /// Adopts the running estimate (`OneRepMaxEstimate`, issue #664) as the working 1RM of
    /// `exerciseId`, tagged `.estimated`: a dated value from `date` on (today when nil; the
    /// session passes the training day's date when that lies in the past, so the day being
    /// trained resolves it). A block freezes its 1RMs at creation
    /// (`TrainingBlock.plannedOneRepMaxes`), so the value also replaces the pin of `block` — the
    /// running block the athlete is about to train — or its weights would keep following the old
    /// value. The pin carries no date: it counts for the whole block, so the statistics of its
    /// days already trained read against the new value too (accepted, issue #664). A block
    /// without pins already follows the snapshots and is left alone. Deleting the dated value
    /// again (`removeChangePoint(…blocks:)`) puts the pin back.
    @discardableResult
    static func adoptEstimate(
        _ value: Double,
        for exerciseId: UUID,
        profile: AthleteProfile,
        snapshots: [StrengthSnapshot],
        context: ModelContext,
        block: TrainingBlock? = nil,
        at date: Date? = nil,
        calendar: Calendar = .current,
        now: Date = Date()
    ) -> StrengthSnapshot {
        if let block, !block.plannedOneRepMaxes.isEmpty {
            var pins = block.plannedOneRepMaxes
            pins[exerciseId] = value
            block.plannedOneRepMaxes = pins
        }
        return record(
            value, for: exerciseId, profile: profile, snapshots: snapshots, context: context,
            at: date, calendar: calendar, now: now, source: .estimated
        )
    }

    /// Deletes one change-point of an exercise's 1RM history: the value effective from the snapshot
    /// on `date` is reset to whatever was in effect just before it (removed entirely when it was the
    /// earliest value), and that reset is propagated forward across later snapshots carrying the
    /// removed value. Undoes a mistaken entry without disturbing genuinely separate later changes.
    /// The restored value's own source is restored alongside it (or cleared entirely when the
    /// removed point was the earliest — no value left behind means no source either).
    ///
    /// An adopted running estimate (`.estimated`) also replaced the frozen 1RM of the block that
    /// was running (`adoptEstimate`). Each of `blocks` that still pins exactly the removed value
    /// gets the restored one back, so undoing the adoption undoes it for the block too.
    static func removeChangePoint(
        for exerciseId: UUID,
        at date: Date,
        snapshots: [StrengthSnapshot],
        context: ModelContext,
        blocks: [TrainingBlock] = [],
        calendar: Calendar = .current
    ) {
        guard let target = snapshots.first(
            where: { calendar.isDate($0.effectiveDate, inSameDayAs: date) }
        ), let removedValue = target.oneRepMaxes[exerciseId] else { return }

        let previousSnapshot = snapshots
            .filter { $0.effectiveDate < target.effectiveDate }
            .max { $0.effectiveDate < $1.effectiveDate }
        let previous = previousSnapshot?.oneRepMaxes[exerciseId]
        let previousSource = previousSnapshot?.oneRMSources[exerciseId] ?? .entered

        if let previous, target.oneRMSources[exerciseId] == .estimated {
            for block in blocks where block.plannedOneRepMaxes[exerciseId] == removedValue {
                var pins = block.plannedOneRepMaxes
                pins[exerciseId] = previous
                block.plannedOneRepMaxes = pins
            }
        }

        var maxes = target.oneRepMaxes
        maxes[exerciseId] = previous
        target.oneRepMaxes = maxes

        var sources = target.oneRMSources
        sources[exerciseId] = previous == nil ? nil : previousSource
        target.oneRMSources = sources

        propagateForward(
            exerciseId, afterDate: target.effectiveDate,
            oldValue: removedValue,
            new: TaggedOneRM(value: previous, source: previous == nil ? nil : previousSource),
            in: snapshots
        )
        context.saveChanges()
    }

    /// Removes every trace of an exercise from the 1RM history: its value AND its provenance
    /// source, across all snapshots. Called when the exercise itself is deleted, so no orphaned
    /// entry keyed by a dead id lingers in either blob.
    static func removeExercise(
        _ exerciseId: UUID,
        snapshots: [StrengthSnapshot],
        context: ModelContext
    ) {
        for snapshot in snapshots
        where snapshot.oneRepMaxes[exerciseId] != nil || snapshot.oneRMSources[exerciseId] != nil {
            var maxes = snapshot.oneRepMaxes
            maxes[exerciseId] = nil
            snapshot.oneRepMaxes = maxes

            var sources = snapshot.oneRMSources
            sources[exerciseId] = nil
            snapshot.oneRMSources = sources
        }
        context.saveChanges()
    }

    /// A 1RM value paired with its source — the "after" side of a `propagateForward` transition,
    /// so the value and its provenance travel forward together. The "before" side only ever needs
    /// the value (see `propagateForward`'s `oldValue`): the stop condition and the guard below
    /// compare values only, matching `changePoints`'s value-only collapsing, so the superseded
    /// source is never consulted.
    private struct TaggedOneRM {
        let value: Double?
        let source: OneRMSource?
    }

    /// Carries `new` forward from `afterDate` across every later snapshot that still holds the
    /// `oldValue` copy for `exerciseId`, stopping at the first snapshot with a different
    /// (explicitly changed) value. A nil value removes the key. No-op when nothing actually
    /// changed. The stop condition checks the **value** only, matching `changePoints`'s
    /// value-only collapsing — a later snapshot that independently re-recorded the same value under
    /// a different source is (like `changePoints`) treated as an unchanged copy and has its source
    /// carried along too.
    private static func propagateForward(
        _ exerciseId: UUID,
        afterDate: Date,
        oldValue: Double?,
        new: TaggedOneRM,
        in snapshots: [StrengthSnapshot]
    ) {
        guard oldValue != new.value else { return }
        let later = snapshots
            .filter { $0.effectiveDate > afterDate }
            .sorted { $0.effectiveDate < $1.effectiveDate }
        for snapshot in later {
            guard snapshot.oneRepMaxes[exerciseId] == oldValue else { break }
            var maxes = snapshot.oneRepMaxes
            maxes[exerciseId] = new.value
            snapshot.oneRepMaxes = maxes

            var sources = snapshot.oneRMSources
            sources[exerciseId] = new.source
            snapshot.oneRMSources = sources
        }
    }
}
