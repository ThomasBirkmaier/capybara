import SwiftUI
import SwiftData
import CapybaraTraining

/// The "Resume" bar on the first page of every tab (issues #178, #1097): leaving a session's
/// screen pauses its stopwatch, and the bar above the tab bar leads back to
/// it, with its time and what it is ("Strength · 5 of 15 sets", or the ride's name). Tapping it,
/// or swiping up on it, opens the session where it left off; a session open on another tab is
/// shown there. Deliberately quiet (no accent fill, no badge): the session's own buttons are the
/// strong ones. Only on the tabs' roots, so a pushed screen's own buttons at the bottom never
/// share the edge with it.
struct SessionResumeInset: ViewModifier {
    let tab: AppTab

    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(ActiveWorkoutState.storageKey) private var workoutStateRaw = ""

    private var state: ActiveWorkoutState? {
        let state = ActiveWorkoutState.decode(workoutStateRaw)
        let sessionTab = router.workoutRoute == nil ? nil : router.workoutTab
        return SessionPeekResolver.shouldShowPeek(state: state, sessionTab: sessionTab, on: tab) ? state : nil
    }

    func body(content: Content) -> some View {
        let state = state
        content
            .safeAreaInset(edge: .bottom) {
                if let state {
                    // Only this one day is fetched, so four tabs don't each keep every day.
                    SessionResumeBarHost(state: state) {
                        router.openWorkout(dayID: state.dayId)
                    }
                    .id(state.dayId)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(CapyTheme.Motion.move(reduceMotion: reduceMotion), value: state?.dayId)
    }
}

extension View {
    /// The "Resume" bar of a session not in sight, for the first page of `tab` (issue #1097).
    func sessionResumeBar(on tab: AppTab) -> some View {
        modifier(SessionResumeInset(tab: tab))
    }
}

/// Reads the session's day and shows the bar; nothing for a day that no longer exists (Today
/// clears that stale stopwatch, issue #254) or a ride that is no longer planned.
private struct SessionResumeBarHost: View {
    let state: ActiveWorkoutState
    let onResume: () -> Void

    @Query private var days: [TrainingDay]

    init(state: ActiveWorkoutState, onResume: @escaping () -> Void) {
        self.state = state
        self.onResume = onResume
        let dayID = state.dayId
        _days = Query(filter: #Predicate<TrainingDay> { $0.id == dayID })
    }

    var body: some View {
        if let day = days.first, let status = SessionPeekResolver.status(of: day) {
            SessionResumeBar(
                state: state, status: status,
                lastActivity: day.isCycling ? nil : day.latestCompletedAt,
                onResume: onResume
            )
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.bottom, CapyTheme.space8)
        }
    }
}

struct SessionResumeBar: View {
    let state: ActiveWorkoutState
    let status: SessionPeekResolver.Status
    /// A strength session's last logged set, the idle cap's anchor (issue #352).
    let lastActivity: Date?
    let onResume: () -> Void

    @State private var dragOffset: CGFloat = 0
    /// Issue #1092: clicks once where letting go resumes, and again when the finger takes it back.
    @State private var detent = TouchDetent.Drag.resumeBar()
    /// Past this many points of upward drag, releasing resumes (mirrors the session sheet's own
    /// swipe-to-dismiss threshold feel — deliberate, not a hair-trigger).
    private let resumeDragThreshold = -CGFloat(TouchDetent.resumeThreshold)

    private var title: String {
        switch status {
        case let .strength(done, total) where total > 0:
            String(localized: "Strength · \(done) of \(total) sets")
        case .strength:
            String(localized: "Strength")
        case let .ride(name) where name.isEmpty:
            String(localized: "Ride")
        case let .ride(name):
            name
        }
    }

    var body: some View {
        // A running stopwatch ticks (a session open on another tab, a ride the launch picked up);
        // a paused one stands still and needs no timeline.
        TimelineView(.periodic(from: .now, by: state.isRunning ? 1 : 3600)) { context in
            bar(elapsed: elapsedText(now: context.date))
        }
    }

    private func bar(elapsed: String) -> some View {
        Button(action: onResume) {
            HStack(spacing: CapyTheme.space12) {
                clockMark
                CapyAdaptiveStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: elapsed)
                            .font(.capyNum)
                            .foregroundStyle(CapyTheme.ink)
                        Text(verbatim: title)
                            .font(.capyRowSubtitle)
                            .foregroundStyle(CapyTheme.muted)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text("Resume")
                        .font(.capyLabel.weight(.semibold))
                        .foregroundStyle(CapyTheme.accentText)
                }
                Image(systemName: "chevron.up")
                    .font(.capyCaption.weight(.semibold))
                    .foregroundStyle(CapyTheme.faint)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, CapyTheme.space16)
            .padding(.vertical, CapyTheme.space12)
            .frame(minHeight: CapyTheme.minTarget)
            // Flat on `surface` with the 0.5 pt hairline like every card (§4); a floating control,
            // so the control radius (14) rather than a capsule.
            .background(CapyTheme.surface, in: CapyTheme.controlShape)
            .overlay(CapyTheme.controlShape.strokeBorder(CapyTheme.hairline, lineWidth: CapyTheme.hairlineWidth))
            .contentShape(CapyTheme.controlShape)
        }
        .buttonStyle(.capyPress)
        .offset(y: dragOffset)
        .gesture(resumeDrag)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Resume \(title)"))
        .accessibilityValue(elapsed)
        .accessibilityAddTraits(.isButton)
    }

    /// Swiping up on the bar resumes, as a tap does.
    private var resumeDrag: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                // Issue #1092: the bar gives way ever less the farther it is pulled, while
                // the point where letting go resumes stays on the finger's own travel.
                let pull = Double(max(0, -value.translation.height))
                dragOffset = -CGFloat(TouchDetent.resisted(pull))
                if let cue = detent.moved(to: pull) {
                    CapyHaptics.play(CapyHaptics.moment(for: cue))
                }
            }
            .onEnded { value in
                detent.released()
                if value.translation.height <= resumeDragThreshold {
                    onResume()
                }
                withAnimation(CapyTheme.Motion.move) { dragOffset = 0 }
            }
    }

    /// A still dot in `accentText` while the stopwatch runs (only the session's own clock pulses,
    /// design language §8); a paused one shows the quiet stopwatch.
    @ViewBuilder
    private var clockMark: some View {
        if state.isRunning {
            Circle()
                .fill(CapyTheme.accentText)
                .frame(width: 7, height: 7)
                .frame(width: 20)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "stopwatch")
                .font(.capyLabel.weight(.medium))
                .foregroundStyle(CapyTheme.muted)
                .fixedSize()
                .frame(minWidth: 20)
                .accessibilityHidden(true)
        }
    }

    /// Issue #352: a strength session reads through `IdleSessionNormalizer`, so a session gone
    /// idle freezes here as on its own clock; a ride counts on.
    private func elapsedText(now: Date) -> String {
        guard case .strength = status else { return IOSFormat.stopwatch(state.elapsed(at: now)) }
        let shown = IdleSessionNormalizer.normalize(state: state, lastActivity: lastActivity, now: now) ?? state
        return IOSFormat.stopwatch(shown.elapsed(at: now))
    }
}
