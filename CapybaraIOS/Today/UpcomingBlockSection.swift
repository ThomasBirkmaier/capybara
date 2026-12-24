import SwiftUI
import CapybaraTraining

/// Today while no block runs but one is scheduled (issue #613): the block that starts next, with
/// its start date and how many days are left, and its first session to look at. "Start now"
/// (issue #784) moves that first session onto today, which starts the block; the rest of its plan
/// stays. "Open block" shows it in the Plan tab, where its dates change.
struct UpcomingBlockSection: View {
    let block: TrainingBlock
    let today: Date
    let lines: (TrainingDay) -> [TodaySessionPreview.ExerciseLine]
    /// False while "Start now" doesn't apply (a session holds the slot, or something is trained).
    let canStartEarly: Bool
    let onOpen: () -> Void

    /// The block "Start now" asks about, until confirmed (issue #784); asked at the button (#1098).
    @State private var startEarlyRequest: TrainingBlock?

    private var firstDay: Date {
        block.lifecycleCandidate.firstDay
    }

    private var firstSession: TrainingDay? {
        block.allDays.min { $0.date < $1.date }
    }

    private var name: String {
        block.name.isEmpty ? String(localized: "Block") : block.name
    }

    /// "Starts Monday, 1 December · in 6 days".
    private var startLine: String {
        let date = firstDay.formatted(.dateTime.weekday(.wide).day().month(.wide))
        let days = PlanOverview.daysUntil(firstDay, today: today)
        if days <= 1 {
            return String(localized: "Starts tomorrow, \(date)")
        }
        return String(localized: "Starts \(date) · in \(days) days")
    }

    var body: some View {
        VStack(spacing: CapyTheme.cardGap) {
            CapyCard {
                VStack(alignment: .leading, spacing: CapyTheme.space12) {
                    VStack(alignment: .leading, spacing: CapyTheme.space4) {
                        Text("Next block")
                            .capySubhead()
                            .foregroundStyle(CapyTheme.muted)
                        Text(verbatim: name)
                            .capySectionTitle()
                            .foregroundStyle(CapyTheme.ink)
                        Text(verbatim: startLine)
                            .font(.capyRowSubtitle)
                            .foregroundStyle(CapyTheme.muted)
                    }
                    .accessibilityElement(children: .combine)
                    HStack(spacing: CapyTheme.space8) {
                        if canStartEarly {
                            TintedPillButton(title: "Start now", systemImage: "play.fill") {
                                startEarlyRequest = block
                            }
                            .startEarlyDialog(request: $startEarlyRequest)
                        }
                        TintedPillButton(
                            title: "Open block", systemImage: "calendar",
                            tint: canStartEarly ? CapyTheme.muted : CapyTheme.accentText, action: onOpen
                        )
                        // Issue #1020: a button with its own symbol, so only the hint names the tab.
                        .accessibilityHint(Text("Opens the block in Plan"))
                    }
                }
            }
            if let firstSession {
                TodaySessionCard(
                    day: firstSession, lines: lines(firstSession), isPrimary: false,
                    eyebrow: firstEyebrow(firstSession)
                )
            }
        }
    }

    /// "First session · Monday, 1 December" above the block's first session.
    private func firstEyebrow(_ day: TrainingDay) -> String {
        let date = day.date.formatted(.dateTime.weekday(.wide).day().month(.wide))
        return String(localized: "First session · \(date)")
    }
}
