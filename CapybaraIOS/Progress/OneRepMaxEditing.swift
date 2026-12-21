import SwiftUI
import SwiftData
import CapybaraTraining

/// Adding, correcting and deleting one lift's 1RM entries on its page in Progress
/// (`OneRepMaxEntriesSection`, issue #978), which a coached athlete's page in Plan opens too
/// (issue #1016).
struct OneRepMaxEditing {
    let exercise: Exercise
    /// The lift's own athlete, nil while it has none (then nothing is written).
    let profile: AthleteProfile?
    let snapshots: [StrengthSnapshot]
    /// The athlete's blocks: deleting an adopted estimate gives them their frozen 1RM back.
    let blocks: [TrainingBlock]
    let context: ModelContext

    func add(_ kilograms: Double, at date: Date) {
        guard let profile else { return }
        OneRepMax.record(
            kilograms, for: exercise.id, profile: profile, snapshots: snapshots, context: context, at: date
        )
    }

    /// Corrects an existing change-point. A same-day edit just re-records the value at that date
    /// (updated in place). A moved date is a delete-then-record: the old change-point is removed
    /// first (resetting to the prior value), then the value is recorded at the new date — both
    /// steps propagate forward, so later frozen copies stay consistent.
    func edit(_ change: OneRepMax.OneRepMaxChange, to kilograms: Double, at newDate: Date) {
        guard let profile else { return }
        if !Calendar.current.isDate(change.date, inSameDayAs: newDate) {
            OneRepMax.removeChangePoint(for: exercise.id, at: change.date, snapshots: snapshots, context: context)
        }
        OneRepMax.record(
            kilograms, for: exercise.id, profile: profile, snapshots: snapshots, context: context, at: newDate
        )
    }

    /// Deleting an adopted running estimate (issue #664) also gives the athlete's blocks their
    /// frozen 1RM back, see `OneRepMax.removeChangePoint`.
    func delete(_ change: OneRepMax.OneRepMaxChange) {
        OneRepMax.removeChangePoint(
            for: exercise.id, at: change.date, snapshots: snapshots, context: context, blocks: blocks
        )
    }
}
