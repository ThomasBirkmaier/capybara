import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `SessionPeekResolver`: when a tab's first page shows the "Resume" bar (issues #178, #1097),
/// and what the bar says about the session.
@MainActor
@Suite("SessionPeekResolver")
struct SessionPeekResolverTests {

    private let someState = ActiveWorkoutState.running(dayId: UUID(), startedAt: Date())

    @Test("A session whose screen isn't on this tab shows the bar")
    func sr_5e29a6a8_ak_tj6j_showsWhenTheScreenIsElsewhere() {
        #expect(SessionPeekResolver.shouldShowPeek(state: someState, sessionTab: nil, on: .start))
        #expect(SessionPeekResolver.shouldShowPeek(state: someState, sessionTab: .planning, on: .start))
        #expect(SessionPeekResolver.shouldShowPeek(state: someState, sessionTab: .start, on: .progress))
    }

    @Test(
        """
        Shows the bar for a RUNNING state too, with no isRunning gate: a ride left running while the \
        rider looks at another tab still leads back, and issue #319 pauses an orphaned running state \
        at launch (CrashedSessionNormalizer).
        """
    )
    func sr_5e29a6a8_ak_tj6j_showsForARunningState() {
        let runningState = ActiveWorkoutState.running(dayId: UUID(), startedAt: Date())
        #expect(runningState.isRunning)
        #expect(SessionPeekResolver.shouldShowPeek(state: runningState, sessionTab: .ride, on: .start))
    }

    @Test("A paused session shows the bar")
    func sr_5e29a6a8_ak_tj6j_showsForAPausedState() {
        let paused = ActiveWorkoutState.running(dayId: UUID(), startedAt: Date()).paused(at: Date())
        #expect(!paused.isRunning)
        #expect(SessionPeekResolver.shouldShowPeek(state: paused, sessionTab: nil, on: .ride))
    }

    @Test("No session → hidden")
    func sr_5e29a6a8_ak_tj6j_noStateHidden() {
        for tab in AppTab.allCases {
            #expect(!SessionPeekResolver.shouldShowPeek(state: nil, sessionTab: nil, on: tab))
            #expect(!SessionPeekResolver.shouldShowPeek(state: nil, sessionTab: tab, on: tab))
        }
    }

    @Test("The tab that shows the session's screen → hidden")
    func sr_5e29a6a8_ak_tj6j_shownHereHidden() {
        for tab in AppTab.allCases {
            #expect(!SessionPeekResolver.shouldShowPeek(state: someState, sessionTab: tab, on: tab))
        }
    }

    // MARK: - Status

    private func exercise(
        on day: TrainingDay, done: Int, open: Int, skipped: Bool = false, context: ModelContext
    ) {
        let exercise = PlannedExercise()
        exercise.sortOrder = day.exercises.count
        if skipped { exercise.status = .skipped }
        context.insert(exercise)
        exercise.day = day
        for index in 0..<(done + open) {
            let set = LoggedSet()
            set.setIndex = index
            if index < done {
                set.weight = 60
                set.reps = 5
                set.completedAt = Date()
            }
            context.insert(set)
            set.exercise = exercise
        }
    }

    @Test("A strength session counts its sets done of all sets, skipped exercises left out")
    func sr_5e29a6a8_ak_dsg0_strengthCountsSets() throws {
        let container = try TestSchema.makeContainer()
        let day = TrainingDay()
        container.mainContext.insert(day)
        exercise(on: day, done: 3, open: 0, context: container.mainContext)
        exercise(on: day, done: 2, open: 2, context: container.mainContext)
        exercise(on: day, done: 1, open: 3, skipped: true, context: container.mainContext)
        #expect(SessionPeekResolver.status(of: day) == .strength(done: 5, total: 7))
    }

    @Test("A strength session before its first set reads 0 of all sets")
    func sr_5e29a6a8_ak_dsg0_strengthNothingDoneYet() throws {
        let container = try TestSchema.makeContainer()
        let day = TrainingDay()
        container.mainContext.insert(day)
        exercise(on: day, done: 0, open: 4, context: container.mainContext)
        #expect(SessionPeekResolver.status(of: day) == .strength(done: 0, total: 4))
    }

    @Test("A planned ride shows its name; one no longer planned shows no bar")
    func sr_5e29a6a8_ak_dsg0_rideByNameOnlyWhilePlanned() throws {
        let container = try TestSchema.makeContainer()
        let day = TrainingDay()
        day.sessionType = .cycling
        day.rideName = "Threshold 3 × 8"
        container.mainContext.insert(day)
        #expect(SessionPeekResolver.status(of: day) == .ride(name: "Threshold 3 × 8"))
        day.status = .completed
        #expect(SessionPeekResolver.status(of: day) == nil)
    }
}
