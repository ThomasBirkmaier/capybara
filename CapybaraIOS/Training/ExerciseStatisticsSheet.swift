import SwiftUI
import CapybaraTraining

/// The training card's "Exercise statistics" sheet (issue #426): the Statistics screen's Exercise
/// segment (issue #416) for the session's own block, opened from a card's gear menu so the
/// athlete can check how a lift has gone so far without leaving the session. Preselects the
/// card's exercise (`effectiveExercise`, so a substituted slot shows the substitute's trend); the
/// scope-line picker still switches to any other exercise of the block. Read-only — it touches
/// no session state, so the stopwatch keeps running and the card stack is unchanged on dismiss.
struct ExerciseStatisticsSheet: View {
    let block: TrainingBlock?

    @State private var selectedExerciseID: UUID?
    @State private var scope: LiftProgressionScope = .block

    @Environment(\.dismiss) private var dismiss

    init(block: TrainingBlock?, exerciseID: UUID?) {
        self.block = block
        _selectedExerciseID = State(initialValue: exerciseID)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: CapyTheme.space20) {
                    LiftProgressionPicker(block: block, selectedExerciseID: $selectedExerciseID, scope: $scope)
                    LiftProgressionContent(block: block, selectedExerciseID: selectedExerciseID, scope: scope)
                }
                .padding(CapyTheme.screenMargin)
            }
            .background(CapyTheme.background)
            .navigationTitle("Exercise statistics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}
