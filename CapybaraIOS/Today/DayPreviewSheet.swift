import SwiftUI
import CapybaraTraining

/// The read-only preview of a planned day, opened from "This week" on the Today tab (issue
/// #512): its date, kind, plan and weights, with one button to train it now. Nothing locks a
/// day any more, so "Start training" or "Start ride" is always there. Writes nothing; the caller opens the session —
/// or skips it, or deletes it once asked here (issues #569, #1098) — once the sheet has dismissed, so nothing
/// races the dismissal. Skip needs no question: Today offers "Undo" for a moment (issue #1099).
/// The date above the plan moves the session to another day, as on its page in Plan, without the
/// way through the Plan tab (issue #1099); a missed day says "Catch up" and, when nothing of its
/// kind lies in between, offers "Move to today".
struct DayPreviewSheet: View {
    let day: TrainingDay
    let lines: [TodaySessionPreview.ExerciseLine]
    /// A planned day before today (issue #1099): its start reads "Catch up".
    var isMissed = false
    let onStart: () -> Void
    let onSkip: () -> Void
    let onDelete: () -> Void
    /// Set while the missed day may move onto today (`TodayOverview.canMoveToToday`).
    var onMoveToToday: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var asksDelete = false
    /// Set by the question's "Delete"; the sheet closes once the question has, so the two
    /// dismissals don't race.
    @State private var confirmedDelete = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                    // The one place the date stands, with its weekday; a tap moves the session.
                    PlanSessionDatePicker(day: day)
                    CapyCard {
                        VStack(alignment: .leading, spacing: CapyTheme.space12) {
                            TodaySessionHeader(day: day)
                            TodayPlanContent(day: day, lines: lines)
                        }
                    }
                    if !day.note.isEmpty {
                        Text(verbatim: day.note)
                            .font(.capyRowSubtitle)
                            .foregroundStyle(CapyTheme.muted)
                    }
                }
                .padding(.horizontal, CapyTheme.screenMargin)
                .padding(.top, CapyTheme.space12)
                // Room for the floating start button, so it never covers the note.
                .padding(.bottom, CapyTheme.space32 + CapyTheme.minTarget)
            }
            .background(CapyTheme.background)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        // A ride under way skips from its own screen, which asks first.
                        if day.status == .planned, day.startedAt == nil {
                            Button(
                                day.isCycling ? String(localized: "Skip ride") : String(localized: "Skip session"),
                                systemImage: "forward.end"
                            ) {
                                onSkip()
                                dismiss()
                            }
                            Divider()
                        }
                        Button(
                            day.isCycling ? String(localized: "Delete ride") : String(localized: "Delete session"),
                            systemImage: "trash", role: .destructive
                        ) {
                            asksDelete = true
                        }
                    } label: {
                        Label("Session", systemImage: "ellipsis")
                    }
                    // Issue #1098: asked here at the ⋯, not on Today once the sheet has gone.
                    .confirmationDialog(
                        day.isCycling ? Text("Delete this ride?") : Text("Delete this session?"),
                        isPresented: $asksDelete,
                        titleVisibility: .visible
                    ) {
                        Button(String(localized: "Delete"), role: .destructive) {
                            CapyHaptics.play(.deleteConfirmed)
                            confirmedDelete = true
                        }
                    } message: {
                        Text(verbatim: SessionRemoval.message(for: day))
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: CapyTheme.space8) {
                    if let onMoveToToday {
                        TintedPillButton(title: "Move to today", systemImage: "arrow.down.to.line") {
                            onMoveToToday()
                            dismiss()
                        }
                        .frame(maxWidth: .infinity)
                    }
                    PrimaryTintButton(title: startTitle, systemImage: "play.fill", expands: true) {
                        onStart()
                        dismiss()
                    }
                }
                .padding(.horizontal, CapyTheme.screenMargin)
                .padding(.vertical, CapyTheme.space8)
                // Opaque, so the plan and note scroll away behind the button instead of
                // showing through below it at the medium detent.
                .background(CapyTheme.background)
                // Issue #1098: and fades into the ground above it instead of breaking off.
                .capySoftEdge()
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(CapyTheme.background)
        .onChange(of: asksDelete) { _, isAsking in
            guard !isAsking, confirmedDelete else { return }
            onDelete()
            dismiss()
        }
    }

    private var startTitle: LocalizedStringKey {
        if isMissed { return "Catch up" }
        return day.isCycling ? "Start ride" : "Start training"
    }
}
