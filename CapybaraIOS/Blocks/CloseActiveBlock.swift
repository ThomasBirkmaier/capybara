import SwiftUI
import SwiftData
import CapybaraTraining

/// "Close block" for an open block (issues #461, #515): it moves to the Plan tab's earlier blocks.
/// Every day keeps its status, the entries of its sessions still to come leave the calendar
/// (review 57); "Reopen" there brings it back to the
/// Today tab. Refused while a workout or ride of this block holds the stopwatch slot, so no
/// running time or recording is ever stranded (`BlockLifecycle.closeAvailability`).
struct CloseBlockMenuButton: View {
    let block: TrainingBlock
    let action: () -> Void

    @AppStorage(ActiveWorkoutState.storageKey) private var workoutStateRaw = ""
    @AppStorage(ActiveRideState.storageKey) private var rideStateRaw = ""

    private var availability: BlockLifecycle.CloseAvailability {
        block.closeAvailability(workoutStateRaw: workoutStateRaw, rideStateRaw: rideStateRaw)
    }

    var body: some View {
        Button(action: action) {
            Label {
                Text("Close block")
                if availability == .sessionRunning {
                    Text("Finish or discard the running session first.")
                }
            } icon: {
                Image(systemName: "checkmark.circle")
            }
        }
        .disabled(availability != .allowed)
    }
}

/// The confirmation behind `CloseBlockMenuButton`. Re-checks the rule at confirm time, because
/// a session may have started (or the block auto-closed) while the dialog was open.
struct CloseActiveBlockDialog: ViewModifier {
    @Binding var block: TrainingBlock?
    /// Runs after the block was closed and saved, with the block — the caller pops its navigation
    /// and opens the review.
    let onClosed: (TrainingBlock) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(CalendarSync.self) private var calendarSync
    @AppStorage(ActiveWorkoutState.storageKey) private var workoutStateRaw = ""
    @AppStorage(ActiveRideState.storageKey) private var rideStateRaw = ""

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Close “\(block?.name ?? "")”?",
            isPresented: Binding(
                get: { block != nil },
                set: { if !$0 { block = nil } }
            ),
            titleVisibility: .visible,
            presenting: block
        ) { block in
            Button("Close block") { close(block) }
        } message: { _ in
            // One sentence (issue #1098); the dialog hangs on the block menu that asked.
            Text("It moves to Earlier blocks, where it can be reopened, and its sessions to come leave your calendar.")
        }
    }

    private func close(_ target: TrainingBlock) {
        defer { block = nil }
        guard target.closeAvailability(workoutStateRaw: workoutStateRaw, rideStateRaw: rideStateRaw)
                == .allowed else { return }
        BlockPlanner.close(target, context: modelContext).forEach { calendarSync.removeEvent(identifier: $0) }
        onClosed(target)
    }
}

extension View {
    /// Attaches the "Close block" confirmation for an open block (issue #461).
    func closeActiveBlockDialog(
        block: Binding<TrainingBlock?>, onClosed: @escaping (TrainingBlock) -> Void
    ) -> some View {
        modifier(CloseActiveBlockDialog(block: block, onClosed: onClosed))
    }
}

extension TrainingBlock {
    /// `BlockLifecycle.closeAvailability` fed from the two stored session slots.
    func closeAvailability(workoutStateRaw: String, rideStateRaw: String) -> BlockLifecycle.CloseAvailability {
        BlockLifecycle.closeAvailability(
            lifecycleCandidate,
            blockDayIDs: Set(allDays.map(\.id)),
            sessionDayIDs: [
                ActiveWorkoutState.decode(workoutStateRaw)?.dayId,
                ActiveRideState.decode(rideStateRaw)?.dayId
            ]
        )
    }
}
