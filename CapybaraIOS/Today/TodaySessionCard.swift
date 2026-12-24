import SwiftUI
import CapybaraTraining

/// One session on the Today tab (issue #512): a kind badge with the title (ride name or
/// "Strength") and the week on one line, the read-only plan as a dense list (issue #1055) and one
/// start button. Today's first session carries the screen's one primary button under its plan;
/// every other start (a second session today, the next session) is a quiet secondary "Start" at
/// the end of the head, so the card stays short and "This week" fits under it. The first session
/// of a block that hasn't started yet shows without a button (issue #613).
struct TodaySessionCard: View {
    let day: TrainingDay
    let lines: [TodaySessionPreview.ExerciseLine]
    /// "Start" … `nil` (with `onStart`) shows the card without a start button.
    var actionTitle: LocalizedStringKey?
    var isPrimary = true
    /// Shown above the title when the session isn't today ("Next · Thu, 26 Nov").
    var eyebrow: String?
    var onStart: (() -> Void)?
    /// Review L31: set while no 1-rep max is known and a weight is missing; leads to the 1RMs.
    var onEnterOneRepMax: (() -> Void)?
    /// Issue #1055: a tap on a strength day's list opens the day's preview, where long names
    /// show whole. A ride's chart keeps its own touch, so it never gets this.
    var onOpen: (() -> Void)?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The secondary start sits in the head, except at accessibility text sizes, where the
    /// head needs the whole width and the button goes under the plan as before.
    private var startsInHead: Bool { !isPrimary && !dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                if let eyebrow {
                    Text(verbatim: eyebrow)
                        .capySubhead()
                        .foregroundStyle(CapyTheme.muted)
                }
                HStack(spacing: CapyTheme.space12) {
                    TodaySessionHeader(day: day, compact: true)
                    if startsInHead {
                        startButton
                    }
                }
                plan
                if let onEnterOneRepMax {
                    oneRepMaxHint(action: onEnterOneRepMax)
                }
                if !startsInHead {
                    startButton
                }
            }
        }
    }

    @ViewBuilder
    private var plan: some View {
        if let onOpen, !day.isCycling, !lines.isEmpty {
            Button(action: onOpen) {
                TodayPlanContent(day: day, lines: lines, compact: true)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.capyPress)
            .accessibilityHint(Text("Shows the whole session"))
        } else {
            TodayPlanContent(day: day, lines: lines, compact: true)
        }
    }

    @ViewBuilder
    private var startButton: some View {
        let symbol = day.isCycling ? "bicycle" : "play.fill"
        if let actionTitle, let onStart {
            pillButton(actionTitle, symbol: symbol, action: onStart)
                .accessibilityHint(eyebrow.map { Text(verbatim: $0) } ?? Text(verbatim: ""))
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
        .buttonStyle(.capyPress)
        .accessibilityHint(Text("Shows the main lifts in Progress"))
    }

    @ViewBuilder
    private func pillButton(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        if isPrimary {
            PrimaryTintButton(title: title, systemImage: symbol, expands: true, action: action)
        } else if startsInHead {
            TintedPillButton(title: title, systemImage: symbol, action: action)
        } else {
            TintedPillButton(title: title, systemImage: symbol, action: action)
                .frame(maxWidth: .infinity)
        }
    }
}

/// Kind badge, title and "Block · Week" of a day, shared by the card and the preview sheet.
/// `compact` (the Today card, issue #1055) puts the week and start time after the title on one
/// line and leaves out the block, which the block card under "This week" names.
struct TodaySessionHeader: View {
    let day: TrainingDay
    var compact = false

    /// The kind's data color (issue #956): its symbol says strength or ride.
    private var tint: Color { day.isCycling ? CapyTheme.ride : CapyTheme.strength }

    private var title: String {
        if day.isCycling {
            return day.rideTitle
        }
        return String(localized: "Strength")
    }

    private var subtitle: String {
        let block = day.cycle?.block?.name ?? ""
        let week = day.cycle?.name ?? ""
        return [block, week].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// "W4 · 6:30" after the title on the card.
    private var compactDetail: String {
        [day.cycle?.name ?? "", day.startTimeLabel ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        if compact {
            compactBody
        } else {
            fullBody
        }
    }

    private var compactBody: some View {
        HStack(spacing: CapyTheme.space12) {
            CapyIconBadge(systemImage: day.isCycling ? "bicycle" : "dumbbell.fill", tint: tint)
                .accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space4) {
                Text(verbatim: title)
                    .capySectionTitle()
                    .foregroundStyle(CapyTheme.ink)
                    .lineLimit(2)
                    .layoutPriority(1)
                if !compactDetail.isEmpty {
                    Text(verbatim: "· \(compactDetail)")
                        .font(.capyRowSubtitle)
                        .foregroundStyle(CapyTheme.muted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var fullBody: some View {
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
