import SwiftUI
import SwiftData
import CapybaraTraining

/// The date of a strength or ride session in the plan (issue #788): a calendar within the
/// session's range (`TrainingDay.moveRange`), and the move to the picked day. A move that starts
/// a scheduled block is confirmed first, naming the running block, which stays open (#788).
/// Fixed (plain text) when `isEnabled` is false or the session can't move (started, logged,
/// closed block).
struct PlanSessionDatePicker: View {
    let day: TrainingDay
    var isEnabled = true
    var style: CapyDatePicker.Style = .chip

    @Environment(\.modelContext) private var modelContext
    @Query private var blocks: [TrainingBlock]
    @Query private var profiles: [AthleteProfile]
    @AppStorage(ActiveWorkoutState.storageKey) private var workoutStateRaw = ""
    @AppStorage(ActiveRideState.storageKey) private var rideStateRaw = ""
    /// The picked day of a move that would start the block, until confirmed.
    @State private var pending: Date?

    var body: some View {
        let movable = isEnabled && day.canMoveInPlan
        let range = day.moveRange()
        CapyDatePicker(
            selection: Binding(get: { day.date }, set: { pick($0) }),
            lowerBound: movable ? range.lower : nil,
            upperBound: movable ? range.upper : nil,
            isDisabled: !movable,
            style: style
        )
        .confirmationDialog(
            "Start “\(blockName)” now?",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            titleVisibility: .visible,
            presenting: pending
        ) { date in
            if !sessionRunning {
                Button("Move and start block") { move(to: date) }
            }
        } message: { date in
            Text(message(for: date))
        }
    }

    private var blockName: String {
        let name = day.cycle?.block?.name ?? ""
        return name.isEmpty ? String(localized: "Block") : name
    }

    private var sessionRunning: Bool {
        storedSessionDayIDs(workoutStateRaw: workoutStateRaw, rideStateRaw: rideStateRaw).contains { $0 != nil }
    }

    /// The running block of this session's athlete (issue #579), other than its own block.
    private var running: TrainingBlock? {
        let block = day.cycle?.block
        let running = PlanOverview.runningBlock(in: blocks, profileID: block?.profile?.id ?? profiles.ownProfile?.id)
        return running?.id == block?.id ? nil : running
    }

    private func pick(_ date: Date) {
        guard !Calendar.current.isDate(date, inSameDayAs: day.date) else { return }
        guard day.moveStartsBlock(to: date) else {
            move(to: date)
            return
        }
        // The calendar's popover is still closing; a dialog asked for now would not show.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            pending = date
        }
    }

    private func message(for date: Date) -> String {
        let when = date.formatted(.dateTime.weekday(.wide).day().month(.wide))
        if sessionRunning {
            return String(
                localized: "Moving it to \(when) starts the block. Finish or discard the running session first."
            )
        }
        let moved = String(
            localized: "It moves to \(when), which starts the block. The other sessions stay as planned."
        )
        guard let running else { return moved }
        let name = running.name.isEmpty ? String(localized: "Unnamed block") : running.name
        let closed = String(localized: "“\(name)” moves to Earlier blocks and stays open. You can close it there.")
        return moved + " " + closed
    }

    private func move(to date: Date) {
        defer { pending = nil }
        let moved = day.moveInPlan(
            to: date,
            sessionDayIDs: storedSessionDayIDs(workoutStateRaw: workoutStateRaw, rideStateRaw: rideStateRaw)
        )
        guard moved else { return }
        modelContext.saveChanges()
    }
}
