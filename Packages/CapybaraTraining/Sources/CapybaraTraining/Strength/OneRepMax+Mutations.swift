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
        let followers = unstartedFollowers(
            unstartedBlocks(of: profile, in: context), of: exerciseId, from: effectiveDate,
            snapshots: snapshots, calendar: calendar
        )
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
        let after = snapshots.contains { $0 === target } ? snapshots : snapshots + [target]
        follow(followers, exerciseId: exerciseId, snapshots: after, calendar: calendar)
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
            // Review 19: the value it replaces, so taking the estimate back gives the block the
            // 1RM it planned with before, not the history's.
            var before = block.pinsBeforeAdoption
            before[exerciseId, default: []].append(pins[exerciseId] ?? 0)
            block.pinsBeforeAdoption = before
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

        let followers = unstartedFollowers(
            unstartedBlocks(of: target.profile, in: context), of: exerciseId, from: target.effectiveDate,
            snapshots: snapshots, calendar: calendar
        )
        let wasEstimated = target.oneRMSources[exerciseId] == .estimated
        for block in blocks {
            var pins = block.plannedOneRepMaxes
            var before = block.pinsBeforeAdoption
            var replaced = before[exerciseId] ?? []
            if pins[exerciseId] == removedValue, let last = replaced.popLast() {
                // Review 19: what the block planned with before it took this value over, also a
                // value the history never had (a plan from Claude), and none when it had none.
                pins[exerciseId] = last > 0 ? last : nil
            } else if pins[exerciseId] == removedValue, wasEstimated, let previous {
                // Adopted before the block remembered what it replaced.
                pins[exerciseId] = previous
            } else if let index = replaced.lastIndex(of: removedValue), index > 0 {
                // An older adoption went: the one after it gives back what that one replaced.
                replaced.remove(at: index)
            } else {
                continue
            }
            before[exerciseId] = replaced.isEmpty ? nil : replaced
            block.pinsBeforeAdoption = before
            block.plannedOneRepMaxes = pins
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
        follow(followers, exerciseId: exerciseId, snapshots: snapshots, calendar: calendar)
        context.saveChanges()
    }

    /// Corrects the change-point `change` to `kilograms` on `date` (`OneRepMaxEditing.edit`): on
    /// the same day it is recorded again in place, on another day removed there first and recorded
    /// on the new one. A block that took the corrected value over (`adoptEstimate`) plans with the
    /// new one from now on, so the correction reaches the running block and deleting it later
    /// still gives the block what it planned with before (review 19).
    static func correct( // swiftlint:disable:this function_parameter_count
        _ change: OneRepMaxChange,
        to kilograms: Double,
        at date: Date,
        for exerciseId: UUID,
        profile: AthleteProfile,
        snapshots: [StrengthSnapshot],
        context: ModelContext,
        blocks: [TrainingBlock] = [],
        calendar: Calendar = .current
    ) {
        if !calendar.isDate(change.date, inSameDayAs: date) {
            removeChangePoint(
                for: exerciseId, at: change.date, snapshots: snapshots, context: context, calendar: calendar
            )
        }
        for block in blocks {
            var replaced = block.pinsBeforeAdoption[exerciseId] ?? []
            if !replaced.isEmpty, block.plannedOneRepMaxes[exerciseId] == change.kilograms {
                var pins = block.plannedOneRepMaxes
                pins[exerciseId] = kilograms
                block.plannedOneRepMaxes = pins
            } else if let index = replaced.lastIndex(of: change.kilograms), index > 0 {
                // An older adoption corrected: the one after it gives back the corrected value.
                replaced[index] = kilograms
                var before = block.pinsBeforeAdoption
                before[exerciseId] = replaced
                block.pinsBeforeAdoption = before
            }
        }
        record(
            kilograms, for: exerciseId, profile: profile, snapshots: snapshots, context: context, at: date,
            calendar: calendar
        )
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

    /// A block not trained yet that pins exactly the 1RM its start resolves to, and that day.
    private struct Follower {
        let block: TrainingBlock
        let day: Date
        let pinned: Double
    }

    /// Review 27: a block freezes its 1RMs when it is created, but until anything of it is
    /// trained it follows the history, so a 1RM test between planning and the first session
    /// reaches it. Read before a change dated `date`: every block of `profile` with nothing
    /// trained whose pin matches the value in effect on its start (or on `date`, if that comes
    /// later). A pin that differs was set on purpose, by a plan from Claude or an adopted
    /// estimate, and stays.
    private static func unstartedFollowers(
        _ blocks: [TrainingBlock], of exerciseId: UUID, from date: Date, snapshots: [StrengthSnapshot],
        calendar: Calendar
    ) -> [Follower] {
        blocks.compactMap { block in
            guard let pinned = block.plannedOneRepMaxes[exerciseId] else { return nil }
            let day = max(calendar.startOfDay(for: block.startDate), calendar.startOfDay(for: date))
            let current = PhysiologyResolver.snapshot(for: day, in: snapshots, calendar: calendar)?
                .oneRepMaxes[exerciseId]
            return current == pinned ? Follower(block: block, day: day, pinned: pinned) : nil
        }
    }

    /// The blocks of `profile` with nothing logged yet (`TrainingBlock.hasTrainingRecord`).
    private static func unstartedBlocks(of profile: AthleteProfile?, in context: ModelContext) -> [TrainingBlock] {
        guard let profile else { return [] }
        return ((try? context.fetch(FetchDescriptor<TrainingBlock>())) ?? [])
            .filter { $0.profile?.id == profile.id && !$0.hasTrainingRecord }
    }

    /// Gives each follower the value its day resolves to after the change; one whose pin the
    /// change already moved (an adoption taken back) keeps that.
    private static func follow(
        _ followers: [Follower], exerciseId: UUID, snapshots: [StrengthSnapshot], calendar: Calendar
    ) {
        for follower in followers where follower.block.plannedOneRepMaxes[exerciseId] == follower.pinned {
            var pins = follower.block.plannedOneRepMaxes
            pins[exerciseId] = PhysiologyResolver.snapshot(for: follower.day, in: snapshots, calendar: calendar)?
                .oneRepMaxes[exerciseId]
            follower.block.plannedOneRepMaxes = pins
        }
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
