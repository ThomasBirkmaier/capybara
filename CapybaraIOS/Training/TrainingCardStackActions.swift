import SwiftUI
import CapybaraTraining

/// Forwarded closures for a session's set and exercise actions, handed from
/// `TrainingSessionScreen` to the live training view (`TrainingNowView`).
struct TrainingCardStackActions {
    /// Opens the set-logging half sheet for this set (swipe-right / context-menu "Complete set").
    let openLog: (LoggedSet, PlannedExercise) -> Void
    /// Re-activates a completed set for re-logging (context-menu "Reopen set").
    let reopen: (LoggedSet, PlannedExercise) -> Void
    let deleteSet: (LoggedSet, PlannedExercise) -> Void
    let addSet: (PlannedExercise) -> Void
    let undoDelete: (PlannedExercise) -> Void
    let substitute: (PlannedExercise) -> Void
    let addExercise: () -> Void
    /// ▶︎ on the active `.time` row: starts the hold AND opens the log sheet.
    let startHoldAndLog: (LoggedSet, PlannedExercise) -> Void
    /// Issue #415: skip a whole exercise — the card confirms before calling this (issue #1095).
    let skipExercise: (PlannedExercise) -> Void
    /// Issue #415: reverse a skip — no confirmation, non-destructive.
    let unskipExercise: (PlannedExercise) -> Void
    /// Issue #426: opens the exercise's statistics sheet from the card's gear menu.
    let showStatistics: (PlannedExercise) -> Void
    /// Issue #422: removes an empty gym-added exercise — the card confirms before calling this.
    let removeExercise: (PlannedExercise) -> Void
    /// Issue #508: a tap on an open set (log as shown, or open the sheet when it can't).
    let quickLog: (LoggedSet, PlannedExercise) -> Void
    /// Issue #508: a tap on a logged set (edit it without reopening).
    let edit: (LoggedSet, PlannedExercise) -> Void
}
