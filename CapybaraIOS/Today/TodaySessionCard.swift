import SwiftUI
import CapybaraTraining

/// One session on the Today tab (issue #512): a kind badge, the title (ride name or "Strength")
/// over "Block · Week", the read-only plan and one start button. Today's first session carries
/// the screen's one primary button; every other start (a second session today, "Train now
/// anyway" on the next one) uses the quiet secondary button. The first session of a block that hasn't
/// started yet shows without a button (issue #613).
struct TodaySessionCard: View {
    let day: TrainingDay
    let lines: [TodaySessionPreview.ExerciseLine]
    /// "Start", "Train now anyway" … `nil` (with `onStart`) shows the card without a start button.
    var actionTitle: LocalizedStringKey?
    var isPrimary = true
    /// Shown above the title when the session isn't today ("Next · Thu, 26 Nov").
    var eyebrow: String?
    var onStart: (() -> Void)?
    /// Review L31: set while no 1-rep max is known and a weight is missing; leads to the 1RMs.
    var onEnterOneRepMax: (() -> Void)?

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                if let eyebrow {
                    Text(verbatim: eyebrow)
                        .capySubhead()
                        .foregroundStyle(CapyTheme.muted)
                }
                TodaySessionHeader(day: day)
                TodayPlanContent(day: day, lines: lines)
                if let onEnterOneRepMax {
                    oneRepMaxHint(action: onEnterOneRepMax)
                }
                startButton
            }
        }
    }

    @ViewBuilder
    private var startButton: some View {
        let symbol = day.isCycling ? "bicycle" : "play.fill"
        if let actionTitle, let onStart {
            pillButton(actionTitle, symbol: symbol, action: onStart)
        }
    }

    /// "–" alone doesn't say where weights come from: one tappable line to the 1-rep maxes.
    private func oneRepMaxHint(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: CapyTheme.space8) {
                Text("Enter your 1-rep maxes to get suggested weights.")
                    .font(.capyRowSubtitle)
                    .foregroundStyle(CapyTheme.accentText)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                // Issue #1020: it switches to the Progress tab.
                CapyLinkMark(switchesTab: true)
                    .font(.capyCaption.weight(.semibold))
                    .foregroundStyle(CapyTheme.faint)
            }
            .frame(minHeight: CapyTheme.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Shows the main lifts in Progress"))
    }

    @ViewBuilder
    private func pillButton(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        if isPrimary {
            PrimaryTintButton(title: title, systemImage: symbol, expands: true, action: action)
        } else {
            TintedPillButton(title: title, systemImage: symbol, action: action)
                .frame(maxWidth: .infinity)
        }
    }
}

/// Kind badge, title and "Block · Week" of a day, shared by the card and the preview sheet.
struct TodaySessionHeader: View {
    let day: TrainingDay

    /// The kind's data color (issue #956): its symbol says strength or ride.
    private var tint: Color { day.isCycling ? CapyTheme.ride : CapyTheme.strength }

    private var title: String {
        if day.isCycling {
            return day.rideName.isEmpty ? String(localized: "Ride") : day.rideName
        }
        return String(localized: "Strength")
    }

    private var subtitle: String {
        let block = day.cycle?.block?.name ?? ""
        let week = day.cycle?.name ?? ""
        return [block, week].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: CapyTheme.space12) {
            CapyIconBadge(systemImage: day.isCycling ? "bicycle" : "dumbbell.fill", tint: tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .capySectionTitle()
                    .foregroundStyle(CapyTheme.ink)
                if !subtitle.isEmpty {
                    Text(verbatim: subtitle)
                        .font(.capyRowSubtitle)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
            Spacer(minLength: 0)
            // Issue #942: the start time a plan gave the session, while it is still planned.
            if let time = day.startTimeLabel {
                Text(verbatim: time)
                    .font(.capyRowValue)
                    .foregroundStyle(CapyTheme.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
