import SwiftUI
import SwiftData
import CapybaraTraining

/// One exercise's charts from the block page's lists (issue #980): the exercise's name as the
/// title, "Block | All time" as chips, below them the block's plan-vs-actual trend or the
/// exercise's whole history. Opened for one exercise, so there is no exercise menu; an exercise
/// the block doesn't plan shows its whole history only.
struct BlockExerciseScreen: View {
    let blockID: UUID
    let exerciseID: UUID

    @Query private var blocks: [TrainingBlock]
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    private var prefs = WeightUnitPreference()

    @State private var scope: LiftProgressionScope = .block

    init(blockID: UUID, exerciseID: UUID) {
        self.blockID = blockID
        self.exerciseID = exerciseID
    }

    private var block: TrainingBlock? { blocks.first { $0.id == blockID } }
    private var exercise: Exercise? { allMetrics.first { $0.id == exerciseID } }

    /// The block plans this exercise, so its trend in the block can be drawn.
    private var isInBlock: Bool {
        guard let block else { return false }
        return LiftProgression.options(in: block).contains { $0.id == exerciseID }
    }

    var body: some View {
        Group {
            if let exercise, !exercise.isDeleted {
                BlockPageScroll {
                    let inBlock = isInBlock
                    if inBlock {
                        LiftProgressionScopeChips(scope: $scope)
                    }
                    if inBlock && scope == .block {
                        LiftProgressionContent(block: block, selectedExerciseID: exerciseID, scope: .block)
                    } else {
                        ExerciseHistoryView(exercise: exercise, prefs: prefs)
                    }
                }
                .navigationTitle(exercise.name)
            } else {
                CapyEmptyState.page("Exercise not found", message: "This exercise no longer exists.")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}
