import SwiftUI
import CapybaraTraining

/// The read-only preview of a planned day, opened from "This week" on the Today tab (issue
/// #512): its date, kind, plan and weights, with one button to train it now. Nothing locks a
/// day any more, so "Start training" or "Start ride" is always there. Writes nothing; the caller opens the session —
/// or skips it, or asks to delete it (issue #569) — once the sheet has dismissed, so nothing
/// races the dismissal. Skip needs no question: "Reopen" on the session takes it back.
struct DayPreviewSheet: View {
    let day: TrainingDay
    let lines: [TodaySessionPreview.ExerciseLine]
    let onStart: () -> Void
    let onSkip: () -> Void
    let onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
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
            .navigationTitle(Text(verbatim: day.date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))))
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
                            onDelete()
                            dismiss()
                        }
                    } label: {
                        Label("Session", systemImage: "ellipsis.circle")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                PrimaryTintButton(
                    title: day.isCycling ? "Start ride" : "Start training",
                    systemImage: "play.fill",
                    expands: true
                ) {
                    onStart()
                    dismiss()
                }
                .padding(.horizontal, CapyTheme.screenMargin)
                .padding(.vertical, CapyTheme.space8)
                // Opaque, so the plan and note scroll away behind the button instead of
                // showing through below it at the medium detent.
                .background(CapyTheme.background)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(CapyTheme.background)
    }
}
