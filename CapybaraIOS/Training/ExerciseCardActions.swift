import SwiftUI
import CapybaraTraining

/// Forwarded closures for one exercise's session actions, used by the live training view
/// (`TrainingNowView`, `TrainingNowCard`) and its options menu.
struct ExerciseCardActions {
    /// Opens the set-logging half sheet for this set — swipe-right on the active row, "Complete
    /// set" context menu on an open non-active row.
    let openLog: (LoggedSet) -> Void
    /// Re-activates a completed set for re-logging — "Reopen set" context menu on a completed row.
    let reopen: (LoggedSet) -> Void
    /// Second parameter: Mail-style full swipe — the caller deletes without confirmation.
    /// `TrainingNowCard` asks at its set strip before it calls this (issue #1095).
    let deleteSet: (LoggedSet, Bool) -> Void
    let addSet: () -> Void
    let undoDelete: () -> Void
    let substitute: () -> Void
    /// ▶︎ on the active `.time` row: starts the hold AND opens the log sheet.
    let startHoldAndLog: (LoggedSet) -> Void
    /// Issue #415: skip this whole exercise — the caller confirms before calling this.
    let skip: () -> Void
    /// Issue #415: reverse a skip — no confirmation, non-destructive.
    let unskip: () -> Void
    /// Issue #426: opens this exercise's statistics sheet — read-only, no session state touched.
    let showStatistics: () -> Void
    /// Issue #422: removes an empty gym-added exercise — the caller confirms before calling this.
    let remove: () -> Void
    /// Issue #508: a tap on an open set — logs it as shown, or opens the sheet when the tap
    /// can't know the value (`TrainingSessionModel.canQuickLog`). The caller decides.
    let quickLog: (LoggedSet) -> Void
    /// Issue #508: a tap on a logged set — edit its values without reopening it.
    let edit: (LoggedSet) -> Void
}
