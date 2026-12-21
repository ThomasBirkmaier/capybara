import SwiftUI
import CapybaraTraining

/// The training-mode header, one compact row: the round date chip leads, the stopwatch sits
/// quietly embedded in the center, and Skip + Start/Finish act as icon circles at the trailing
/// edge (Reopen on a finished workout). There is no close button and no title of its own — the
/// screen is pushed onto its tab's `NavigationStack` with an inline, untitled bar, so the standard
/// back chevron (or the native edge-swipe) is what leaves it, not anything drawn here. "Set x of
/// y" lives on the focused exercise card, not here.
struct SessionHeaderView: View {
    /// The training day's date — editable in place, clamped to the neighbour window below.
    @Binding var date: Date
    /// Bounds derived from the adjacent training days: each stops one day short of its nearest
    /// non-skipped neighbour, the lower edge floors at the block's start date, and nil upper =
    /// unbounded above (last day).
    let dateRangeLower: Date?
    let dateRangeUpper: Date?
    /// The day's stopwatch state — `nil` means not started yet. Paused-but-present (minimized
    /// peek round-trip) still counts as started: only its absence flips the Start/Finish glyph.
    let state: ActiveWorkoutState?
    /// The day's latest `LoggedSet.completedAt` — the idle-cap anchor (issue #352), fed straight
    /// through to `IdleSessionNormalizer` so the ticking stopwatch freezes at the cap instead of
    /// counting the dead time between the last set and now.
    let lastActivity: Date?
    let isFinished: Bool
    /// Whether the not-yet-finished day may be skipped — only a still-`.planned` day can be.
    let canSkip: Bool
    /// History opens every session this way: the entire trailing action cluster (Start/Finish,
    /// Skip, Reopen) is suppressed and the date picker is disabled, regardless of `isFinished`.
    /// Distinct from the card stack's completed-day read-only: a completed LIVE day still shows
    /// the Reopen escape hatch here.
    let readOnly: Bool
    /// Finish. Start lives at the bottom of the live view (issue #600), or the first logged set
    /// starts the stopwatch (issue #509).
    let onFinish: () -> Void
    /// Marks the day as missed instead of trained — only offered while `canSkip`.
    let onSkip: () -> Void
    /// Reverts an accidentally finished workout back to editable (read-only escape hatch).
    let onReopen: () -> Void
    /// Issue #352: fired every second alongside the stopwatch's own tick, piggybacking its
    /// `TimelineView` rather than standing up a second timer — lets the owner opportunistically
    /// recheck idle-cap normalization (and persist it, guarded idempotent) while the sheet stays
    /// open with no set logged, screen on or off, short of a deliberate minimize — the one
    /// automatic pause left since issue #388 removed the `scenePhase` observer. `nil` is a
    /// safe no-op for any other call site.
    let onTick: ((Date) -> Void)?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // AX reflow contract: the centered stopwatch leaves the ZStack and gets its own row so
        // a wide date chip and the action circles never collide with it at accessibility sizes.
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: CapyTheme.space8) {
                HStack(spacing: CapyTheme.space8) {
                    datePicker
                    Spacer(minLength: 0)
                    actionCluster
                }
                if !readOnly { stopwatch }
            }
        } else {
            ZStack {
                if !readOnly { stopwatch }
                HStack(spacing: CapyTheme.space8) {
                    datePicker
                    Spacer(minLength: 0)
                    actionCluster
                }
            }
        }
    }

    /// The date chip: tapping it opens the graphical calendar (out-of-range days greyed out
    /// by the neighbour-fenced window — stops one day short of each non-skipped adjacent training
    /// day, floored at the block's start date, unbounded above for the last day) and a day tap
    /// applies + closes it immediately. Disabled on a finished workout, or unconditionally when
    /// read-only (History).
    private var datePicker: some View {
        CapyDatePicker(
            selection: $date,
            lowerBound: dateRangeLower,
            upperBound: dateRangeUpper,
            isDisabled: isFinished || readOnly,
            style: .capsule
        )
    }

    @ViewBuilder
    private var actionCluster: some View {
        if !readOnly {
            if isFinished {
                quietIconButton(
                    "arrow.uturn.backward",
                    label: String(localized: "Reopen"),
                    tint: CapyTheme.accentText,
                    action: onReopen
                )
            } else {
                HStack(spacing: CapyTheme.space8) {
                    if canSkip {
                        // Muted (not accent, not a second primary): skipping is the quiet
                        // escape hatch, never a rival of Start/Finish.
                        quietIconButton(
                            "forward.end",
                            label: String(localized: "Skip"),
                            tint: CapyTheme.muted,
                            action: onSkip
                        )
                    }
                    primaryIconButton(
                        "checkmark",
                        label: String(localized: "Finish"),
                        action: onFinish
                    )
                }
            }
        }
    }

    /// The screen's one primary action, Start/Finish: a tinted circle with the symbol in
    /// `accentText` (issue #956).
    private func primaryIconButton(
        _ systemImage: String, label: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.capyCardTitle)
                .foregroundStyle(CapyTheme.accentText)
                .frame(width: CapyTheme.minTarget, height: CapyTheme.minTarget)
                .background(CapyTheme.tint, in: Circle())
                .overlay(Circle().strokeBorder(CapyTheme.hairline, lineWidth: CapyTheme.hairlineWidth))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func quietIconButton(
        _ systemImage: String, label: String, tint: Color, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.capyCardTitle)
                .foregroundStyle(tint)
                .frame(width: CapyTheme.minTarget, height: CapyTheme.minTarget)
                // A round symbol button: `surface` with a hairline edge (issue #956).
                .background(CapyTheme.surface, in: Circle())
                .overlay(Circle().strokeBorder(CapyTheme.hairline, lineWidth: CapyTheme.hairlineWidth))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// Ticks once a second while running — `TimelineView` drives the update, no timer state.
    /// The accessibility modifiers live inside the closure so VoiceOver reads the ticking
    /// value, not a stale capture from the last header body evaluation. The `onChange` piggybacks
    /// this same per-second tick to fire `onTick` (issue #352) — one shared clock, not a second
    /// timer.
    private var stopwatch: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            // Issue #526: the ride view's clock — large tabular digits with a pulsing live dot
            // while the stopwatch runs. Presentation only; the value is `elapsedText` as before.
            HStack(spacing: CapyTheme.space8) {
                // The live dot in `accentText`, a resting one `faint` (design language §2.1).
                Circle()
                    .fill(isTicking ? CapyTheme.accentText : CapyTheme.faint)
                    .frame(width: 7, height: 7)
                    .capyPulse(isTicking, color: CapyTheme.accentText)
                    .accessibilityHidden(true)
                Text(elapsedText(now: context.date))
                    .font(.system(.title3, weight: .semibold).monospacedDigit())
                    .foregroundStyle(state == nil ? CapyTheme.muted : CapyTheme.ink)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(String(localized: "Training time"))
            .accessibilityValue(elapsedText(now: context.date))
            .onChange(of: context.date) { _, newValue in onTick?(newValue) }
        }
    }

    /// Whether the live dot pulses: a running stopwatch on a live day. Display only — an idle-capped
    /// session still reads as running here; its digits freeze through `elapsedText`.
    private var isTicking: Bool {
        (state?.isRunning ?? false) && !isFinished
    }

    /// Issue #352: the display-side idle cap — reads through `IdleSessionNormalizer` rather than
    /// the raw `state` so a session that's gone idle past the threshold freezes here instead of
    /// ticking on with dead time. A running `state` normalizes to a paused one once idle, whose
    /// `elapsed(at:)` ignores `now` entirely, so the text stops advancing at exactly the cap.
    private func elapsedText(now: Date) -> String {
        guard let state else { return "–:––" }
        let normalized = IdleSessionNormalizer.normalize(
            state: state, lastActivity: lastActivity, now: now
        ) ?? state
        return IOSFormat.stopwatch(normalized.elapsed(at: now))
    }
}
